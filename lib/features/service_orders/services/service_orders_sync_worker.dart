import 'dart:async';
import 'dart:convert';
import 'package:signals_flutter/signals_flutter.dart';
import '../../../core/database/daos/service_orders_dao.dart';
import '../../../core/database/daos/sync_error_logs_dao.dart';
import '../../../core/network/network_exceptions.dart';
import '../../../core/network/request_snapshot.dart';
// Gene - Nov, 30, 2026: Imported work_timing_bar, DataUrl, and ServiceOrderImagesDto for preserving timing and existing server images across subsequent PUTs.
import '../../../core/utils/data_url.dart';
import '../../../core/widgets/work_timing_bar.dart';
import '../models/service_order_images_model.dart';
import '../models/service_order_model.dart';
import 'service_orders_api.dart';

/// Background worker that synchronizes offline-edited service orders with the backend API.
class ServiceOrdersSyncWorker {
  final ServiceOrdersDao _dao;
  final ServiceOrdersApi _api;
  // Gene - Nov, 23, 2026: Added optional SyncErrorLogsDao to record refused repair pushes with payload metrics.
  final SyncErrorLogsDao? _errorLog;
  // Gene - Nov, 25, 2026: Optional callback to invalidate cached ServiceOrderImagesDto after a successful push.
  final void Function(int orderId)? _onOrderSynced;

  /*
  ServiceOrdersSyncWorker(this._dao, {ServiceOrdersApi? api})
      : _api = api ?? ServiceOrdersApi();
  */
  /*
  ServiceOrdersSyncWorker(
    this._dao, {
    ServiceOrdersApi? api,
    SyncErrorLogsDao? errorLog,
  })  : _api = api ?? ServiceOrdersApi(),
        _errorLog = errorLog;
  */
  ServiceOrdersSyncWorker(
    this._dao, {
    ServiceOrdersApi? api,
    SyncErrorLogsDao? errorLog,
    void Function(int orderId)? onOrderSynced,
  })  : _api = api ?? ServiceOrdersApi(),
        _errorLog = errorLog,
        _onOrderSynced = onOrderSynced;

  // Reactive state
  final isSyncing = signal<bool>(false);
  final pendingCount = signal<int>(0);
  final lastSyncTime = signal<DateTime?>(null);
  final syncError = signal<String?>(null);
  // Gene - Nov, 30, 2026: Coalesce overlapping syncPendingOrders calls into a re-run loop so concurrent Start/Save/Complete edits are never dropped.
  Future<ServiceOrdersSyncResult>? _activeSync;
  bool _rerunRequested = false;

  /// Refresh pending count from the local database
  Future<int> refreshPendingCount() async {
    final count = await _dao.countUnsynced();
    pendingCount.value = count;
    return count;
  }

  /// Run sync process for all pending unsynced records
  /*
  Future<ServiceOrdersSyncResult> syncPendingOrders() async {
    if (isSyncing.value) {
      return ServiceOrdersSyncResult(
        success: false,
        message: 'Sync already in progress',
      );
    }

    isSyncing.value = true;
    syncError.value = null;

    int syncedSuccess = 0;
    int syncedFailed = 0;
    int removed = 0;

    try {
      final unsynced = await _dao.getUnsyncedOrders();
      pendingCount.value = unsynced.length;

      if (unsynced.isEmpty) {
        lastSyncTime.value = DateTime.now();
        return ServiceOrdersSyncResult(
          success: true,
          syncedCount: 0,
          message: 'All service orders are up to date.',
        );
      }

      // Gene - Nov, 23, 2026: Record refused repair pushes to SyncErrorLogsDao, resolve on success, and surface friendly error text.
      final failures = <String>[];
      for (final dto in unsynced) {
        final outcome = await _pushOrder(dto, failures: failures);
        switch (outcome) {
          case _OrderPushOutcome.synced:
            syncedSuccess++;
          case _OrderPushOutcome.removed:
            removed++;
          case _OrderPushOutcome.failed:
            syncedFailed++;
        }
      }

      final remaining = await _dao.countUnsynced();
      pendingCount.value = remaining;
      lastSyncTime.value = DateTime.now();

      final parts = <String>[
        if (syncedSuccess > 0) 'Synced $syncedSuccess service order(s).',
        if (removed > 0)
          '$removed service order(s) no longer exist on the server and were removed.',
        if (syncedFailed > 0) '$syncedFailed remaining offline.',
      ];

      syncError.value = failures.isEmpty ? null : failures.join('\n');

      return ServiceOrdersSyncResult(
        success: syncedFailed == 0,
        syncedCount: syncedSuccess,
        failedCount: syncedFailed,
        removedCount: removed,
        message: parts.join(' '),
      );
    } catch (e) {
      final friendly = _friendlyErrorMessage(e);
      syncError.value = friendly;
      return ServiceOrdersSyncResult(
        success: false,
        message: friendly,
      );
    } finally {
      isSyncing.value = false;
    }
  }
  */
  Future<ServiceOrdersSyncResult> syncPendingOrders() {
    final active = _activeSync;
    if (active != null) {
      _rerunRequested = true;
      return active;
    }
    final future = _runSyncPendingOrders();
    _activeSync = future;
    return future;
  }

