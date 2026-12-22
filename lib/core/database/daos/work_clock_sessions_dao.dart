// Gene - Dec, 13, 2026: DAO for v15 work_clock_sessions with CAST(id) joins and single-running-session guard.
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../app_database.dart';
import '../models/work_clock_session.dart';
import '../sql_values.dart';

class WorkClockSessionsDao {
  final AppDatabase _db;

  WorkClockSessionsDao(this._db);

  static const String table = 'work_clock_sessions';
  static const Uuid _uuid = Uuid();

  static const String _selectWithJoins = 'SELECT '
      'w.id, w.server_id, w.entity_type, w.entity_id, w.user_id, w.status, '
      'w.started_at_utc, w.stopped_at_utc, w.duration_seconds, '
      'w.start_notes, w.stop_notes, w.pause_reason, w.source, '
      'w.created_at_utc, w.modified_at_utc, '
      'u.full_name AS user_full_name, '
      'u.username AS user_username, '
      'u.email AS user_email, '
      'COALESCE('
      "  NULLIF(TRIM(jo.ticket_number), ''), "
      "  CASE WHEN so.id IS NOT NULL THEN 'SO-' || printf('%04d', CAST(so.id AS INTEGER)) END, "
      "  CASE WHEN w.entity_type = 'SERVICE_ORDER' "
      "       THEN 'SO-' || printf('%04d', CAST(w.entity_id AS INTEGER)) "
      "       ELSE 'JO-' || w.entity_id END"
      ') AS order_reference, '
      "COALESCE(jo.customer_name, so.full_name, '') AS customer_name "
      'FROM work_clock_sessions w '
      'LEFT JOIN users u ON CAST(w.user_id AS TEXT) = u.id '
      "LEFT JOIN job_orders jo ON UPPER(w.entity_type) = 'JOB_ORDER' "
      '  AND CAST(w.entity_id AS TEXT) = jo.id '
      "LEFT JOIN service_orders so ON UPPER(w.entity_type) = 'SERVICE_ORDER' "
      '  AND CAST(w.entity_id AS TEXT) = so.id ';

  static List<WorkClockSession> _map(Iterable<Map<String, Object?>> rows) =>
      [for (final r in rows) WorkClockSession.fromRow(r)];

  Stream<List<WorkClockSession>> watchAllSessions() => _db
      .watch(
        '$_selectWithJoins '
        'ORDER BY w.started_at_utc DESC, w.modified_at_utc DESC',
      )
      .map(_map);

  Future<List<WorkClockSession>> getAllSessions() async => _map(
        await _db.getAll(
          '$_selectWithJoins '
          'ORDER BY w.started_at_utc DESC, w.modified_at_utc DESC',
        ),
      );

  Stream<List<WorkClockSession>> watchOrderSessions({
    required String entityType,
    required int entityId,
  }) {
    final normalizedType = WorkClockEntityType.normalize(entityType);
    return _db
        .watch(
          '$_selectWithJoins '
          'WHERE UPPER(w.entity_type) = UPPER(?) '
          'AND w.entity_id = CAST(? AS INTEGER) '
          'ORDER BY w.started_at_utc DESC, w.modified_at_utc DESC',
          parameters: [normalizedType, entityId],
        )
        .map(_map);
  }

  Future<List<WorkClockSession>> getOrderSessions({
    required String entityType,
    required int entityId,
  }) async {
    final normalizedType = WorkClockEntityType.normalize(entityType);
    final rows = await _db.getAll(
      '$_selectWithJoins '
      'WHERE UPPER(w.entity_type) = UPPER(?) '
      'AND w.entity_id = CAST(? AS INTEGER) '
      'ORDER BY w.started_at_utc DESC, w.modified_at_utc DESC',
      [normalizedType, entityId],
    );
    return _map(rows);
  }

  Stream<List<WorkClockSession>> watchMyActiveSessions(int userId) => _db
      .watch(
        '$_selectWithJoins '
        "WHERE w.user_id = CAST(? AS INTEGER) AND UPPER(w.status) = 'RUNNING' "
        'ORDER BY w.started_at_utc DESC',
        parameters: [userId],
      )
      .map(_map);

  Stream<List<WorkClockSession>> watchMyHistorySessions(
    int userId, {
    String? entityType,
    bool includeCancelled = true,
  }) {
    final whereParts = <String>['w.user_id = CAST(? AS INTEGER)'];
    final params = <Object?>[userId];
    if (entityType != null && entityType.trim().isNotEmpty) {
      whereParts.add('UPPER(w.entity_type) = UPPER(?)');
      params.add(WorkClockEntityType.normalize(entityType));
    }
    if (!includeCancelled) {
      whereParts.add("UPPER(w.status) != 'CANCELLED'");
    }
    return _db
        .watch(
          '$_selectWithJoins '
          'WHERE ${whereParts.join(' AND ')} '
          'ORDER BY w.started_at_utc DESC, w.modified_at_utc DESC',
          parameters: params,
        )
        .map(_map);
  }

