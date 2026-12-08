import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../utils/data_url.dart';

/// Manages filesystem persistence for photo proofs and subscriber signatures.
///
/// Offloading Base64 images and drawn signatures to discrete files in the
/// application documents directory prevents SQLite rows from exceeding the
/// 2MB Android CursorWindow limit and eliminates high memory bloat in
/// reactive database queries.
class PhotoStorageService {
  static PhotoStorageService instance = PhotoStorageService();

  Directory? _customDirectory;

  /// Override base directory for unit tests.
  void setDirectoryForTesting(Directory? dir) {
    _customDirectory = dir;
  }

  /// Get the directory where local proof photos are saved.
  Future<Directory> get photosDirectory async {
    if (_customDirectory != null) {
      final dir = Directory(p.join(_customDirectory!.path, 'photos'));
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return dir;
    }
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'photos'));
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      final temp = Directory.systemTemp;
      final dir = Directory(p.join(temp.path, 'photos'));
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return dir;
    }
  }

  /// Persists a photo or signature data URL to disk as a `.jpg` or `.png` file.
  ///
  /// If [dataUrlOrPath] is already a local file path or server path, it is
  /// returned as-is.
  /// If it is a data URL (`data:image/...;base64,...`), it is decoded and
  /// written to a dedicated file on disk, returning the local file path.
  Future<String?> savePhotoLocally(
    String? dataUrlOrPath, {
    required String tag,
    int? entityId,
  }) async {
    if (dataUrlOrPath == null) return null;
    final trimmed = dataUrlOrPath.trim();
    if (trimmed.isEmpty) return '';

    if (!DataUrl.isDataUrl(trimmed)) {
      return trimmed;
    }

    final bytes = DataUrl.decode(trimmed);
    if (bytes == null || bytes.isEmpty) return null;

    final mime = DataUrl.mimeTypeOf(trimmed) ?? 'image/jpeg';
    final ext = mime == 'image/png' ? 'png' : 'jpg';

    final dir = await photosDirectory;
    final idPart = entityId != null ? 'id_${entityId}_' : '';
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final filename = '$idPart${tag}_$timestamp.$ext';
    final file = File(p.join(dir.path, filename));

    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Synchronously or quickly resolves bytes for an image reference.
  ///
  /// Handles:
  /// 1. Base64 data URLs (`data:image/...`).
  /// 2. Local filesystem paths (`/data/...` or `file:///...`).
  /// Returns `null` if the reference is empty or the file does not exist.
  Uint8List? resolveBytes(String? pathOrDataUrl) {
    if (pathOrDataUrl == null || pathOrDataUrl.trim().isEmpty) return null;
    final trimmed = pathOrDataUrl.trim();

    if (DataUrl.isDataUrl(trimmed)) {
      return DataUrl.decode(trimmed);
    }

    try {
      final filePath = trimmed.startsWith('file://')
          ? Uri.parse(trimmed).toFilePath()
          : trimmed;
      final file = File(filePath);
      if (file.existsSync()) {
        return file.readAsBytesSync();
      }
    } catch (_) {}

    return null;
  }

  /// Converts a local file path back into a Base64 data URL for API uploads.
  ///
  /// If [pathOrDataUrl] is already a data URL or relative server path (e.g.
  /// `uploads/...`), it is returned as-is.
  Future<String?> resolveToDataUrl(String? pathOrDataUrl) async {
    if (pathOrDataUrl == null) return null;
    final trimmed = pathOrDataUrl.trim();
    if (trimmed.isEmpty) return '';

    if (DataUrl.isDataUrl(trimmed)) return trimmed;

    // Remote server relative or Windows path (e.g. "uploads/job_813.jpg" or "D:\Switch\Images\...")
    /*
    if (!trimmed.startsWith('/') &&
        !trimmed.startsWith('file://') &&
        !trimmed.contains(':\\')) {
      return trimmed;
    }
    */
    if (!_isLocalFilePath(trimmed)) {
      return trimmed;
    }

    try {
      final filePath = trimmed.startsWith('file://')
          ? Uri.parse(trimmed).toFilePath()
          : trimmed;
      final file = File(filePath);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        final isPng = filePath.toLowerCase().endsWith('.png');
        final mime = isPng ? 'image/png' : 'image/jpeg';
        return DataUrl.encode(bytes, mimeType: mime);
      }
    } catch (_) {}

    return trimmed;
  }

  /// Synchronously converts a local file path back into a Base64 data URL.
  String? resolveToDataUrlSync(String? pathOrDataUrl) {
    if (pathOrDataUrl == null) return null;
    final trimmed = pathOrDataUrl.trim();
    if (trimmed.isEmpty) return '';

    if (DataUrl.isDataUrl(trimmed)) return trimmed;

    // Remote server relative or Windows path (e.g. "uploads/job_813.jpg" or "D:\Switch\Images\...")
    /*
    if (!trimmed.startsWith('/') &&
        !trimmed.startsWith('file://') &&
        !trimmed.contains(':\\')) {
      return trimmed;
    }
    */
    if (!_isLocalFilePath(trimmed)) {
      return trimmed;
    }

    try {
      final filePath = trimmed.startsWith('file://')
          ? Uri.parse(trimmed).toFilePath()
          : trimmed;
      final file = File(filePath);
      if (file.existsSync()) {
        final bytes = file.readAsBytesSync();
        final isPng = filePath.toLowerCase().endsWith('.png');
        final mime = isPng ? 'image/png' : 'image/jpeg';
        return DataUrl.encode(bytes, mimeType: mime);
      }
    } catch (_) {}

    return trimmed;
  }

  /// Whether [value] is an image this phone captured (a data URL or a file
  /// on this device) rather than a name or URL the server handed out.
  // Gene - Nov, 30, 2026: Only treat Windows drive-letter paths (e.g. D:\Switch\Images\...) as local files when running on Windows so remote Azure server paths are never misclassified as local captures on Android/iOS/macOS.
  bool _isLocalFilePath(String trimmed) =>
      trimmed.startsWith('/') ||
      trimmed.startsWith('file://') ||
      (Platform.isWindows && trimmed.contains(':\\'));

  bool isCapturedImage(String? value) {
    if (value == null) return false;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    /*
    return DataUrl.isDataUrl(trimmed) ||
        trimmed.startsWith('/') ||
        trimmed.startsWith('file://') ||
        trimmed.contains(':\\');
    */
    return DataUrl.isDataUrl(trimmed) || _isLocalFilePath(trimmed);
  }

  /// Get the directory where pending offline upload photos are stored (`pending_media`).
  // Gene - Nov, 28, 2026: Added pending_media UUID file storage helpers so compressed photos stay out of SQLite/ps_crud.
  Future<Directory> get pendingMediaDirectory async {
    if (_customDirectory != null) {
      final dir = Directory(p.join(_customDirectory!.path, 'pending_media'));
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return dir;
    }
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'pending_media'));
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      final temp = Directory.systemTemp;
      final dir = Directory(p.join(temp.path, 'pending_media'));
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return dir;
    }
  }

  Future<String> savePendingMediaBytes(
    Uint8List bytes, {
    String extension = 'jpg',
  }) async {
    final dir = await pendingMediaDirectory;
    final cleanExt = extension.replaceAll('.', '').trim();
    final filename =
        '${const Uuid().v4()}.${cleanExt.isEmpty ? 'jpg' : cleanExt}';
    final file = File(p.join(dir.path, filename));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Resolves a data URL or existing local file path into `<appDocumentsDir>/pending_media/<uuid>.<ext>`.
  /// Returns `''` when [value] is empty string (deletion request), or `null` for unchanged server paths/null.
  Future<String?> savePendingMediaFromValue(
    String? value, {
    bool isSignature = false,
  }) async {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';

    if (DataUrl.isDataUrl(trimmed)) {
      final bytes = DataUrl.decode(trimmed);
      if (bytes == null || bytes.isEmpty) return null;
      final mime = DataUrl.mimeTypeOf(trimmed) ??
          (isSignature ? 'image/png' : 'image/jpeg');
      final ext = mime == 'image/png' ? 'png' : 'jpg';
      return savePendingMediaBytes(bytes, extension: ext);
    }

    /*
    if (trimmed.startsWith('/') ||
        trimmed.startsWith('file://') ||
        trimmed.contains(':\\')) {
    */
    if (_isLocalFilePath(trimmed)) {
      final localPath = trimmed.startsWith('file://')
          ? Uri.parse(trimmed).toFilePath()
          : trimmed;
      if (localPath.contains('pending_media')) {
        return localPath;
      }
      final bytes = resolveBytes(localPath);
      if (bytes != null && bytes.isNotEmpty) {
        final ext = (localPath.toLowerCase().endsWith('.png') || isSignature)
            ? 'png'
            : 'jpg';
        return savePendingMediaBytes(bytes, extension: ext);
      }
      return localPath;
    }

    // Server path / filename (unchanged remote photo).
    return null;
  }

  /// Delete a stored local file if it exists in the photos or pending_media directory.
  Future<void> deletePhotoFile(String? filePath) async {
    if (filePath == null || filePath.trim().isEmpty) return;
    try {
      final file = File(filePath.trim());
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  // Gene - Dec, 8, 2026: remove all saved photos and pending media on logout or account switch
  Future<void> clearLocalPhotos() async {
    if (_customDirectory == null &&
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    for (final getDir in [() => photosDirectory, () => pendingMediaDirectory]) {
      try {
        final dir = await getDir();
        if (dir.existsSync()) {
          await dir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }
}
