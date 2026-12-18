// Gene - Dec, 14, 2026: Shared Land Mark and Front of House photo preview strip for JO and SO list dropdowns.
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../features/reports/widgets/photo_capture_tile.dart'
    show showPhotoViewer;
import '../services/photo_storage_service.dart';
import '../theme/app_text.dart';
import '../theme/app_theme.dart';
import '../utils/data_url.dart';

class _ResolvedRefPhoto {
  final Uint8List? bytes;
  final String? httpUrl;
  final bool isServerPathOnly;

  const _ResolvedRefPhoto({
    this.bytes,
    this.httpUrl,
    this.isServerPathOnly = false,
  });
}

class OrderReferencePhotosStrip extends StatelessWidget {
  final String? landmarkValue;
  final Uint8List? landmarkBytes;
  final String? houseFrontValue;
  final Uint8List? houseFrontBytes;
  final bool isLoading;
  final bool allowExternalNavigation;
  final Key? landmarkCardKey;
  final Key? houseFrontCardKey;

  const OrderReferencePhotosStrip({
    super.key,
    this.landmarkValue,
    this.landmarkBytes,
    this.houseFrontValue,
    this.houseFrontBytes,
    this.isLoading = false,
    this.allowExternalNavigation = true,
    this.landmarkCardKey,
    this.houseFrontCardKey,
  });

  static bool isRawImagePath(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    return trimmed.contains('\\') ||
        trimmed.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(trimmed) ||
        RegExp(r'\.(jpe?g|png|webp|gif)$', caseSensitive: false)
            .hasMatch(trimmed);
  }

  static final RegExp _googleDriveIdPattern = RegExp(
    r'(?:drive\.google\.com/(?:file/d/|open\?id=|uc\?(?:[^#\s]*&)?id=)|lh3\.googleusercontent\.com/d/)([a-zA-Z0-9_-]+)',
    caseSensitive: false,
  );

  // Gene - Dec, 18, 2026: turn Google Drive view links into direct image URLs
  static String normalizeDirectImageUrl(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    final match = _googleDriveIdPattern.firstMatch(trimmed);
    final id = match?.group(1);
    if (id != null && id.isNotEmpty) {
      return 'https://lh3.googleusercontent.com/d/$id';
    }
    return trimmed;
  }

  static bool isLocallyRenderableOrHttp(String? value) {
    final clean = value?.trim() ?? '';
    if (clean.isEmpty) return false;
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      return true;
    }
    return PhotoStorageService.instance.resolveBytes(clean) != null ||
        DataUrl.decode(clean) != null;
  }

  static _ResolvedRefPhoto? _resolveSlot(
    String? rawValue,
    Uint8List? serverBytes,
  ) {
    if (serverBytes != null && serverBytes.isNotEmpty) {
      return _ResolvedRefPhoto(bytes: serverBytes);
    }
    final clean = rawValue?.trim() ?? '';
    if (clean.isEmpty) return null;
    final bytes = PhotoStorageService.instance.resolveBytes(clean) ??
        DataUrl.decode(clean);
    if (bytes != null && bytes.isNotEmpty) {
      return _ResolvedRefPhoto(bytes: bytes);
    }
    /*
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      return _ResolvedRefPhoto(httpUrl: clean);
    }
    */
    // Gene - Dec, 18, 2026: convert Google Drive viewer URLs before building network images
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      return _ResolvedRefPhoto(httpUrl: normalizeDirectImageUrl(clean));
    }
    if (isRawImagePath(clean)) {
      return const _ResolvedRefPhoto(isServerPathOnly: true);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final houseFront = _resolveSlot(houseFrontValue, houseFrontBytes);
    final rawLandmark = landmarkValue?.trim() ?? '';
    final rawHouse = houseFrontValue?.trim() ?? '';
    final duplicateValue = landmarkBytes == null &&
        rawLandmark.isNotEmpty &&
        rawHouse.isNotEmpty &&
        rawLandmark == rawHouse;
    final landmark =
        duplicateValue ? null : _resolveSlot(landmarkValue, landmarkBytes);

    if (landmark == null && houseFront == null) {
      return const SizedBox.shrink();
    }

    final stackVertically =
        (MediaQuery.textScalerOf(context).scale(16) / 16) > 1.3 ||
            MediaQuery.sizeOf(context).width < 340;

    final landmarkTile = landmark == null
        ? null
        : _ReferencePhotoTile(
            key: landmarkCardKey,
            label: 'Land Mark',
            icon: Icons.photo_camera_outlined,
            photo: landmark,
            isLoading: isLoading,
            allowExternalNavigation: allowExternalNavigation,
          );
    final houseFrontTile = houseFront == null
        ? null
        : _ReferencePhotoTile(
            key: houseFrontCardKey,
            label: 'Front of House',
            icon: CupertinoIcons.house_fill,
            photo: houseFront,
            isLoading: isLoading,
            allowExternalNavigation: allowExternalNavigation,
          );

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: (landmarkTile != null && houseFrontTile != null && !stackVertically)
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: landmarkTile),
                const SizedBox(width: 8),
                Expanded(child: houseFrontTile),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (landmarkTile != null) landmarkTile,
                if (landmarkTile != null && houseFrontTile != null)
                  const SizedBox(height: 8),
                if (houseFrontTile != null) houseFrontTile,
              ],
            ),
    );
  }
}

class _ReferencePhotoTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final _ResolvedRefPhoto photo;
  final bool isLoading;
  final bool allowExternalNavigation;

  const _ReferencePhotoTile({
    super.key,
    required this.label,
    required this.icon,
    required this.photo,
    required this.isLoading,
    required this.allowExternalNavigation,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canOpen = photo.bytes != null || photo.httpUrl != null;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkInput : AppTheme.lightBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canOpen
            ? () {
                showPhotoViewer(
                  context,
                  photo.bytes ?? Uint8List(0),
                  title: label,
                  imageUrl: photo.bytes == null ? photo.httpUrl : null,
                  allowExternalNavigation: allowExternalNavigation,
                );
              }
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: AppTheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall!.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 112,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (photo.bytes != null)
                    Image.memory(
                      photo.bytes!,
                      fit: BoxFit.cover,
                      cacheWidth: 480,
                    )
                  else if (photo.httpUrl != null)
                    Image.network(
                      photo.httpUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              CupertinoIcons.link,
                              size: 24,
                              color: AppTheme.primary,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Tap to view',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.labelSmall!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (isLoading)
                    const Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.photo_on_rectangle,
                              size: 24,
                              color: AppTheme.secondaryInkOf(context),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Stored on server',
                              style: context.text.labelSmall!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (canOpen)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(
                          CupertinoIcons.zoom_in,
                          size: 20,
                          color: Colors.white,
                        ),
                      ),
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
