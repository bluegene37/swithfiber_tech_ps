// Gene - Dec, 13, 2026: Reactive Signals state layer for Work Clocks v2 supporting SQLite and in-memory test mode.
import 'dart:async';
import 'dart:math';

import 'package:signals_flutter/signals_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/database/models/work_clock_session.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/sync/powersync_gateway_client.dart';
import '../../../core/widgets/work_timing_bar.dart';
import '../../auth/signals/auth_signals.dart';
import '../repositories/work_clock_repository.dart';

typedef OrderClockOverlay = ({
  WorkTimingStatus? statusOverride,
  DateTime? startedAt,
  DateTime? stoppedAt,
  int? sessionCount,
});

class WorkClockSignals {
  final WorkClockRepository? repository;
  final AuthSignals? authSignals;
  final SecureStorageService _storage;
  final void Function({
    required bool started,
    required String entityType,
    required int entityId,
    int? serverId,
  })? onClockEvent;

  final allSessions = signal<List<WorkClockSession>>([]);
  final busyKeys = signal<Set<String>>({});
  final lastError = signal<String?>(null);
  final _storedNumericUserId = signal<int>(0);
  int? _lastExplicitUserId;

  StreamSubscription<List<WorkClockSession>>? _sub;
  bool _disposed = false;
  static const Uuid _uuid = Uuid();

  WorkClockSignals(
    this.repository, {
    this.authSignals,
    SecureStorageService? storage,
    this.onClockEvent,
  }) : _storage = storage ?? SecureStorageService.instance {
    _sub = repository?.watchAllSessions().listen(
      (rows) {
        if (!_disposed) {
          allSessions.value = rows;
        }
      },
      onError: (_) {},
    );
    unawaited(_restoreStoredNumericUserId());
  }

  /// Creates an in-memory instance for tests constructed without a database.
  WorkClockSignals.inMemory({
    this.authSignals,
    SecureStorageService? storage,
    this.onClockEvent,
  })  : repository = null,
        _storage = storage ?? SecureStorageService.instance {
    unawaited(_restoreStoredNumericUserId());
  }

  Future<void> _restoreStoredNumericUserId() async {
    try {
      final raw =
          (await _storage.read(AppConstants.keyPowerSyncNumericUserId))?.trim();
      final parsed = raw == null ? null : int.tryParse(raw);
      if (!_disposed && parsed != null && parsed > 0) {
        _storedNumericUserId.value = parsed;
      }
    } catch (_) {}
  }

  int get currentUserId {
    final user =
        authSignals?.currentUser.value ?? AuthSignals.instance.currentUser.value;
    if (user != null && user.effectiveNumericUserId > 0) {
      return user.effectiveNumericUserId;
    }
    if (_storedNumericUserId.value > 0) {
      return _storedNumericUserId.value;
    }
    return _lastExplicitUserId ?? 0;
  }

  String _busyKey(String entityType, int entityId) =>
      '${WorkClockEntityType.normalize(entityType)}::$entityId';

  bool isBusy(String entityType, int entityId) =>
      busyKeys.value.contains(_busyKey(entityType, entityId));

  void _setBusy(String key, bool busy) {
    final next = {...busyKeys.value};
    if (busy) {
      next.add(key);
    } else {
      next.remove(key);
    }
    busyKeys.value = next;
  }

  late final ReadonlySignal<List<WorkClockSession>> myActiveSessions =
      computed(() {
    final uid = currentUserId;
    return [
      for (final s in allSessions.value)
        if (s.isRunning &&
            (uid <= 0 ? s.userId == 0 : (s.userId == uid || s.userId == 0)))
          s,
    ];
  });

  OrderClockSummary orderSummaryFor(String entityType, int entityId) {
    final normalizedType = WorkClockEntityType.normalize(entityType);
    final rows = [
      for (final s in allSessions.value)
        if (WorkClockEntityType.normalize(s.entityType) == normalizedType &&
            s.entityId == entityId)
          s,
    ];
    return OrderClockSummary.fromSessions(
      entityType: normalizedType,
      entityId: entityId,
      sessions: rows,
      currentUserId: currentUserId,
    );
  }

  WorkClockSession? myActiveSessionFor(String entityType, int entityId) =>
      orderSummaryFor(entityType, entityId).myActiveSession;

