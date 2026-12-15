import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../../core/services/photo_storage_service.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/data_url.dart';
import '../../reports/widgets/photo_capture_tile.dart' show showPhotoViewer;
import '../models/job_order_images_model.dart';
import '../models/job_order_model.dart';

/// Read-only grid of the photo proofs and signature attached to a job.
///
/// Inline images open a zoomable viewer; values the app cannot render (paths
/// the office uploaded) are listed as stored on the server.
class JobPhotoGallery extends StatelessWidget {
  final JobOrderDto job;
  // Gene - Nov 5, 2026: Added optional serverImages to support rendering base64 photo proofs from GetJobOrderImage.
  final JobOrderImagesDto? serverImages;
  // Gene - Dec, 8, 2026: control external map launch from photo EXIF sheet
  final bool allowExternalNavigation;

  /*
  const JobPhotoGallery({super.key, required this.job, this.serverImages});
  */
  const JobPhotoGallery({
    super.key,
    required this.job,
    this.serverImages,
    this.allowExternalNavigation = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final entries = <(String, String, Uint8List?)>[
      for (final p in JobPhoto.values)
        if (job.hasImage(p) || _serverBytesFor(p) != null)
          (p.label, job.imageFor(p) ?? '', _serverBytesFor(p)),
      if (job.hasSignature || serverImages?.clientSignature?.bytes != null)
        (
          'Subscriber Signature',
          job.clientSignature ?? '',
          serverImages?.clientSignature?.bytes
        ),
    ];

    if (entries.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: isDark ? AppTheme.darkInput : AppTheme.lightBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
            width: 0.5,
          ),
        ),
        child: Row(
          children: [
            const Icon(CupertinoIcons.camera,
                size: 20, color: AppTheme.primary),
            const SizedBox(width: 8),
            // Wraps at large text instead of overflowing the tile.
            Expanded(
              child:
                  Text('No photos attached yet', style: context.text.bodySmall),
            ),
          ],
        ),
      );
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 0.85,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final (label, value, serverBytes) = entries[index];
        final bytes = serverBytes ??
            (PhotoStorageService.instance.resolveBytes(value) ??
                DataUrl.decode(value));
        return _PhotoThumb(
          label: label,
          bytes: bytes,
          isDark: isDark,
          /*
          onTap: bytes == null
              ? null
              : () => showPhotoViewer(context, bytes, title: label),
          */
          onTap: bytes == null
              ? null
              : () => showPhotoViewer(
                    context,
                    bytes,
                    title: label,
                    allowExternalNavigation: allowExternalNavigation,
                  ),
        );
      },
    );
  }

  // Gene - Nov 5, 2026: Resolves base64 bytes for a standard JobPhoto proof from serverImages if present.
  Uint8List? _serverBytesFor(JobPhoto p) {
    if (serverImages == null) return null;
    return switch (p) {
      JobPhoto.setup => serverImages!.setupImage?.bytes,
      JobPhoto.routerReading => serverImages!.routerReadingImage?.bytes,
      JobPhoto.boxReading => serverImages!.boxReadingImage?.bytes,
      JobPhoto.signedContract => serverImages!.signedContractImage?.bytes,
      JobPhoto.portLabel => serverImages!.portLabelImage?.bytes,
      // Gene - Dec, 15, 2026: show Speed Test server bytes in JO photo gallery
      JobPhoto.speedtest => serverImages!.speedtestImage?.bytes,
      JobPhoto.houseFront => serverImages!.houseFront?.bytes,
      /*
      _ => null,
      */
    };
  }
}

class _PhotoThumb extends StatelessWidget {
  final String label;
  final Uint8List? bytes;
  final bool isDark;
  final VoidCallback? onTap;

  const _PhotoThumb({
    required this.label,
    required this.bytes,
    required this.isDark,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final data = bytes;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppTheme.darkInput : AppTheme.lightBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
            width: 0.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: data != null
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.memory(
                          data,
                          cacheWidth: 300,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        ),
                        // GPS Badge
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.success.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(CupertinoIcons.location_fill,
                                    color: Colors.white, size: 20),
                                const SizedBox(width: 2),
                                Text(
                                  'GPS',
                                  style: context.text.labelMedium!
                                      .copyWith(color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    )
                  : Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.cloud_done_rounded,
                              size: 22, color: AppTheme.success),
                          const SizedBox(height: 4),
                          Text('On server', style: context.text.labelSmall),
                        ],
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: context.text.labelMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