  Future<ServiceOrdersSyncResult> _runSyncPendingOrders() async {
    isSyncing.value = true;
    syncError.value = null;

    int totalSynced = 0;
    int totalRemoved = 0;
    int lastFailed = 0;
    List<String> lastFailures = const [];

    try {
      do {
        _rerunRequested = false;
        int passSynced = 0;
        int passFailed = 0;
        int passRemoved = 0;
        final passFailures = <String>[];

        final unsynced = await _dao.getUnsyncedOrders();
        pendingCount.value = unsynced.length;

        if (unsynced.isEmpty) {
          lastFailed = 0;
          lastFailures = const [];
          continue;
        }

        for (final dto in unsynced) {
          final outcome = await _pushOrder(dto, failures: passFailures);
          switch (outcome) {
            case _OrderPushOutcome.synced:
              passSynced++;
            case _OrderPushOutcome.removed:
              passRemoved++;
            case _OrderPushOutcome.failed:
              passFailed++;
          }
        }

        totalSynced += passSynced;
        totalRemoved += passRemoved;
        lastFailed = passFailed;
        lastFailures = passFailures;
      } while (_rerunRequested);

      final remaining = await _dao.countUnsynced();
      pendingCount.value = remaining;
      lastSyncTime.value = DateTime.now();

      if (totalSynced == 0 && totalRemoved == 0 && lastFailed == 0) {
        syncError.value = null;
        return const ServiceOrdersSyncResult(
          success: true,
          syncedCount: 0,
          message: 'All service orders are up to date.',
        );
      }

      final parts = <String>[
        if (totalSynced > 0) 'Synced $totalSynced service order(s).',
        if (totalRemoved > 0)
          '$totalRemoved service order(s) no longer exist on the server and were removed.',
        if (lastFailed > 0) '$lastFailed remaining offline.',
      ];

      syncError.value = lastFailures.isEmpty ? null : lastFailures.join('\n');

      return ServiceOrdersSyncResult(
        success: lastFailed == 0,
        syncedCount: totalSynced,
        failedCount: lastFailed,
        removedCount: totalRemoved,
        message: parts.join(' '),
      );
    } catch (e) {
      final friendly = _friendlyErrorMessage(e);
      syncError.value = friendly;
      return ServiceOrdersSyncResult(
        success: false,
        message: friendly,
      );
    } finally {
      isSyncing.value = false;
      _activeSync = null;
      _rerunRequested = false;
    }
  }

  /// Sync a single unsynced service order by [orderId].
  Future<bool> syncSingleOrder(int orderId) async {
    if (isSyncing.value) return false;
    isSyncing.value = true;
    syncError.value = null;
    try {
      final dto = await _dao.getOrderById(orderId);
      if (dto == null) {
        await refreshPendingCount();
        return false;
      }
      final failures = <String>[];
      final outcome = await _pushOrder(dto, failures: failures);
      await refreshPendingCount();
      lastSyncTime.value = DateTime.now();
      if (failures.isNotEmpty) {
        syncError.value = failures.join('\n');
      }
      return outcome == _OrderPushOutcome.synced ||
          outcome == _OrderPushOutcome.removed;
    } catch (e) {
      syncError.value = _friendlyErrorMessage(e);
      return false;
    } finally {
      isSyncing.value = false;
    }
  }