  /// Resolves the UI timing state override from synced/local `work_clock_sessions`.
  ///
  /// Returns `null` when zero `work_clock_sessions` exist for `(entityType, entityId)`,
  /// allowing existing orders without v2 rows to fall back to synced timestamps.
  /// When any v2 row exists, evaluates strictly the signed-in technician's own rows
  /// so a teammate's clock never unlocks or locks another technician's screen.
  OrderClockOverlay overlayForOrder(String entityType, int entityId) {
    final normalizedType = WorkClockEntityType.normalize(entityType);
    final orderRows = [
      for (final s in allSessions.value)
        if (WorkClockEntityType.normalize(s.entityType) == normalizedType &&
            s.entityId == entityId)
          s,
    ];
    if (orderRows.isEmpty) {
      return (
        statusOverride: null,
        startedAt: null,
        stoppedAt: null,
        sessionCount: null,
      );
    }

    final uid = currentUserId;
    final myRows = [
      for (final s in orderRows)
        if (!s.isCancelled &&
            (uid <= 0 ? s.userId == 0 : (s.userId == uid || s.userId == 0)))
          s,
    ];
    if (myRows.isEmpty) {
      return (
        statusOverride: WorkTimingStatus.notStarted,
        startedAt: null,
        stoppedAt: null,
        sessionCount: 0,
      );
    }

    final running = myRows.where((s) => s.isRunning).firstOrNull;
    if (running != null) {
      return (
        statusOverride: WorkTimingStatus.inProgress,
        startedAt: running.startedAtUtc,
        stoppedAt: null,
        sessionCount: myRows.length,
      );
    }

    final latestCompleted = myRows.where((s) => s.isCompleted).firstOrNull;
    if (latestCompleted != null) {
      return (
        statusOverride: WorkTimingStatus.finished,
        startedAt: latestCompleted.startedAtUtc,
        stoppedAt: latestCompleted.stoppedAtUtc,
        sessionCount: myRows.length,
      );
    }

    return (
      statusOverride: WorkTimingStatus.notStarted,
      startedAt: null,
      stoppedAt: null,
      sessionCount: 0,
    );
  }

  void _upsertInMemory(WorkClockSession session) {
    final list = List<WorkClockSession>.from(allSessions.value);
    final idx = list.indexWhere((s) => s.id == session.id);
    if (idx >= 0) {
      list[idx] = session;
    } else {
      list.insert(0, session);
    }
    list.sort((a, b) => b.startedAtUtc.compareTo(a.startedAtUtc));
    allSessions.value = list;
  }

  Future<void> reloadFromLocal() async {
    if (repository == null || _disposed) return;
    final rows = await repository!.getAllSessions();
    if (!_disposed) {
      allSessions.value = rows;
    }
  }

  Future<({WorkClockSession? session, String? error, bool isNotAssigned})>
      startClock({
    required String entityType,
    required int entityId,
    String? startNotes,
    DateTime? startedAtUtc,
    int? userId,
    String? orderReference,
    String? customerName,
  }) async {
    final key = _busyKey(entityType, entityId);
    if (busyKeys.value.contains(key)) {
      return (session: null, error: null, isNotAssigned: false);
    }
    _setBusy(key, true);
    lastError.value = null;
    try {
      if (currentUserId == 0 && userId != null && userId > 0) {
        _lastExplicitUserId = userId;
      }
      final normalizedType = WorkClockEntityType.normalize(entityType);
      if (repository == null) {
        final effectiveUid =
            (userId != null && userId > 0) ? userId : currentUserId;
        final existing = allSessions.value
            .where(
              (s) =>
                  WorkClockEntityType.normalize(s.entityType) ==
                      normalizedType &&
                  s.entityId == entityId &&
                  s.userId == effectiveUid &&
                  s.isRunning,
            )
            .firstOrNull;
        if (existing != null) {
          throw WorkClockAlreadyRunningException(existing.id);
        }
        final now = (startedAtUtc ?? DateTime.now().toUtc()).toUtc();
        final user = authSignals?.currentUser.value ??
            AuthSignals.instance.currentUser.value;
        final session = WorkClockSession(
          id: _uuid.v4(),
          entityType: normalizedType,
          entityId: entityId,
          userId: effectiveUid,
          status: WorkClockStatus.running,
          startedAtUtc: now,
          startNotes: clipWorkClockText(startNotes, 500),
          source: workClockSourceMobile,
          createdAtUtc: now,
          modifiedAtUtc: now,
          userFullName: user?.fullName,
          userUsername: user?.username,
          userEmail: user?.email,
          orderReference: orderReference,
          customerName: customerName,
        );
        _upsertInMemory(session);
        onClockEvent?.call(
          started: true,
          entityType: session.entityType,
          entityId: session.entityId,
          serverId: session.serverId,
        );
        return (session: session, error: null, isNotAssigned: false);
      }

      final created = await repository!.startClock(
        entityType: normalizedType,
        entityId: entityId,
        startNotes: startNotes,
        startedAtUtc: startedAtUtc,
        userId: userId,
      );
      _upsertInMemory(created);
      onClockEvent?.call(
        started: true,
        entityType: created.entityType,
        entityId: created.entityId,
        serverId: created.serverId,
      );
      return (session: created, error: null, isNotAssigned: false);
    } on WorkClockAlreadyRunningException catch (e) {
      await reloadFromLocal();
      lastError.value = e.message;
      return (session: null, error: e.message, isNotAssigned: false);
    } on PowerSyncUploadException catch (e) {
      await reloadFromLocal();
      final msg = e.isNotAssigned
          ? 'This order is no longer assigned to you or your team.'
          : e.isUserMismatch
              ? 'Clock session user does not match your signed-in account.'
              : e.message;
      lastError.value = msg;
      return (session: null, error: msg, isNotAssigned: e.isNotAssigned);
    } catch (e) {
      lastError.value = e.toString();
      return (
        session: null,
        error: 'Could not start clock: $e',
        isNotAssigned: false,
      );
    } finally {
      _setBusy(key, false);
    }
  }