  Future<WorkClockSession?> getSessionByUid(String sessionUid) async {
    final row = await _db.getOptional(
      '$_selectWithJoins WHERE w.id = ? LIMIT 1',
      [sessionUid.trim()],
    );
    return row == null ? null : WorkClockSession.fromRow(row);
  }

  Future<WorkClockSession?> getActiveSessionForUserOrder({
    required String entityType,
    required int entityId,
    required int userId,
  }) async {
    final normalizedType = WorkClockEntityType.normalize(entityType);
    final row = await _db.getOptional(
      '$_selectWithJoins '
      'WHERE UPPER(w.entity_type) = UPPER(?) '
      'AND w.entity_id = CAST(? AS INTEGER) '
      'AND w.user_id = CAST(? AS INTEGER) '
      "AND UPPER(w.status) = 'RUNNING' "
      'ORDER BY w.started_at_utc DESC LIMIT 1',
      [normalizedType, entityId, userId],
    );
    return row == null ? null : WorkClockSession.fromRow(row);
  }

  /// Inserts a new `RUNNING` clock row in UTC after verifying no active session
  /// already exists for `(entityType, entityId, userId)`.
  Future<WorkClockSession> startSession({
    required String entityType,
    required int entityId,
    required int userId,
    String? startNotes,
    DateTime? startedAtUtc,
    String? sessionUid,
  }) async {
    if (entityId <= 0) {
      throw ArgumentError.value(entityId, 'entityId', 'Must be positive');
    }
    final normalizedType = WorkClockEntityType.normalize(entityType);
    final startedUtc = (startedAtUtc ?? DateTime.now().toUtc()).toUtc();
    final nowIso = startedUtc.toIso8601String();
    final cleanNotes = clipWorkClockText(startNotes, 500);
    final uid = (sessionUid != null && sessionUid.trim().isNotEmpty)
        ? sessionUid.trim()
        : _uuid.v4();

    await _db.writeTransaction((tx) async {
      final existing = await tx.getOptional(
        'SELECT id FROM $table '
        'WHERE UPPER(entity_type) = UPPER(?) '
        'AND entity_id = CAST(? AS INTEGER) '
        'AND user_id = CAST(? AS INTEGER) '
        "AND UPPER(status) = 'RUNNING' "
        'LIMIT 1',
        [normalizedType, entityId, userId],
      );
      if (existing != null) {
        final existingId = existing['id']?.toString() ?? '';
        throw WorkClockAlreadyRunningException(existingId);
      }

      await tx.execute(
        'INSERT INTO $table ('
        'id, server_id, entity_type, entity_id, user_id, status, '
        'started_at_utc, stopped_at_utc, duration_seconds, '
        'start_notes, stop_notes, pause_reason, source, '
        'created_at_utc, modified_at_utc'
        ') VALUES (?, NULL, ?, ?, ?, ?, ?, NULL, NULL, ?, NULL, NULL, ?, ?, ?)',
        [
          uid,
          normalizedType,
          entityId,
          userId,
          WorkClockStatus.running,
          nowIso,
          cleanNotes,
          workClockSourceMobile,
          nowIso,
          nowIso,
        ],
      );
    });

    return (await getSessionByUid(uid)) ??
        WorkClockSession(
          id: uid,
          entityType: normalizedType,
          entityId: entityId,
          userId: userId,
          status: WorkClockStatus.running,
          startedAtUtc: startedUtc,
          startNotes: cleanNotes,
          source: workClockSourceMobile,
          createdAtUtc: startedUtc,
          modifiedAtUtc: startedUtc,
        );
  }