  // Gene - Nov, 30, 2026: Re-hydrate untouched existing server image slots from GetServiceOrderImage as data URLs so ServiceOrdersApi.updateServiceOrder re-attaches their IFormFile parts and ASP.NET never blanks previously uploaded photos on subsequent PUTs.
  static Future<void> hydrateExistingServerImages(
    int orderId,
    Map<String, dynamic> payload,
    ServiceOrdersApi api,
  ) async {
    /*
    const slots = <String>[
      'clientSignature',
      'image1',
      'image2',
      'image3',
      'houseFrontPicture',
    ];
    */
    // Gene - Dec, 14, 2026: include image4 when re-hydrating existing server SO photos
    const slots = <String>[
      'clientSignature',
      'image1',
      'image2',
      'image3',
      'image4',
      'houseFrontPicture',
    ];
    final slotsToHydrate = <String>[];
    for (final slot in slots) {
      final raw = payload[slot]?.toString().trim() ?? '';
      if (raw.isEmpty ||
          raw == '0' ||
          raw == '1' ||
          raw == '2' ||
          raw.contains('picsum.photos') ||
          DataUrl.isDataUrl(raw)) {
        continue;
      }
      slotsToHydrate.add(slot);
    }
    if (slotsToHydrate.isEmpty) return;

    Map<String, dynamic>? rawImages;
    try {
      rawImages = await api.fetchServiceOrderImages(orderId);
    } catch (_) {
      return;
    }
    if (rawImages == null) return;

    final dto = ServiceOrderImagesDto.fromJson(rawImages);
    /*
    final fileMap = <String, ServiceOrderImageFileDto?>{
      'clientSignature': dto.clientSignature,
      'image1': dto.image1,
      'image2': dto.image2,
      'image3': dto.image3,
      'houseFrontPicture': dto.houseFrontPicture,
    };
    */
    final fileMap = <String, ServiceOrderImageFileDto?>{
      'clientSignature': dto.clientSignature,
      'image1': dto.image1,
      'image2': dto.image2,
      'image3': dto.image3,
      'image4': dto.image4,
      'houseFrontPicture': dto.houseFrontPicture,
    };

    for (final slot in slotsToHydrate) {
      final file = fileMap[slot];
      if (file == null || !file.hasImage) continue;
      var url = file.dataUrl;
      if (url == null) continue;
      if (slot == 'clientSignature' && DataUrl.mimeTypeOf(url) != 'image/png') {
        final bytes = file.bytes;
        if (bytes != null &&
            bytes.length >= 4 &&
            bytes[0] == 0x89 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x4E &&
            bytes[3] == 0x47) {
          url = DataUrl.encode(bytes, mimeType: 'image/png');
        }
      }
      payload[slot] = url;
    }
  }