  Future<({WorkClockSession? session, String? error})> stopClock({
    required String sessionUid,
    String? entityType,
    int? entityId,
    String? stopNotes,
    String? pauseReason,
    DateTime? stoppedAtUtc,
  }) async {
    final existing =
        allSessions.value.where((s) => s.id == sessionUid).firstOrNull;
    final key = _busyKey(
      entityType ?? existing?.entityType ?? WorkClockEntityType.jobOrder,
      entityId ?? existing?.entityId ?? 0,
    );
    if (busyKeys.value.contains(key)) {
      return (session: null, error: null);
    }
    _setBusy(key, true);
    lastError.value = null;
    try {
      if (repository == null) {
        if (existing == null) {
          return (session: null, error: 'Active clock session not found.');
        }
        final endUtc = (stoppedAtUtc ?? DateTime.now().toUtc()).toUtc();
        final safeEnd =
            endUtc.isBefore(existing.startedAtUtc) ? existing.startedAtUtc : endUtc;
        final secs = max(0, safeEnd.difference(existing.startedAtUtc).inSeconds);
        final updated = existing.copyWith(
          status: WorkClockStatus.completed,
          stoppedAtUtc: safeEnd,
          durationSeconds: secs,
          stopNotes: clipWorkClockText(stopNotes, 500) ?? existing.stopNotes,
          pauseReason:
              clipWorkClockText(pauseReason, 100) ?? existing.pauseReason,
          modifiedAtUtc: DateTime.now().toUtc(),
        );
        _upsertInMemory(updated);
        onClockEvent?.call(
          started: false,
          entityType: updated.entityType,
          entityId: updated.entityId,
          serverId: updated.serverId,
        );
        return (session: updated, error: null);
      }

      final updated = await repository!.stopClock(
        sessionUid: sessionUid,
        stopNotes: stopNotes,
        pauseReason: pauseReason,
        stoppedAtUtc: stoppedAtUtc,
      );
      _upsertInMemory(updated);
      onClockEvent?.call(
        started: false,
        entityType: updated.entityType,
        entityId: updated.entityId,
        serverId: updated.serverId,
      );
      return (session: updated, error: null);
    } on PowerSyncUploadException catch (e) {
      lastError.value = e.message;
      return (session: null, error: e.message);
    } catch (e) {
      lastError.value = e.toString();
      return (session: null, error: 'Could not stop clock: $e');
    } finally {
      _setBusy(key, false);
    }
  }

