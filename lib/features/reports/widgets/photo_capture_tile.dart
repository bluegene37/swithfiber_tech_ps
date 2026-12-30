import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../../../core/services/exif_service.dart';
import '../../../core/services/photo_storage_service.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/data_url.dart';
import '../../../core/services/map_navigation_service.dart';

/// Picks a photo from the camera or gallery for one image field.
///
/// Shows a thumbnail once a data URL or local file is held, a "stored on server"
/// state for values the app cannot render (paths uploaded from the web console),
/// and an empty prompt otherwise. Tapping opens a sheet with capture, view and
/// remove actions. [pick] is injected so tests can supply an image without a
/// device camera.
class PhotoCaptureTile extends StatefulWidget {
  final String label;
  final String hint;
  final IconData icon;
  final String? value;
  final Future<String?> Function(ImageSource source) pick;
  final ValueChanged<String?> onChanged;

  const PhotoCaptureTile({
    super.key,
    required this.label,
    required this.hint,
    required this.icon,
    required this.value,
    required this.pick,
    required this.onChanged,
  });

  @override
  State<PhotoCaptureTile> createState() => _PhotoCaptureTileState();
}

class _PhotoCaptureTileState extends State<PhotoCaptureTile> {
  Uint8List? _cachedBytes;
  Future<ExifMetadata?>? _exifFuture;
  bool _isResolving = false;
  int _resolveEpoch = 0;

  bool get _hasValue => widget.value?.trim().isNotEmpty == true;

  @override
  void initState() {
    super.initState();
    _resolveValue();
  }