  /// Marks an existing session `COMPLETED` with computed UTC duration seconds.
  Future<WorkClockSession> stopSession({
    required String sessionUid,
    String? stopNotes,
    String? pauseReason,
    DateTime? stoppedAtUtc,
  }) async {
    final cleanUid = sessionUid.trim();
    final cleanStopNotes = clipWorkClockText(stopNotes, 500);
    final cleanPauseReason = clipWorkClockText(pauseReason, 100);
    final requestedEnd = (stoppedAtUtc ?? DateTime.now().toUtc()).toUtc();

    await _db.writeTransaction((tx) async {
      final row = await tx.getOptional(
        'SELECT * FROM $table WHERE id = ? LIMIT 1',
        [cleanUid],
      );
      if (row == null) {
        throw StateError('Clock session $cleanUid not found.');
      }
      final currentStatus = WorkClockStatus.normalize(rowText(row['status']));
      if (currentStatus == WorkClockStatus.cancelled) {
        throw StateError('Cancelled clock session cannot be stopped.');
      }

      final startedUtc = parseUtcTimestamp(row['started_at_utc']) ?? requestedEnd;
      var effectiveEnd = requestedEnd;
      if (effectiveEnd.isBefore(startedUtc)) {
        effectiveEnd = startedUtc;
      }
      final durationSeconds =
          max(0, effectiveEnd.difference(startedUtc).inSeconds);
      final endIso = effectiveEnd.toIso8601String();
      final modIso = DateTime.now().toUtc().toIso8601String();

      await tx.execute(
        'UPDATE $table SET '
        'status = ?, '
        'stopped_at_utc = ?, '
        'duration_seconds = ?, '
        'stop_notes = COALESCE(?, stop_notes), '
        'pause_reason = COALESCE(?, pause_reason), '
        'modified_at_utc = ? '
        'WHERE id = ?',
        [
          WorkClockStatus.completed,
          endIso,
          durationSeconds,
          cleanStopNotes,
          cleanPauseReason,
          modIso,
          cleanUid,
        ],
      );
    });

    final updated = await getSessionByUid(cleanUid);
    if (updated == null) {
      throw StateError('Clock session $cleanUid vanished after stop.');
    }
    return updated;
  }

  /// Voids a clock session as `CANCELLED` (zero duration; row is never deleted).
  Future<WorkClockSession> cancelSession({
    required String sessionUid,
    String? stopNotes,
    String? pauseReason,
    DateTime? cancelledAtUtc,
  }) async {
    final cleanUid = sessionUid.trim();
    final cleanStopNotes = clipWorkClockText(stopNotes, 500);
    final cleanPauseReason = clipWorkClockText(pauseReason, 100);
    final endUtc = (cancelledAtUtc ?? DateTime.now().toUtc()).toUtc();
    final endIso = endUtc.toIso8601String();

    await _db.writeTransaction((tx) async {
      final row = await tx.getOptional(
        'SELECT id FROM $table WHERE id = ? LIMIT 1',
        [cleanUid],
      );
      if (row == null) {
        throw StateError('Clock session $cleanUid not found.');
      }
      await tx.execute(
        'UPDATE $table SET '
        'status = ?, '
        'stopped_at_utc = ?, '
        'duration_seconds = 0, '
        'stop_notes = COALESCE(?, stop_notes), '
        'pause_reason = COALESCE(?, pause_reason), '
        'modified_at_utc = ? '
        'WHERE id = ?',
        [
          WorkClockStatus.cancelled,
          endIso,
          cleanStopNotes,
          cleanPauseReason,
          endIso,
          cleanUid,
        ],
      );
    });

    final updated = await getSessionByUid(cleanUid);
    if (updated == null) {
      throw StateError('Clock session $cleanUid vanished after cancel.');
    }
    return updated;
  }

  Future<WorkClockSession?> updateSessionNotes({
    required String sessionUid,
    String? startNotes,
    String? stopNotes,
    String? pauseReason,
  }) async {
    final cleanUid = sessionUid.trim();
    final modIso = DateTime.now().toUtc().toIso8601String();
    await _db.execute(
      'UPDATE $table SET '
      'start_notes = COALESCE(?, start_notes), '
      'stop_notes = COALESCE(?, stop_notes), '
      'pause_reason = COALESCE(?, pause_reason), '
      'modified_at_utc = ? '
      'WHERE id = ?',
      [
        clipWorkClockText(startNotes, 500),
        clipWorkClockText(stopNotes, 500),
        clipWorkClockText(pauseReason, 100),
        modIso,
        cleanUid,
      ],
    );
    return getSessionByUid(cleanUid);
  }

  /// Reconciles local row with a server REST response (non-replicated fallback).
  Future<void> upsertLocalSession(WorkClockSession session) async {
    final map = session.toSqlRow();
    final cols = map.keys.toList();
    await _db.execute(
      insertOrReplaceSql(table, cols),
      [for (final c in cols) map[c]],
    );
  }

  /// Removes an unaccepted offline-only row after a server 409/403 rejection.
  Future<void> deleteRejectedLocalSession(String sessionUid) async {
    await _db.execute('DELETE FROM $table WHERE id = ?', [sessionUid.trim()]);
  }
}
