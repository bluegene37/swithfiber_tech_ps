// Gene - Nov, 28, 2026: Lazy disk-backed cache for remote site images fetched via authenticated GET endpoints, with local pending_attachments overlay and eviction.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class RemotePhotoCacheService {
  static final RemotePhotoCacheService instance =
      RemotePhotoCacheService._internal();

  RemotePhotoCacheService._internal();

  Directory? _customCacheDir;
  // Gene - Dec, 18, 2026: notify listeners such as ApplicationPhotoService when all cached photos are wiped
  final List<void Function()> _invalidateAllListeners = <void Function()>[];

  void addInvalidateAllListener(void Function() listener) {
    if (!_invalidateAllListeners.contains(listener)) {
      _invalidateAllListeners.add(listener);
    }
  }

  void setCacheDirectoryForTesting(Directory? dir) {
    _customCacheDir = dir;
  }

  static String _sanitizeKey(String key) =>
      key.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_.-]'), '_');

  Future<Directory?> _resolveBaseDir() async {
    if (_customCacheDir != null) {
      return _customCacheDir!;
    }
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      // Avoid cross-test contamination in shared Directory.systemTemp unless
      // a test explicitly configures setCacheDirectoryForTesting.
      return null;
    }
    try {
      return await getTemporaryDirectory();
    } catch (_) {
      return Directory.systemTemp;
    }
  }

  Future<Directory?> _ensureEntityDir(String entityType, String key) async {
    final safeKey = _sanitizeKey(key);
    if (safeKey.isEmpty) return null;
    final base = await _resolveBaseDir();
    if (base == null) return null;
    final dir =
        Directory(p.join(base.path, 'remote_photos', entityType, safeKey));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Map<String, dynamic>?> _readJsonFromDir(Directory? dir) async {
    try {
      if (dir == null) return null;
      final file = File(p.join(dir.path, 'images.json'));
      if (!file.existsSync()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  Future<void> _writeJsonToDir(
    Directory? dir,
    Map<String, dynamic> payload,
  ) async {
    try {
      if (dir == null) return;
      final file = File(p.join(dir.path, 'images.json'));
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> readCachedJsonByKey(
    String entityType,
    String key,
  ) async {
    final dir = await _ensureEntityDir(entityType, key);
    return _readJsonFromDir(dir);
  }

  Future<void> writeCachedJsonByKey(
    String entityType,
    String key,
    Map<String, dynamic> payload,
  ) async {
    final dir = await _ensureEntityDir(entityType, key);
    await _writeJsonToDir(dir, payload);
  }

  /*
  Future<Directory?> _entityDir(String entityType, int entityId) async {
    Directory base;
    if (_customCacheDir != null) {
      base = _customCacheDir!;
    } else if (Platform.environment.containsKey('FLUTTER_TEST')) {
      // Avoid cross-test contamination in shared Directory.systemTemp unless
      // a test explicitly configures setCacheDirectoryForTesting.
      return null;
    } else {
      try {
        base = await getTemporaryDirectory();
      } catch (_) {
        base = Directory.systemTemp;
      }
    }
    final dir =
        Directory(p.join(base.path, 'remote_photos', entityType, '$entityId'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Map<String, dynamic>?> readCachedJson(
    String entityType,
    int entityId,
  ) async {
    try {
      final dir = await _entityDir(entityType, entityId);
      if (dir == null) return null;
      final file = File(p.join(dir.path, 'images.json'));
      if (!file.existsSync()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  Future<void> writeCachedJson(
    String entityType,
    int entityId,
    Map<String, dynamic> payload,
  ) async {
    try {
      final dir = await _entityDir(entityType, entityId);
      if (dir == null) return;
      final file = File(p.join(dir.path, 'images.json'));
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {}
  }
  */
  Future<Map<String, dynamic>?> readCachedJson(
    String entityType,
    int entityId,
  ) =>
      readCachedJsonByKey(entityType, '$entityId');

  Future<void> writeCachedJson(
    String entityType,
    int entityId,
    Map<String, dynamic> payload,
  ) =>
      writeCachedJsonByKey(entityType, '$entityId', payload);

  Future<void> invalidate(String entityType, [int? entityId]) async {
    try {
      Directory base;
      if (_customCacheDir != null) {
        base = _customCacheDir!;
      } else if (Platform.environment.containsKey('FLUTTER_TEST')) {
        return;
      } else {
        try {
          base = await getTemporaryDirectory();
        } catch (_) {
          base = Directory.systemTemp;
        }
      }
      final root = entityId != null
          ? Directory(
              p.join(base.path, 'remote_photos', entityType, '$entityId'),
            )
          : Directory(p.join(base.path, 'remote_photos', entityType));
      if (root.existsSync()) {
        await root.delete(recursive: true);
      }
    } catch (_) {}
  }

  // Gene - Dec, 8, 2026: wipe all cached remote site photos on logout or account switch
  /*
  Future<void> invalidateAll() async {
    try {
      Directory base;
      if (_customCacheDir != null) {
        base = _customCacheDir!;
      } else if (Platform.environment.containsKey('FLUTTER_TEST')) {
        return;
      } else {
        try {
          base = await getTemporaryDirectory();
        } catch (_) {
          base = Directory.systemTemp;
        }
      }
      final root = Directory(p.join(base.path, 'remote_photos'));
      if (root.existsSync()) {
        await root.delete(recursive: true);
      }
    } catch (_) {}
  }
  */
  // Gene - Dec, 18, 2026: notify cache listeners even when disk caching is skipped in tests
  Future<void> invalidateAll() async {
    try {
      final base = await _resolveBaseDir();
      if (base != null) {
        final root = Directory(p.join(base.path, 'remote_photos'));
        if (root.existsSync()) {
          await root.delete(recursive: true);
        }
      }
    } catch (_) {}
    for (final listener in List<void Function()>.of(_invalidateAllListeners)) {
      try {
        listener();
      } catch (_) {}
    }
  }
}
