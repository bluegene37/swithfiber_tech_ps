// Gene - Dec, 13, 2026: Offline-first repository for PowerSync v15 work_clock_sessions and Work Clocks v2 REST endpoints.
import '../../../core/constants/app_constants.dart';
import '../../../core/database/daos/work_clock_sessions_dao.dart';
import '../../../core/database/models/work_clock_session.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/sync/powersync_gateway_client.dart';
import '../../../core/sync/powersync_service.dart';
import '../../auth/services/auth_service.dart';
import '../../auth/signals/auth_signals.dart';

bool _defaultReplicatedCheck() =>
    PowerSyncService.instance.isInitialized &&
    PowerSyncService.instance.isReplicatedMode;

class WorkClockRepository {
  final WorkClockSessionsDao dao;
  final PowerSyncGatewayClient _gateway;
  final SecureStorageService _storage;
  final AuthService? _authService;
  final bool Function() _isReplicatedMode;

  WorkClockRepository(
    this.dao, {
    PowerSyncGatewayClient? gatewayClient,
    SecureStorageService? storage,
    AuthService? authService,
    bool Function()? isReplicatedMode,
  })  : _gateway = gatewayClient ?? PowerSyncGatewayClient(),
        _storage = storage ?? SecureStorageService.instance,
        _authService = authService,
        _isReplicatedMode = isReplicatedMode ?? _defaultReplicatedCheck;

  Future<int> resolveCurrentUserId({int? override}) async {
    if (override != null && override > 0) return override;
    final authUser = AuthSignals.instance.currentUser.value;
    if (authUser != null && authUser.effectiveNumericUserId > 0) {
      return authUser.effectiveNumericUserId;
    }
    try {
      final stored =
          (await _storage.read(AppConstants.keyPowerSyncNumericUserId))?.trim();
      final parsed = stored == null ? null : int.tryParse(stored);
      if (parsed != null && parsed > 0) return parsed;
    } catch (_) {}
    return 0;
  }

  Future<String?> _readBearerToken() async {
    try {
      final gw =
          (await _storage.read(AppConstants.keyPowerSyncGatewayToken))?.trim() ??
              '';
      if (gw.isNotEmpty) return gw;
      final jwt = (await _storage.getToken())?.trim() ?? '';
      return jwt.isNotEmpty ? jwt : null;
    } catch (_) {
      return null;
    }
  }

  Future<T> _runWithTokenRetry<T>(
    Future<T> Function(String token) call,
  ) async {
    final token = await _readBearerToken();
    if (token == null || token.isEmpty) {
      throw const PowerSyncUploadException(
        statusCode: 401,
        message: 'No authentication token available for work clocks.',
      );
    }
    try {
      return await call(token);
    } on PowerSyncUploadException catch (e) {
      final authService = _authService;
      if (!e.isUnauthorized || authService == null) rethrow;
      final refreshed =
          await authService.refreshSessionIfExpiringSoon(force: true);
      final nextToken = refreshed?.sessionToken.trim() ?? '';
      if (nextToken.isEmpty) rethrow;
      return call(nextToken);
    }
  }

  Stream<List<WorkClockSession>> watchAllSessions() => dao.watchAllSessions();

  Future<List<WorkClockSession>> getAllSessions() => dao.getAllSessions();

  Stream<OrderClockSummary> watchOrderClocks({
    required String entityType,
    required int entityId,
    required int currentUserId,
  }) {
    final normalizedType = WorkClockEntityType.normalize(entityType);
    return dao
        .watchOrderSessions(entityType: normalizedType, entityId: entityId)
        .map(
          (rows) => OrderClockSummary.fromSessions(
            entityType: normalizedType,
            entityId: entityId,
            sessions: rows,
            currentUserId: currentUserId,
          ),
        );
  }

  Stream<List<WorkClockSession>> watchMyActiveClocks(int userId) =>
      dao.watchMyActiveSessions(userId);

  Stream<List<WorkClockSession>> watchMyHistory(
    int userId, {
    String? entityType,
    bool includeCancelled = true,
  }) =>
      dao.watchMyHistorySessions(
        userId,
        entityType: entityType,
        includeCancelled: includeCancelled,
      );