  Future<({WorkClockSession? session, String? error, bool isNotAssigned})>
      stopActiveClockForOrder({
    required String entityType,
    required int entityId,
    String? stopNotes,
    String? pauseReason,
    DateTime? stoppedAtUtc,
    int? userId,
  }) async {
    final normalizedType = WorkClockEntityType.normalize(entityType);
    if (repository == null) {
      final uid = (userId != null && userId > 0) ? userId : currentUserId;
      final active = allSessions.value
          .where(
            (s) =>
                WorkClockEntityType.normalize(s.entityType) == normalizedType &&
                s.entityId == entityId &&
                s.isRunning &&
                (uid <= 0 || s.userId == uid || s.userId == 0),
          )
          .firstOrNull;
      if (active == null) {
        return (session: null, error: null, isNotAssigned: false);
      }
      final stopped = await stopClock(
        sessionUid: active.id,
        entityType: normalizedType,
        entityId: entityId,
        stopNotes: stopNotes,
        pauseReason: pauseReason,
        stoppedAtUtc: stoppedAtUtc,
      );
      return (
        session: stopped.session,
        error: stopped.error,
        isNotAssigned: false,
      );
    }

    final key = _busyKey(normalizedType, entityId);
    if (busyKeys.value.contains(key)) {
      return (session: null, error: null, isNotAssigned: false);
    }
    _setBusy(key, true);
    lastError.value = null;
    try {
      final stopped = await repository!.stopActiveClockForOrder(
        entityType: normalizedType,
        entityId: entityId,
        stopNotes: stopNotes,
        pauseReason: pauseReason,
        stoppedAtUtc: stoppedAtUtc,
        userId: userId,
      );
      if (stopped != null) {
        _upsertInMemory(stopped);
        onClockEvent?.call(
          started: false,
          entityType: stopped.entityType,
          entityId: stopped.entityId,
          serverId: stopped.serverId,
        );
      }
      return (session: stopped, error: null, isNotAssigned: false);
    } on PowerSyncUploadException catch (e) {
      lastError.value = e.message;
      return (session: null, error: e.message, isNotAssigned: e.isNotAssigned);
    } catch (e) {
      lastError.value = e.toString();
      return (
        session: null,
        error: 'Could not stop clock: $e',
        isNotAssigned: false,
      );
    } finally {
      _setBusy(key, false);
    }
  }

  Future<({WorkClockSession? session, String? error})> cancelClock({
    required String sessionUid,
    String? entityType,
    int? entityId,
    String? stopNotes,
    String? pauseReason,
  }) async {
    final existing =
        allSessions.value.where((s) => s.id == sessionUid).firstOrNull;
    final key = _busyKey(
      entityType ?? existing?.entityType ?? WorkClockEntityType.jobOrder,
      entityId ?? existing?.entityId ?? 0,
    );
    if (busyKeys.value.contains(key)) {
      return (session: null, error: null);
    }
    _setBusy(key, true);
    lastError.value = null;
    try {
      if (repository == null) {
        if (existing == null) {
          return (session: null, error: 'Clock session not found.');
        }
        final now = DateTime.now().toUtc();
        final cancelled = existing.copyWith(
          status: WorkClockStatus.cancelled,
          stoppedAtUtc: now,
          durationSeconds: 0,
          stopNotes: clipWorkClockText(stopNotes, 500) ?? existing.stopNotes,
          pauseReason:
              clipWorkClockText(pauseReason, 100) ?? existing.pauseReason,
          modifiedAtUtc: now,
        );
        _upsertInMemory(cancelled);
        return (session: cancelled, error: null);
      }

      final cancelled = await repository!.cancelClock(
        sessionUid: sessionUid,
        stopNotes: stopNotes,
        pauseReason: pauseReason,
      );
      _upsertInMemory(cancelled);
      return (session: cancelled, error: null);
    } on PowerSyncUploadException catch (e) {
      lastError.value = e.message;
      return (session: null, error: e.message);
    } catch (e) {
      lastError.value = e.toString();
      return (session: null, error: 'Could not cancel clock: $e');
    } finally {
      _setBusy(key, false);
    }
  }

  Future<OrderClockSummary?> fetchOnlineOrderClocks({
    required String entityType,
    required int entityId,
  }) async {
    if (repository == null) return null;
    return repository!.fetchOnlineOrderClocks(
      entityType: entityType,
      entityId: entityId,
      currentUserId: currentUserId,
    );
  }

  Future<WorkClockHistoryPage?> fetchOnlineHistory({
    String? entityType,
    int? entityId,
    String? status,
    DateTime? fromUtc,
    DateTime? toUtc,
    String? search,
    int pageNumber = 1,
    int pageSize = 50,
  }) async {
    if (repository == null) return null;
    return repository!.fetchOnlineHistory(
      entityType: entityType,
      entityId: entityId,
      status: status,
      fromUtc: fromUtc,
      toUtc: toUtc,
      search: search,
      pageNumber: pageNumber,
      pageSize: pageSize,
    );
  }

  Future<void> dispose() async {
    _disposed = true;
    await _sub?.cancel();
    _sub = null;
  }
}