  Future<_OrderPushOutcome> _pushOrder(
    ServiceOrderDto dto, {
    required List<String> failures,
  }) async {
    var payloadBytes = 0;
    Map<String, dynamic>? payload;
    final reference = 'SO-${dto.id.toString().padLeft(4, '0')}';
    try {
      payload = await dto.toApiJsonAsync();
      // Gene - Nov, 30, 2026: Hydrate existing server images before PUT /api/ServiceOrders/{id} so subsequent status/detail updates do not wipe prior uploads.
      await hydrateExistingServerImages(dto.id, payload, _api);
      payloadBytes = utf8.encode(json.encode(payload)).length;
      final ok = await _api.updateServiceOrder(dto.id, payload);
      if (ok) {
        /*
        await _dao.markAsSynced(dto.id);
        await _errorLog?.markResolved('SERVICE_ORDER', dto.id);
        return _OrderPushOutcome.synced;
        */
        // Gene - Nov, 25, 2026: Refresh local row from server copy after successful push (falling back to markAsSynced) and notify image cache.
        /*
        await _replaceWithServerCopy(dto.id);
        _onOrderSynced?.call(dto.id);
        */
        // Gene - Nov, 30, 2026: Pass pushedDto so _replaceWithServerCopy skips overwriting newer in-flight local edits and preserves Start/Stop timing.
        final finalized = await _replaceWithServerCopy(dto);
        if (finalized) {
          _onOrderSynced?.call(dto.id);
        }
        await _errorLog?.markResolved('SERVICE_ORDER', dto.id);
        return _OrderPushOutcome.synced;
      }
      const msg = 'Server rejected repair update without a detailed message.';
      failures.add('$reference: $msg');
      await _record(
        dto,
        reference: reference,
        statusCode: null,
        message: msg,
        payloadBytes: payloadBytes,
        body: payload,
      );
      return _OrderPushOutcome.failed;
    } on ApiException catch (err) {
      if (err.statusCode == 404) {
        await _dao.deleteOrder(dto.id);
        await _errorLog?.markResolved('SERVICE_ORDER', dto.id);
        return _OrderPushOutcome.removed;
      }
      failures.add('$reference: HTTP ${err.statusCode ?? "?"} ${err.message}');
      await _record(
        dto,
        reference: reference,
        statusCode: err.statusCode,
        message: err.message,
        payloadBytes: payloadBytes,
        body: payload,
        method: err.requestMethod,
        url: err.requestUrl,
        response: err.details,
      );
      return _OrderPushOutcome.failed;
    } catch (e) {
      final friendly = _friendlyErrorMessage(e);
      failures.add('$reference: $friendly');
      await _record(
        dto,
        reference: reference,
        statusCode: null,
        message: e.toString(),
        payloadBytes: payloadBytes,
        body: payload,
      );
      return _OrderPushOutcome.failed;
    }
  }

  String _friendlyErrorMessage(Object error) {
    if (error is ApiException) {
      return error.statusCode != null
          ? 'Server returned HTTP ${error.statusCode}: ${error.message}'
          : error.message;
    }
    final raw = error.toString().toLowerCase();
    if (raw.contains('socket') ||
        raw.contains('timeout') ||
        raw.contains('connection') ||
        raw.contains('network')) {
      return 'Could not reach server. Changes stay saved on this phone.';
    }
    return 'Sync paused. Changes stay saved on this phone and will retry automatically.';
  }

  Future<void> _record(
    ServiceOrderDto dto, {
    required String reference,
    required int? statusCode,
    required String message,
    required int payloadBytes,
    Map<String, dynamic>? body,
    String? method,
    String? url,
    dynamic response,
  }) async {
    try {
      await _errorLog?.log(
        entityType: 'SERVICE_ORDER',
        entityId: dto.id,
        reference: reference,
        operation: 'repair',
        statusCode: statusCode,
        message: message,
        payloadBytes: payloadBytes,
        requestMethod: method ?? 'PUT',
        requestUrl: url ?? '/api/ServiceOrders/${dto.id}',
        requestBody: body == null ? null : RequestSnapshot.body(body),
        responseBody: RequestSnapshot.response(response),
      );
    } catch (_) {}
  }

  // Gene - Nov, 25, 2026: Swap local row with server copy after push, falling back to markAsSynced if offline/unavailable.
  /*
  Future<void> _replaceWithServerCopy(int id) async {
    try {
      final fresh = await _api.fetchServiceOrderById(id);
      if (fresh != null) {
        await _dao.insertOrUpdateOrder(fresh, synced: true);
        return;
      }
    } catch (_) {}
    await _dao.markAsSynced(id);
  }
  */
  // Gene - Nov, 30, 2026: Extract _hasNewerLocalEdit helper and guard before GET, after GET, and before fallback markAsSynced so in-flight local edits are never clobbered.
  /*
  bool _hasNewerLocalEdit(ServiceOrderDto? latest, ServiceOrderDto pushedDto) {
    return latest != null &&
        !latest.isSynced &&
        (latest.visitStatus != pushedDto.visitStatus ||
            latest.supportStatus != pushedDto.supportStatus ||
            latest.visitRemarks != pushedDto.visitRemarks ||
            latest.clientSignature != pushedDto.clientSignature ||
            latest.image1 != pushedDto.image1 ||
            latest.image2 != pushedDto.image2 ||
            latest.image3 != pushedDto.image3 ||
            latest.houseFrontPicture != pushedDto.houseFrontPicture ||
            latest.startTimestamp != pushedDto.startTimestamp ||
            latest.stopTimestamp != pushedDto.stopTimestamp ||
            (latest.updatedAt != null &&
                pushedDto.updatedAt != null &&
                latest.updatedAt!.isAfter(pushedDto.updatedAt!)));
  }
  */
  bool _hasNewerLocalEdit(ServiceOrderDto? latest, ServiceOrderDto pushedDto) {
    return latest != null &&
        !latest.isSynced &&
        (latest.visitStatus != pushedDto.visitStatus ||
            latest.supportStatus != pushedDto.supportStatus ||
            latest.visitRemarks != pushedDto.visitRemarks ||
            latest.clientSignature != pushedDto.clientSignature ||
            latest.image1 != pushedDto.image1 ||
            latest.image2 != pushedDto.image2 ||
            latest.image3 != pushedDto.image3 ||
            latest.image4 != pushedDto.image4 ||
            latest.houseFrontPicture != pushedDto.houseFrontPicture ||
            latest.startTimestamp != pushedDto.startTimestamp ||
            latest.stopTimestamp != pushedDto.stopTimestamp ||
            (latest.updatedAt != null &&
                pushedDto.updatedAt != null &&
                latest.updatedAt!.isAfter(pushedDto.updatedAt!)));
  }