  /// Starts a work clock locally in UTC and syncs via PowerSync or Gateway v2.
  Future<WorkClockSession> startClock({
    required String entityType,
    required int entityId,
    String? startNotes,
    DateTime? startedAtUtc,
    String? sessionUid,
    int? userId,
  }) async {
    final effectiveUserId = await resolveCurrentUserId(override: userId);
    final created = await dao.startSession(
      entityType: entityType,
      entityId: entityId,
      userId: effectiveUserId,
      startNotes: startNotes,
      startedAtUtc: startedAtUtc,
      sessionUid: sessionUid,
    );

    if (_isReplicatedMode() || !_gateway.hasBaseUrl) {
      return created;
    }

    final token = await _readBearerToken();
    if (token == null || token.isEmpty) {
      return created;
    }

    try {
      final synced = await _runWithTokenRetry(
        (t) => _gateway.syncWorkClock(
          session: created,
          bearerToken: t,
          idempotencyKey: 'wcs-start-${created.id}',
        ),
      );
      if (synced != null) {
        final merged = synced.copyWith(
          userFullName: created.userFullName,
          userUsername: created.userUsername,
          userEmail: created.userEmail,
          orderReference: created.orderReference,
          customerName: created.customerName,
        );
        await dao.upsertLocalSession(merged);
        return merged;
      }
      return created;
    } on PowerSyncUploadException catch (e) {
      if (e.isConflict) {
        await dao.deleteRejectedLocalSession(created.id);
        final activeMap = e.activeSession;
        if (activeMap != null) {
          final serverActive = WorkClockSession.fromApiJson(activeMap);
          await dao.upsertLocalSession(serverActive);
          throw WorkClockAlreadyRunningException(
            serverActive.id,
            message: e.message,
          );
        }
        rethrow;
      }
      if (e.isForbidden || e.isPermanent) {
        await dao.deleteRejectedLocalSession(created.id);
        rethrow;
      }
      // Transient/offline failure: keep local RUNNING session queued safely.
      return created;
    } catch (_) {
      return created;
    }
  }

  /// Stops a running clock session with `COMPLETED` status and optional metadata.
  Future<WorkClockSession> stopClock({
    required String sessionUid,
    String? stopNotes,
    String? pauseReason,
    DateTime? stoppedAtUtc,
  }) async {
    final updated = await dao.stopSession(
      sessionUid: sessionUid,
      stopNotes: stopNotes,
      pauseReason: pauseReason,
      stoppedAtUtc: stoppedAtUtc,
    );

    if (_isReplicatedMode() || !_gateway.hasBaseUrl) {
      return updated;
    }

    final token = await _readBearerToken();
    if (token == null || token.isEmpty) {
      return updated;
    }

    try {
      WorkClockSession? synced;
      try {
        synced = await _runWithTokenRetry(
          (t) => _gateway.stopWorkClockByUid(
            sessionUid: updated.id,
            stoppedAtUtc: updated.stoppedAtUtc,
            stopNotes: updated.stopNotes,
            pauseReason: updated.pauseReason,
            bearerToken: t,
            idempotencyKey:
                'wcs-stop-${updated.id}-${updated.modifiedAtUtc.millisecondsSinceEpoch}',
          ),
        );
      } on PowerSyncUploadException catch (e) {
        if (e.statusCode == 404) {
          // Offline-created session not yet uploaded: push full session via /sync.
          synced = await _runWithTokenRetry(
            (t) => _gateway.syncWorkClock(
              session: updated,
              bearerToken: t,
              idempotencyKey: 'wcs-sync-${updated.id}',
            ),
          );
        } else {
          rethrow;
        }
      }
      if (synced != null) {
        final merged = synced.copyWith(
          userFullName: updated.userFullName,
          userUsername: updated.userUsername,
          userEmail: updated.userEmail,
          orderReference: updated.orderReference,
          customerName: updated.customerName,
        );
        await dao.upsertLocalSession(merged);
        return merged;
      }
      return updated;
    } on PowerSyncUploadException catch (e) {
      if (e.isConflict || e.isForbidden || e.isPermanent) rethrow;
      return updated;
    } catch (_) {
      return updated;
    }
  }

  /// Stops the current user's active session on `(entityType, entityId)` if any.
  Future<WorkClockSession?> stopActiveClockForOrder({
    required String entityType,
    required int entityId,
    String? stopNotes,
    String? pauseReason,
    DateTime? stoppedAtUtc,
    int? userId,
  }) async {
    final effectiveUserId = await resolveCurrentUserId(override: userId);
    final active = await dao.getActiveSessionForUserOrder(
      entityType: entityType,
      entityId: entityId,
      userId: effectiveUserId,
    );
    if (active == null) return null;
    return stopClock(
      sessionUid: active.id,
      stopNotes: stopNotes,
      pauseReason: pauseReason,
      stoppedAtUtc: stoppedAtUtc,
    );
  }

