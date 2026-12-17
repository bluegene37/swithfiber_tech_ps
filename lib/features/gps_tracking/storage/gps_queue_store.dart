import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite_async/sqlite_async.dart';

import '../models/gps_models.dart';

/// Dedicated local SQLite buffer (`gps_queue`) completely isolated from
/// PowerSync's `ps_crud` upload queue.
///
/// Storing high-frequency GPS breadcrumbs outside PowerSync guarantees zero
/// impact on Work Order / Service Order CDC replication and `ps_crud` upload
/// ordering.
class GpsQueueStore {
  static const int maxQueueRows = 10000;
  static const String _dbFilename = 'switchfiber_gps_queue.db';

  final SqliteDatabase? _injectedDb;
  final Directory? _tempDir;
  SqliteDatabase? _db;
  Future<SqliteDatabase>? _initFuture;
  bool _closed = false;

  GpsQueueStore()
      : _injectedDb = null,
        _tempDir = null;

  @visibleForTesting
  GpsQueueStore.forTesting({SqliteDatabase? db, Directory? tempDir})
      : _injectedDb = db,
        _tempDir = tempDir ??
            (db == null
                ? Directory.systemTemp.createTempSync('switchfiber_gps_test_')
                : null);

  bool get isTestingStore => _injectedDb != null || _tempDir != null;

  /// Initializes the standalone SQLite database and creates `gps_queue`.
  Future<void> initialize() async {
    await _ensureOpen();
  }

  Future<SqliteDatabase> _ensureOpen() {
    if (_closed) {
      throw StateError('GpsQueueStore is closed.');
    }
    final existing = _db;
    if (existing != null) return Future<SqliteDatabase>.value(existing);
    final pending = _initFuture;
    if (pending != null) return pending;

    final future = _openAndMigrate();
    _initFuture = future;
    return future;
  }

  Future<SqliteDatabase> _openAndMigrate() async {
    try {
      final SqliteDatabase database;
      if (_injectedDb != null) {
        database = _injectedDb;
      } else if (_tempDir != null) {
        final dbPath = p.join(_tempDir.path, _dbFilename);
        database = await Zone.root.run(() async => SqliteDatabase(path: dbPath));
      } else {
        if (Platform.environment.containsKey('FLUTTER_TEST')) {
          throw StateError(
            'Use GpsQueueStore.forTesting() inside Flutter tests.',
          );
        }
        final supportDir = await getApplicationSupportDirectory();
        if (!supportDir.existsSync()) {
          await supportDir.create(recursive: true);
        }
        final dbPath = p.join(supportDir.path, _dbFilename);
        database = await Zone.root.run(() async => SqliteDatabase(path: dbPath));
      }

      await Zone.root.run(() async {
        await database.execute('''
          CREATE TABLE IF NOT EXISTS gps_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_scope TEXT NOT NULL,
            recorded_at_utc TEXT NOT NULL,
            latitude REAL NOT NULL,
            longitude REAL NOT NULL,
            accuracy_meters INTEGER,
            speed_kmh REAL,
            heading_deg INTEGER,
            battery_pct INTEGER,
            is_moving INTEGER NOT NULL DEFAULT 0,
            is_mocked INTEGER NOT NULL DEFAULT 0,
            is_charging INTEGER NOT NULL DEFAULT 0,
            is_offline_backfill INTEGER NOT NULL DEFAULT 0,
            activity_state TEXT NOT NULL DEFAULT 'IDLE',
            team_id INTEGER,
            work_clock_session_id INTEGER,
            entity_type TEXT,
            entity_id INTEGER,
            created_at_utc TEXT NOT NULL,
            UNIQUE(account_scope, recorded_at_utc)
          )
        ''');
        await database.execute('''
          CREATE INDEX IF NOT EXISTS idx_gps_queue_scope_recorded
          ON gps_queue (account_scope, recorded_at_utc ASC)
        ''');
      });

      _db = database;
      return database;
    } catch (e) {
      _initFuture = null;
      rethrow;
    }
  }