  @override
  void didUpdateWidget(covariant PhotoCaptureTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _resolveValue();
    }
  }

  void _resolveValue() {
    final epoch = ++_resolveEpoch;
    final raw = widget.value?.trim() ?? '';
    if (raw.isEmpty) {
      _cachedBytes = null;
      _exifFuture = null;
      _isResolving = false;
      return;
    }

    if (DataUrl.isDataUrl(raw)) {
      final decoded = DataUrl.decode(raw);
      _cachedBytes = (decoded != null && decoded.isNotEmpty) ? decoded : null;
      _exifFuture = _cachedBytes != null
          ? ExifService.instance.extractExif(_cachedBytes!)
          : null;
      _isResolving = false;
      return;
    }

    if (!PhotoStorageService.instance.isCapturedImage(raw)) {
      // Remote server reference path (e.g. "uploads/...").
      _cachedBytes = null;
      _exifFuture = null;
      _isResolving = false;
      return;
    }

    _cachedBytes = null;
    _exifFuture = null;
    _isResolving = true;
    _readLocalFileAsync(raw, epoch);
  }

  Future<void> _readLocalFileAsync(String raw, int epoch) async {
    final loaded = await Zone.root.run(() async {
      try {
        final filePath =
            raw.startsWith('file://') ? Uri.parse(raw).toFilePath() : raw;
        final file = File(filePath);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            return bytes;
          }
        }
      } catch (_) {}
      return null;
    });

    if (!mounted || epoch != _resolveEpoch) return;
    setState(() {
      _isResolving = false;
      _cachedBytes = loaded;
      _exifFuture =
          loaded != null ? ExifService.instance.extractExif(loaded) : null;
    });
  }

  Future<void> _capture(BuildContext context, ImageSource source) async {
    try {
      final result = await widget.pick(source);
      if (result == null) return;
      widget.onChanged(result);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            source == ImageSource.camera
                ? 'Could not open the camera. Check the app\'s camera permission.'
                : 'Could not open the photo library.',
          ),
          backgroundColor: AppTheme.warning,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showActions(BuildContext context) async {
    final bytes = _cachedBytes;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final action = await showModalBottomSheet<_PhotoAction>(
      context: context,
      backgroundColor: isDark ? AppTheme.darkCard : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Gene - Nov, 30, 2026: Removed manual grabber pill because AppTheme.bottomSheetTheme sets showDragHandle: true.
              const SizedBox(height: 4),
              ListTile(
                title: Text(widget.label,
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(widget.hint),
              ),
              ListTile(
                leading: const Icon(CupertinoIcons.camera_fill,
                    color: AppTheme.primary),
                title: Text(_hasValue ? 'Retake photo' : 'Take photo with GPS'),
                onTap: () => Navigator.of(ctx).pop(_PhotoAction.camera),
              ),
              ListTile(
                leading: const Icon(CupertinoIcons.photo_fill,
                    color: Color(0xFF0070BA)),
                title: const Text('Choose from photo library'),
                onTap: () => Navigator.of(ctx).pop(_PhotoAction.gallery),
              ),
              if (bytes != null)
                ListTile(
                  leading: const Icon(CupertinoIcons.info_circle_fill,
                      color: AppTheme.success),
                  title: const Text('View photo & EXIF details'),
                  onTap: () => Navigator.of(ctx).pop(_PhotoAction.view),
                ),
              if (_hasValue)
                ListTile(
                  leading:
                      const Icon(CupertinoIcons.trash, color: AppTheme.danger),
                  title: Text('Remove photo',
                      style: TextStyle(color: AppTheme.dangerInkOf(context))),
                  onTap: () => Navigator.of(ctx).pop(_PhotoAction.remove),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (action == null || !context.mounted) return;

    switch (action) {
      case _PhotoAction.camera:
        await _capture(context, ImageSource.camera);
      case _PhotoAction.gallery:
        await _capture(context, ImageSource.gallery);
      case _PhotoAction.view:
        if (bytes != null) {
          await showPhotoViewer(context, bytes, title: widget.label);
        }
      case _PhotoAction.remove:
        widget.onChanged('');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bytes = _cachedBytes;
    final onServer = _hasValue &&
        bytes == null &&
        !_isResolving &&
        !PhotoStorageService.instance.isCapturedImage(widget.value);

    return InkWell(
      // Tapping a photo opens it full screen, where it can be zoomed. An
      // empty tile has nothing to show, so it goes straight to the camera.
      // Retaking and removing stay on the overlay button and a long press.
      onTap: bytes != null
          ? () => showPhotoViewer(context, bytes, title: widget.label)
          : () => _showActions(context),
      onLongPress: () => _showActions(context),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppTheme.darkInput : AppTheme.lightBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _hasValue
                ? AppTheme.success.withValues(alpha: 0.6)
                : (isDark ? AppTheme.borderDark : AppTheme.borderLight),
            width: _hasValue ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: bytes != null
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.memory(bytes,
                            cacheWidth: 400,
                            fit: BoxFit.cover,
                            gaplessPlayback: true),
                        // GPS Badge
                        Positioned(
                          top: 6,
                          left: 6,
                          child: FutureBuilder<ExifMetadata?>(
                            future: _exifFuture,
                            builder: (context, snapshot) {
                              final hasGps = snapshot.data?.hasGps == true;
                              final color = hasGps
                                  ? AppTheme.success.withValues(alpha: 0.85)
                                  : AppTheme.darkSlate.withValues(alpha: 0.75);
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: color,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      hasGps
                                          ? CupertinoIcons.location_fill
                                          : CupertinoIcons.location_slash,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      hasGps ? 'GPS' : 'No GPS',
                                      style: context.text.labelSmall!.copyWith(
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                        // Size Badge
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              DataUrl.formatBytes(bytes.length),
                              style: context.text.labelSmall!.copyWith(
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 0,
                          right: 0,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _showActions(context),
                            child: Container(
                              width: 48,
                              height: 48,
                              alignment: Alignment.center,
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.more_horiz_rounded,
                                  color: Colors.white,
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  : Center(
                      // Sized to fit the repair form's three-across tiles
                      // at phone width, where the label wraps to two lines.
                      child: _isResolving
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  onServer
                                      ? Icons.cloud_done_rounded
                                      : widget.icon,
                                  size: 24,
                                  color: onServer
                                      ? AppTheme.success
                                      : AppTheme.primary,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  onServer
                                      ? 'Stored on server'
                                      : 'Tap to add photo',
                                  textAlign: TextAlign.center,
                                  style: context.text.labelMedium!.copyWith(
                                    color: onServer
                                        ? AppTheme.successInkOf(context)
                                        : AppTheme.secondaryInkOf(context),
                                  ),
                                ),
                              ],
                            ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      style: context.text.labelLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    _hasValue
                        ? CupertinoIcons.checkmark_seal_fill
                        : CupertinoIcons.camera,
                    size: 20,
                    color: _hasValue
                        ? AppTheme.success
                        : AppTheme.secondaryInkOf(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _PhotoAction { camera, gallery, view, remove }

/*
/// Full-screen, pinch-to-zoom view of an inline image with EXIF inspector.
Future<void> showPhotoViewer(
  BuildContext context,
  Uint8List bytes, {
  required String title,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (ctx) => _PhotoViewerScreen(bytes: bytes, title: title),
    ),
  );
}

class _PhotoViewerScreen extends StatefulWidget {
  final Uint8List bytes;
  final String title;

  const _PhotoViewerScreen({required this.bytes, required this.title});

  @override
  State<_PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}
*/
// Gene - Nov, 8, 2026: Support optional remote imageUrl in showPhotoViewer and ensure full-screen viewer is always closeable in both light and dark modes.
/// Full-screen, pinch-to-zoom view of an inline or remote image with EXIF inspector.
/*
Future<void> showPhotoViewer(
  BuildContext context,
  Uint8List bytes, {
  required String title,
  String? imageUrl,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (ctx) => _PhotoViewerScreen(
        bytes: bytes,
        title: title,
        imageUrl: imageUrl,
      ),
    ),
  );
}

class _PhotoViewerScreen extends StatefulWidget {
  final Uint8List bytes;
  final String title;
  final String? imageUrl;

  const _PhotoViewerScreen({
    required this.bytes,
    required this.title,
    this.imageUrl,
  });
*/
// Gene - Dec, 8, 2026: add allowExternalNavigation flag to hide Open Location in Maps on view-only records
Future<void> showPhotoViewer(
  BuildContext context,
  Uint8List bytes, {
  required String title,
  String? imageUrl,
  bool allowExternalNavigation = true,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (ctx) => _PhotoViewerScreen(
        bytes: bytes,
        title: title,
        imageUrl: imageUrl,
        allowExternalNavigation: allowExternalNavigation,
      ),
    ),
  );
}

class _PhotoViewerScreen extends StatefulWidget {
  final Uint8List bytes;
  final String title;
  final String? imageUrl;
  final bool allowExternalNavigation;

  const _PhotoViewerScreen({
    required this.bytes,
    required this.title,
    this.imageUrl,
    this.allowExternalNavigation = true,
  });

  @override
  State<_PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends State<_PhotoViewerScreen> {
  ExifMetadata? _metadata;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadExif();
  }

  /*
  Future<void> _loadExif() async {
    final meta = await ExifService.instance.extractExif(widget.bytes);
    if (!mounted) return;
    setState(() {
      _metadata = meta;
      _loading = false;
    });
  }
  */
  // Gene - Nov, 8, 2026: Safely skip EXIF extraction when bytes are empty (e.g. remote URL preview).
  Future<void> _loadExif() async {
    if (widget.bytes.isEmpty) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    final meta = await ExifService.instance.extractExif(widget.bytes);
    if (!mounted) return;
    setState(() {
      _metadata = meta;
      _loading = false;
    });
  }

  void _showExifDetails() {
    final meta = _metadata;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppTheme.darkCard : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              /*
              // iOS Grabber Pill
              Center(
                child: Container(
                  width: 36,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF38383A)
                        : const Color(0xFFD1D1D6),
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              */
              // Gene - Nov, 30, 2026: Removed manual grabber pill because AppTheme.bottomSheetTheme sets showDragHandle: true.
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: AppTheme.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          CupertinoIcons.info_circle_fill,
                          color: AppTheme.primary,
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Photo EXIF Metadata',
                        style: context.text.titleMedium!.copyWith(
                          letterSpacing: -0.3,
                        ),
                      ),
                    ],
                  ),
                  GestureDetector(
                    onTap: () => Navigator.pop(ctx),
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: isDark ? AppTheme.darkInput : AppTheme.fillLight,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        CupertinoIcons.xmark,
                        size: 24,
                        color: isDark ? Colors.white : AppTheme.darkSlate,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Location Section
              _buildMetaGroup(
                isDark: isDark,
                title: 'LOCATION & GPS',
                children: [
                  _MetaRow(
                    icon: CupertinoIcons.location_solid,
                    label: 'Coordinates',
                    value: meta?.dmsCoordinates ?? 'No GPS Recorded',
                    // Shared by the row's icon and its value text, so this is
                    // resolved to the ink (not the bright fill, and not the
                    // legacy sub-contrast textMuted) up front — the value
                    // text may not use a bright AppTheme token.
                    color: meta?.hasGps == true
                        ? AppTheme.successInkOf(context)
                        : AppTheme.secondaryInkOf(context),
                  ),
                  if (meta?.hasGps == true) ...[
                    _MetaRow(
                      icon: CupertinoIcons.map_pin_ellipse,
                      label: 'Decimal',
                      value: meta!.decimalCoordinates,
                    ),
                    if (meta.altitude != null)
                      _MetaRow(
                        icon: CupertinoIcons.arrow_up_circle,
                        label: 'Altitude',
                        value:
                            '${meta.altitude!.toStringAsFixed(1)} m above sea level',
                      ),
                  ],
                ],
              ),
              const SizedBox(height: 12),

              // Capture & Device Info
              _buildMetaGroup(
                isDark: isDark,
                title: 'TIMESTAMP & DEVICE',
                children: [
                  _MetaRow(
                    icon: CupertinoIcons.time,
                    label: 'Captured At',
                    value: meta?.captureTime != null
                        ? DateFormat('MMM d, yyyy  h:mm:ss a')
                            .format(meta!.captureTime!)
                        : 'Current field capture',
                  ),
                  _MetaRow(
                    icon: CupertinoIcons.device_phone_portrait,
                    label: 'Hardware / App',
                    value: meta?.software ?? 'SwitchFiber Tech Terminal',
                  ),
                  _MetaRow(
                    icon: CupertinoIcons.doc_text,
                    label: 'File Size (Compressed)',
                    value: meta?.formattedSize.isNotEmpty == true
                        ? '${meta!.formattedSize} (Optimized for upload)'
                        : '${DataUrl.formatBytes(widget.bytes.length)} (Compressed)',
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // External Maps Action
              /*
              if (meta?.hasGps == true)
              */
              // Gene - Dec, 8, 2026: hide external maps launch when viewing photos in read-only mode
              if (widget.allowExternalNavigation && meta?.hasGps == true)
                SizedBox(
                  width: double.infinity,
                  child: CupertinoButton(
                    color: AppTheme.primary,
                    borderRadius: BorderRadius.circular(10),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    onPressed: () {
                      MapNavigationService.navigateToCoordinates(
                        latitude: meta!.latitude!,
                        longitude: meta.longitude!,
                        destinationLabel: 'Photo location',
                      );
                    },
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(CupertinoIcons.map,
                            size: 24, color: Colors.white),
                        const SizedBox(width: 8),
                        Text(
                          'Open Location in Maps',
                          style: context.text.labelLarge!.copyWith(
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMetaGroup({
    required bool isDark,
    required String title,
    required List<Widget> children,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            title,
            style: context.text.labelSmall!.copyWith(letterSpacing: 0.6),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: isDark ? AppTheme.darkInput : AppTheme.fillLight,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
              width: 0.5,
            ),
          ),
          child: Column(
            children: [
              for (int i = 0; i < children.length; i++) ...[
                children[i],
                if (i < children.length - 1)
                  Divider(
                    height: 1,
                    indent: 40,
                    color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /*
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title,
            style: context.text.titleMedium!.copyWith(color: Colors.white)),
        actions: [
          IconButton(
            tooltip: 'View Photo EXIF Metadata',
            icon: _loading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(CupertinoIcons.info_circle, size: 22),
            onPressed: _loading ? null : _showExifDetails,
          ),
        ],
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 5,
          child:
              Image.memory(widget.bytes, cacheWidth: 1200, fit: BoxFit.contain),
        ),
      ),
    );
  }
  */
  // Gene - Nov, 8, 2026: Fixed invisible close/EXIF buttons in Light Mode (where AppTheme.lightTheme iconButtonTheme/appBarTheme forced dark #17150F ink on black background), added explicit high-contrast Close button, bottom Close pill, and vertical swipe-to-dismiss.
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white, size: 24),
        actionsIconTheme: const IconThemeData(color: Colors.white, size: 24),
        leading: IconButton(
          key: const ValueKey('photo_viewer_close_button'),
          tooltip: 'Close',
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: Colors.white.withValues(alpha: 0.16),
          ),
          icon: const Icon(Icons.close_rounded, color: Colors.white, size: 24),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          widget.title,
          style: context.text.titleMedium!.copyWith(color: Colors.white),
        ),
        actions: [
          if (widget.bytes.isNotEmpty)
            IconButton(
              tooltip: 'View Photo EXIF Metadata',
              style: IconButton.styleFrom(
                foregroundColor: Colors.white,
              ),
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(
                      CupertinoIcons.info_circle,
                      color: Colors.white,
                      size: 24,
                    ),
              onPressed: _loading ? null : _showExifDetails,
            ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onVerticalDragEnd: (details) {
              if ((details.primaryVelocity ?? 0) > 300) {
                Navigator.of(context).pop();
              }
            },
            child: Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5,
                child: widget.bytes.isNotEmpty
                    ? Image.memory(
                        widget.bytes,
                        cacheWidth: 1200,
                        fit: BoxFit.contain,
                      )
                    : (widget.imageUrl != null &&
                            widget.imageUrl!.trim().isNotEmpty
                        ? Image.network(
                            widget.imageUrl!,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white54,
                              size: 48,
                            ),
                          )
                        : const SizedBox.shrink()),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: SafeArea(
              top: false,
              child: Center(
                child: TextButton.icon(
                  key: const ValueKey('photo_viewer_bottom_close_button'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(
                    Icons.close_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  label: Text(
                    'Close',
                    style: context.text.labelLarge!.copyWith(
                      color: Colors.white,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.18),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? color;

  const _MetaRow({
    required this.icon,
    required this.label,
    required this.value,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: [
          Icon(icon,
              size: 20, color: color ?? AppTheme.secondaryInkOf(context)),
          const SizedBox(width: 10),
          Text(
            label,
            style: context.text.bodySmall,
          ),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: context.text.labelMedium!.copyWith(color: color),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