  /// Voids a clock session as `CANCELLED` (excluded from totals; never deleted).
  Future<WorkClockSession> cancelClock({
    required String sessionUid,
    String? stopNotes,
    String? pauseReason,
  }) async {
    final cancelled = await dao.cancelSession(
      sessionUid: sessionUid,
      stopNotes: stopNotes,
      pauseReason: pauseReason,
    );

    if (_isReplicatedMode() || !_gateway.hasBaseUrl) {
      return cancelled;
    }

    final token = await _readBearerToken();
    if (token == null || token.isEmpty) {
      return cancelled;
    }

    try {
      WorkClockSession? synced;
      try {
        synced = await _runWithTokenRetry(
          (t) => _gateway.cancelWorkClockByUid(
            sessionUid: cancelled.id,
            stopNotes: cancelled.stopNotes,
            pauseReason: cancelled.pauseReason,
            bearerToken: t,
            idempotencyKey:
                'wcs-cancel-${cancelled.id}-${cancelled.modifiedAtUtc.millisecondsSinceEpoch}',
          ),
        );
      } on PowerSyncUploadException catch (e) {
        if (e.statusCode == 404) {
          synced = await _runWithTokenRetry(
            (t) => _gateway.syncWorkClock(
              session: cancelled,
              bearerToken: t,
              idempotencyKey: 'wcs-sync-cancel-${cancelled.id}',
            ),
          );
        } else {
          rethrow;
        }
      }
      if (synced != null) {
        final merged = synced.copyWith(
          userFullName: cancelled.userFullName,
          userUsername: cancelled.userUsername,
          userEmail: cancelled.userEmail,
          orderReference: cancelled.orderReference,
          customerName: cancelled.customerName,
        );
        await dao.upsertLocalSession(merged);
        return merged;
      }
      return cancelled;
    } on PowerSyncUploadException catch (e) {
      if (e.isConflict || e.isForbidden || e.isPermanent) rethrow;
      return cancelled;
    } catch (_) {
      return cancelled;
    }
  }

  Future<WorkClockSession?> updateNotes({
    required String sessionUid,
    String? startNotes,
    String? stopNotes,
    String? pauseReason,
  }) async {
    final updated = await dao.updateSessionNotes(
      sessionUid: sessionUid,
      startNotes: startNotes,
      stopNotes: stopNotes,
      pauseReason: pauseReason,
    );
    if (updated == null ||
        _isReplicatedMode() ||
        !_gateway.hasBaseUrl ||
        updated.serverId == null) {
      return updated;
    }
    final token = await _readBearerToken();
    if (token == null || token.isEmpty) return updated;
    try {
      final synced = await _runWithTokenRetry(
        (t) => _gateway.patchWorkClock(
          serverId: updated.serverId!,
          startNotes: updated.startNotes,
          stopNotes: updated.stopNotes,
          pauseReason: updated.pauseReason,
          bearerToken: t,
          idempotencyKey:
              'wcs-patch-${updated.id}-${updated.modifiedAtUtc.millisecondsSinceEpoch}',
        ),
      );
      if (synced != null) {
        await dao.upsertLocalSession(synced);
        return synced;
      }
    } catch (_) {}
    return updated;
  }

  Future<OrderClockSummary?> fetchOnlineOrderClocks({
    required String entityType,
    required int entityId,
    int? currentUserId,
  }) async {
    if (!_gateway.hasBaseUrl) return null;
    final token = await _readBearerToken();
    if (token == null || token.isEmpty) return null;
    final uid = await resolveCurrentUserId(override: currentUserId);
    try {
      return await _runWithTokenRetry(
        (t) => _gateway.fetchOrderWorkClocks(
          entityType: entityType,
          entityId: entityId,
          currentUserId: uid,
          bearerToken: t,
        ),
      );
    } catch (_) {
      return null;
    }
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
    if (!_gateway.hasBaseUrl) return null;
    final token = await _readBearerToken();
    if (token == null || token.isEmpty) return null;
    try {
      return await _runWithTokenRetry(
        (t) => _gateway.fetchWorkClockHistory(
          bearerToken: t,
          entityType: entityType,
          entityId: entityId,
          status: status,
          fromUtc: fromUtc,
          toUtc: toUtc,
          search: search,
          pageNumber: pageNumber,
          pageSize: pageSize,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<WorkClockSession>?> fetchOnlineActiveClocks() async {
    if (!_gateway.hasBaseUrl) return null;
    final token = await _readBearerToken();
    if (token == null || token.isEmpty) return null;
    try {
      return await _runWithTokenRetry(
        (t) => _gateway.fetchActiveWorkClocks(bearerToken: t),
      );
    } catch (_) {
      return null;
    }
  }
}
