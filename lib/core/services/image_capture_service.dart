import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import '../utils/data_url.dart';
import 'exif_service.dart';
import 'location_service.dart';
import 'photo_storage_service.dart';

Uint8List _injectGpsExifIsolateTask(
  ({
    Uint8List bytes,
    double latitude,
    double longitude,
    double? altitude,
    DateTime timestamp,
    String? technicianEmail,
  }) args,
) {
  return ExifService().injectGpsExif(
    args.bytes,
    latitude: args.latitude,
    longitude: args.longitude,
    altitude: args.altitude,
    timestamp: args.timestamp,
    technicianEmail: args.technicianEmail,
  );
}

/// Captures a photo from the camera or gallery, compresses it (1280px, ~72% quality JPEG),
/// injects GPS coordinates and technician metadata into EXIF, and writes/returns it cleanly.
class ImageCaptureService {
  static final ImageCaptureService instance = ImageCaptureService();

  /*
  static const double maxDimension = 1600;
  static const int quality = 80;
  */
  // Gene - Nov, 28, 2026: Tighten photo compression to 1280px / quality 72 (~200-400 KB) via flutter_image_compress and support disk-backed pending_media capture.
  static const double maxDimension = 1280;
  static const int quality = 72;

  final ImagePicker _picker;
  final LocationService _locationService;
  final ExifService _exifService;

  ImageCaptureService({
    ImagePicker? picker,
    LocationService? locationService,
    ExifService? exifService,
  })  : _picker = picker ?? ImagePicker(),
        _locationService = locationService ?? LocationService.instance,
        _exifService = exifService ?? ExifService.instance;

  Future<({Uint8List bytes, String mimeType})?> _captureProcessedBytes(
    ImageSource source, {
    double? fallbackLat,
    double? fallbackLng,
    String? technicianEmail,
  }) async {
    final file = await _picker.pickImage(
      source: source,
      maxWidth: maxDimension,
      maxHeight: maxDimension,
      imageQuality: quality,
      requestFullMetadata: true,
    );
    if (file == null) return null;

    Uint8List bytes = await file.readAsBytes();
    // Gene - Nov, 28, 2026: Compress JPEG to max 1280px / quality 72 (~200-400 KB) while preserving EXIF metadata; gracefully falls back if codec plugin is unavailable (tests).
    try {
      final compressed = await FlutterImageCompress.compressWithList(
        bytes,
        minWidth: 1280,
        minHeight: 1280,
        quality: quality,
        keepExif: true,
        format: CompressFormat.jpeg,
      );
      if (compressed.isNotEmpty) {
        bytes = compressed;
      }
    } catch (_) {}

    // Query current high-accuracy GPS fix from device
    double? lat = fallbackLat;
    double? lng = fallbackLng;
    double? alt;

    try {
      final pos = await _locationService.getCurrentPosition();
      if (pos != null) {
        lat = pos.latitude;
        lng = pos.longitude;
        alt = pos.altitude;
      }
    } catch (_) {}

    // Only inject GPS EXIF if a verified GPS fix or explicit coordinates were acquired.
    // Never fall back to dummy/plant center coordinates to avoid spoofing unverified locations.
    if (lat != null && lng != null) {
      final now = DateTime.now();
      if (identical(_exifService, ExifService.instance)) {
        try {
          bytes = await compute(_injectGpsExifIsolateTask, (
            bytes: bytes,
            latitude: lat,
            longitude: lng,
            altitude: alt,
            timestamp: now,
            technicianEmail: technicianEmail,
          ));
        } catch (_) {
          bytes = _exifService.injectGpsExif(
            bytes,
            latitude: lat,
            longitude: lng,
            altitude: alt,
            timestamp: now,
            technicianEmail: technicianEmail,
          );
        }
      } else {
        bytes = _exifService.injectGpsExif(
          bytes,
          latitude: lat,
          longitude: lng,
          altitude: alt,
          timestamp: now,
          technicianEmail: technicianEmail,
        );
      }
    }

    return (bytes: bytes, mimeType: _mimeTypeFor(file));
  }

  /// Null when the technician cancels.
  /// Compresses the image and embeds GPS EXIF tags directly into the JPEG file.
  Future<String?> pickAsDataUrl(
    ImageSource source, {
    double? fallbackLat,
    double? fallbackLng,
    String? technicianEmail,
  }) async {
    final captured = await _captureProcessedBytes(
      source,
      fallbackLat: fallbackLat,
      fallbackLng: fallbackLng,
      technicianEmail: technicianEmail,
    );
    if (captured == null) return null;
    return DataUrl.encode(captured.bytes, mimeType: captured.mimeType);
  }

  /// Captures a photo, compresses it to max 1280px / ~72% JPEG, injects EXIF,
  /// and writes raw bytes directly to `<appDocumentsDir>/pending_media/<uuid>.<ext>`
  /// without a redundant Base64 encode/decode roundtrip.
  Future<String?> pickAsPendingMediaFile(
    ImageSource source, {
    double? fallbackLat,
    double? fallbackLng,
    String? technicianEmail,
  }) async {
    final captured = await _captureProcessedBytes(
      source,
      fallbackLat: fallbackLat,
      fallbackLng: fallbackLng,
      technicianEmail: technicianEmail,
    );
    if (captured == null) return null;
    final ext = _extensionForMime(captured.mimeType);
    return PhotoStorageService.instance.savePendingMediaBytes(
      captured.bytes,
      extension: ext,
    );
  }

  static String _extensionForMime(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower == 'image/png') return 'png';
    if (lower == 'image/webp') return 'webp';
    if (lower == 'image/gif') return 'gif';
    return 'jpg';
  }

  static String _mimeTypeFor(XFile file) {
    final declared = file.mimeType;
    if (declared != null && declared.startsWith('image/')) return declared;
    final name = file.name.toLowerCase();
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }
}