  /// Inserts or replaces a ping at 1-second UTC granularity within its
  /// `account_scope`, capping total queued rows at [maxQueueRows].
  Future<void> enqueue(GpsPingRecord ping) async {
    final db = await _ensureOpen();
    final row = ping.toRow();
    await Zone.root.run(() async {
      await db.execute(
        '''
        INSERT OR REPLACE INTO gps_queue (
          account_scope, recorded_at_utc, latitude, longitude,
          accuracy_meters, speed_kmh, heading_deg, battery_pct,
          is_moving, is_mocked, is_charging, is_offline_backfill,
          activity_state, team_id, work_clock_session_id,
          entity_type, entity_id, created_at_utc
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        [
          row['account_scope'],
          row['recorded_at_utc'],
          row['latitude'],
          row['longitude'],
          row['accuracy_meters'],
          row['speed_kmh'],
          row['heading_deg'],
          row['battery_pct'],
          row['is_moving'],
          row['is_mocked'],
          row['is_charging'],
          row['is_offline_backfill'],
          row['activity_state'],
          row['team_id'],
          row['work_clock_session_id'],
          row['entity_type'],
          row['entity_id'],
          row['created_at_utc'],
        ],
      );

      final countRow = await db.getOptional('SELECT COUNT(*) AS cnt FROM gps_queue');
      final total = (countRow?['cnt'] as num?)?.toInt() ?? 0;
      if (total > maxQueueRows) {
        final overflow = total - maxQueueRows;
        await db.execute(
          '''
          DELETE FROM gps_queue
          WHERE id IN (
            SELECT id FROM gps_queue
            ORDER BY recorded_at_utc ASC, id ASC
            LIMIT ?
          )
          ''',
          [overflow],
        );
      }
    });
  }

  /// Reads up to [limit] oldest queued pings for [accountScope].
  Future<List<GpsPingRecord>> peekBatch({
    required String accountScope,
    int limit = 250,
  }) async {
    final cleanScope = accountScope.trim();
    if (cleanScope.isEmpty || limit <= 0) return const <GpsPingRecord>[];
    final db = await _ensureOpen();
    final rows = await Zone.root.run(
      () => db.getAll(
        '''
        SELECT * FROM gps_queue
        WHERE account_scope = ?
        ORDER BY recorded_at_utc ASC, id ASC
        LIMIT ?
        ''',
        [cleanScope, limit.clamp(1, 250)],
      ),
    );
    return rows.map(GpsPingRecord.fromRow).toList(growable: false);
  }

  /// Deletes successfully uploaded queue rows by primary key.
  Future<void> deleteByIds(List<int> ids) async {
    if (ids.isEmpty) return;
    final db = await _ensureOpen();
    final placeholders = List<String>.filled(ids.length, '?').join(',');
    await Zone.root.run(
      () => db.execute(
        'DELETE FROM gps_queue WHERE id IN ($placeholders)',
        ids,
      ),
    );
  }

  /// Removes stale pings older than [maxAge] (29 days keeps a 1-day margin
  /// inside the backend's 30-day ingestion window).
  Future<int> pruneExpired({
    DateTime? nowUtc,
    Duration maxAge = const Duration(days: 29),
  }) async {
    final db = await _ensureOpen();
    final cutoff = (nowUtc ?? DateTime.now().toUtc()).toUtc().subtract(maxAge);
    final cutoffIso = GpsPingRecord.truncateToSecondUtc(cutoff).toIso8601String();
    return Zone.root.run(() async {
      final beforeRow = await db.getOptional(
        'SELECT COUNT(*) AS cnt FROM gps_queue WHERE recorded_at_utc < ?',
        [cutoffIso],
      );
      final toDelete = (beforeRow?['cnt'] as num?)?.toInt() ?? 0;
      if (toDelete > 0) {
        await db.execute(
          'DELETE FROM gps_queue WHERE recorded_at_utc < ?',
          [cutoffIso],
        );
      }
      return toDelete;
    });
  }

  /// Returns the number of queued pings, optionally filtered by [accountScope].
  Future<int> countPending({String? accountScope}) async {
    final db = await _ensureOpen();
    final cleanScope = accountScope?.trim() ?? '';
    final row = await Zone.root.run(
      () => cleanScope.isEmpty
          ? db.getOptional('SELECT COUNT(*) AS cnt FROM gps_queue')
          : db.getOptional(
              'SELECT COUNT(*) AS cnt FROM gps_queue WHERE account_scope = ?',
              [cleanScope],
            ),
    );
    return (row?['cnt'] as num?)?.toInt() ?? 0;
  }

  /// Deletes all queued pings for [accountScope].
  Future<void> clearScope(String accountScope) async {
    final cleanScope = accountScope.trim();
    if (cleanScope.isEmpty) return;
    final db = await _ensureOpen();
    await Zone.root.run(
      () => db.execute(
        'DELETE FROM gps_queue WHERE account_scope = ?',
        [cleanScope],
      ),
    );
  }

  /// Deletes every row in `gps_queue`.
  Future<void> clearAll() async {
    final db = await _ensureOpen();
    await Zone.root.run(() => db.execute('DELETE FROM gps_queue'));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final db = _db;
    _db = null;
    _initFuture = null;
    if (db != null) {
      try {
        await Zone.root.run(() => db.close());
      } catch (_) {}
    }
    if (_tempDir != null && _tempDir.existsSync()) {
      try {
        _tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}