  // Gene - Nov, 30, 2026: Guard post-push replacement against overwriting newer in-flight local edits and preserve local Start/Stop timing when server GET omits it.
  Future<bool> _replaceWithServerCopy(ServiceOrderDto pushedDto) async {
    final latest = await _dao.getOrderById(pushedDto.id);
    /*
    final hasNewerLocalEdit = latest != null &&
        !latest.isSynced &&
        (latest.visitStatus != pushedDto.visitStatus ||
            latest.supportStatus != pushedDto.supportStatus ||
            latest.visitRemarks != pushedDto.visitRemarks ||
            latest.clientSignature != pushedDto.clientSignature ||
            latest.image1 != pushedDto.image1 ||
            latest.image2 != pushedDto.image2 ||
            latest.image3 != pushedDto.image3 ||
            latest.houseFrontPicture != pushedDto.houseFrontPicture ||
            latest.startTimestamp != pushedDto.startTimestamp ||
            latest.stopTimestamp != pushedDto.stopTimestamp ||
            (latest.updatedAt != null &&
                pushedDto.updatedAt != null &&
                latest.updatedAt!.isAfter(pushedDto.updatedAt!)));
    if (hasNewerLocalEdit) {
    */
    if (_hasNewerLocalEdit(latest, pushedDto)) {
      _rerunRequested = true;
      return false;
    }

    try {
      final fresh = await _api.fetchServiceOrderById(pushedDto.id);
      if (fresh != null) {
        final current = await _dao.getOrderById(pushedDto.id);
        /*
        if (current != null &&
            !current.isSynced &&
            (current.visitStatus != pushedDto.visitStatus ||
                current.supportStatus != pushedDto.supportStatus)) {
        */
        if (_hasNewerLocalEdit(current, pushedDto)) {
          _rerunRequested = true;
          return false;
        }
        final (mergedStart, mergedStop) = mergeWorkTimingTimestamps(
          serverStart: fresh.startTimestamp,
          serverEnd: fresh.stopTimestamp,
          localStart: current?.startTimestamp ?? pushedDto.startTimestamp,
          localEnd: current?.stopTimestamp ?? pushedDto.stopTimestamp,
        );
        await _dao.insertOrUpdateOrder(
          fresh.copyWith(
            startTimestamp: mergedStart,
            stopTimestamp: mergedStop,
          ),
          synced: true,
        );
        return true;
      }
    } catch (_) {}
    final fallbackCurrent = await _dao.getOrderById(pushedDto.id);
    if (_hasNewerLocalEdit(fallbackCurrent, pushedDto)) {
      _rerunRequested = true;
      return false;
    }
    await _dao.markAsSynced(pushedDto.id);
    return true;
  }
}

enum _OrderPushOutcome { synced, removed, failed }

class ServiceOrdersSyncResult {
  final bool success;
  final int syncedCount;
  final int failedCount;
  final int removedCount;
  final String message;

  const ServiceOrdersSyncResult({
    required this.success,
    this.syncedCount = 0,
    this.failedCount = 0,
    this.removedCount = 0,
    required this.message,
  });
}
