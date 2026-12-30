import 'dart:async';
// Gene - Nov, 28, 2026: Added convert/io, sqlite_async, PendingAttachmentsDao, and RemotePhotoCacheService for PowerSync v12 disk-backed photos.
import 'dart:convert';
import 'dart:io';
// Gene - Oct 3, 2026: Commented out unused services.dart import now that sound and haptics are encapsulated in SoundService.
// import 'package:flutter/services.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:sqlite_async/sqlite_async.dart' show SqliteWriteContext;
// Gene - Nov, 20, 2026: Added app_constants and secure_storage_service imports for persisting read service order IDs.
import '../../../core/constants/app_constants.dart';
// Gene - Nov, 28, 2026: Added NetworkExceptions import for 403 NOT_ASSIGNED handling.
import '../../../core/network/network_exceptions.dart';
// Gene - Nov, 23, 2026: Added LocationService for Nearest-first repair sorting.
// Gene - Dec, 8, 2026: import DraftStorageService to drop drafts when rescheduling or finishing tickets
import '../../../core/services/draft_storage_service.dart';
import '../../../core/services/location_service.dart';
import '../../../core/services/remote_photo_cache_service.dart';
import '../../../core/services/sound_service.dart';
import '../../../core/database/daos/pending_attachments_dao.dart';
import '../../../core/database/daos/service_orders_dao.dart';
import '../../../core/database/daos/sync_error_logs_dao.dart';
// Gene - Nov, 26, 2026: Added WorkTimingHistoryDao and WorkTimingEntry imports for logging Service Order Start/Stop sessions.
import '../../../core/database/daos/work_timing_history_dao.dart';
import '../../../core/database/models/pending_attachment.dart';
/*
import '../../../core/database/models/work_timing_entry.dart';
*/
import '../../../core/services/photo_storage_service.dart';
import '../../../core/storage/secure_storage_service.dart';
// Gene - Nov, 27, 2026: Added PowerSyncService import for replicated mode awareness.
import '../../../core/sync/powersync_service.dart';
// Gene - Nov, 25, 2026: Added shared work timing helpers and AuthSignals for Start/Finish timing tracking.
import '../../../core/widgets/work_timing_bar.dart';
import '../../auth/signals/auth_signals.dart';
// Gene - Nov, 29, 2026: Reuse HistoryRange from jobs_signals for Service Order finished-history date filtering parity.
import '../../jobs/signals/jobs_signals.dart' show HistoryRange;
// Gene - Dec, 13, 2026: import v14 team models and signals for team-aware scoping and filters
import '../../teams/models/team_models.dart';
import '../../teams/signals/teams_signals.dart';
// Gene - Dec, 13, 2026: import WorkClock v2 models, repository, and signals
import '../../../core/database/models/work_clock_session.dart';
import '../../work_clocks/repositories/work_clock_repository.dart';
import '../../work_clocks/signals/work_clock_signals.dart';
import '../models/service_order_images_model.dart';
import '../models/service_order_model.dart';
import '../services/service_orders_api.dart';
import '../services/service_orders_sync_worker.dart';

// Gene - Nov, 23, 2026: Added sort mode for Repairs queue (Priority vs Nearest GPS).
enum ServiceOrderSort { priority, nearest }

// Gene - Nov, 29, 2026: History status filter for finished Service Orders matching JobsSignals parity.
enum ServiceOrderHistoryStatusFilter {
  all('All'),
  done('Done / Resolved'),
  failed('Failed / Cancelled');

  const ServiceOrderHistoryStatusFilter(this.label);

  final String label;
}

/// Signals state container for Service Orders (repairs, maintenance, swaps).
/// Connects reactive local persistence and the background sync worker.
/*
class ServiceOrdersSignals {
  final ServiceOrdersApi api;
  final ServiceOrdersDao? dao;
  late final ServiceOrdersSyncWorker? syncWorker;
  StreamSubscription<List<ServiceOrderDto>>? _driftSubscription;

  ServiceOrdersSignals({
    ServiceOrdersApi? api,
    this.dao,
  }) : api = api ?? ServiceOrdersApi() {
    if (dao != null) {
      syncWorker = ServiceOrdersSyncWorker(dao!, api: this.api);
      _initDriftStream();
    } else {
      syncWorker = null;
    }
  }

  void _initDriftStream() {
    if (dao == null) return;
    _driftSubscription?.cancel();
    _driftSubscription = dao!.watchAllOrders().listen((rows) {
      allOrders.value = rows;
    });
  }
*/
// Gene - Oct, 1, 2026: Added onNewOrderAlert callback, newOrderAlert signal, and reactive new service order detection with sound/haptic triggers.
class ServiceOrdersSignals {
  final ServiceOrdersApi api;
  final ServiceOrdersDao? dao;
  late final ServiceOrdersSyncWorker? syncWorker;

  /// Optional notification hook for audio/vibration; injectable for tests.
  final void Function(ServiceOrderDto order)? onNewOrderAlert;

  StreamSubscription<List<ServiceOrderDto>>? _driftSubscription;
  // Gene - Nov, 20, 2026: Added storage dependency for persisting read service order IDs across restarts.
  final SecureStorageService _storage;

  /*
  ServiceOrdersSignals({
    ServiceOrdersApi? api,
    this.dao,
    this.onNewOrderAlert,
  }) : api = api ?? ServiceOrdersApi() {
    if (dao != null) {
      syncWorker = ServiceOrdersSyncWorker(dao!, api: this.api);
      _initDriftStream();
    } else {
      syncWorker = null;
    }
  }
  */
  /*
  // Gene - Nov, 20, 2026: Added optional storage parameter to constructor for read/unread badge persistence and testing.
  ServiceOrdersSignals({
    ServiceOrdersApi? api,
    this.dao,
    this.onNewOrderAlert,
    SecureStorageService? storage,
  })  : api = api ?? ServiceOrdersApi(),
        _storage = storage ?? SecureStorageService.instance {
    if (dao != null) {
      syncWorker = ServiceOrdersSyncWorker(dao!, api: this.api);
      _initDriftStream();
    } else {
      syncWorker = null;
    }
  }
  */
  // Gene - Nov, 23, 2026: Added optional errorLog parameter passed into ServiceOrdersSyncWorker.
  // Gene - Nov, 26, 2026: Added optional timingHistory parameter for recording Start/Stop sessions.
  final WorkTimingHistoryDao? timingHistory;
  final PendingAttachmentsDao? pendingAttachments;
  final Future<T> Function<T>(Future<T> Function(SqliteWriteContext tx))?
      runInTransaction;
  // Gene - Nov, 27, 2026: Flag callback indicating live PowerSync replication is active.
  final bool Function() _isReplicatedMode;
  // Gene - Nov, 29, 2026: Injectable clock for Service Order history date windows matching JobsSignals.
  final DateTime Function() clock;

  /*
  // Gene - Nov, 28, 2026: Accept optional PendingAttachmentsDao and transaction runner for atomic photo queuing.
  ServiceOrdersSignals({
    ServiceOrdersApi? api,
    this.dao,
    this.onNewOrderAlert,
    SecureStorageService? storage,
    SyncErrorLogsDao? errorLog,
    this.timingHistory,
    this.pendingAttachments,
    this.runInTransaction,
    bool Function()? isReplicatedMode,
  })  : api = api ?? ServiceOrdersApi(),
        _storage = storage ?? SecureStorageService.instance,
        _isReplicatedMode = isReplicatedMode ??
            (() => PowerSyncService.instance.isReplicatedMode) {
  */
  // Gene - Dec, 13, 2026: optional TeamsSignals for v14 team and work_assignments scoping and badges
  final TeamsSignals? teamsSignals;
  // Gene - Dec, 13, 2026: v15 WorkClockSignals overlay for SERVICE_ORDER live timing state
  late final WorkClockSignals workClocks;
  final bool _ownsWorkClocks;
  void Function()? _disposeClockOverlayEffect;
  bool _isDisposed = false;

  ServiceOrdersSignals({
    ServiceOrdersApi? api,
    this.dao,
    this.onNewOrderAlert,
    SecureStorageService? storage,
    SyncErrorLogsDao? errorLog,
    this.timingHistory,
    this.pendingAttachments,
    this.runInTransaction,
    bool Function()? isReplicatedMode,
    DateTime Function()? clock,
    this.teamsSignals,
    WorkClockSignals? workClockSignals,
  })  : api = api ?? ServiceOrdersApi(),
        _storage = storage ?? SecureStorageService.instance,
        _ownsWorkClocks = workClockSignals == null,
        _isReplicatedMode = isReplicatedMode ??
            (() =>
                PowerSyncService.instance.isInitialized &&
                PowerSyncService.instance.isReplicatedMode),
        clock = clock ?? DateTime.now {
    workClocks = workClockSignals ??
        (dao != null
            ? WorkClockSignals(
                WorkClockRepository(
                  dao!.database.workClockSessionsDao,
                  isReplicatedMode: _isReplicatedMode,
                ),
              )
            : WorkClockSignals.inMemory());
    _initClockOverlayEffect();
    if (dao != null) {
      /*
      syncWorker = ServiceOrdersSyncWorker(
        dao!,
        api: this.api,
        errorLog: errorLog,
      );
      */
      // Gene - Nov, 25, 2026: Pass clearImagesCache callback so synced repairs invalidate stale cached photos.
      syncWorker = ServiceOrdersSyncWorker(
        dao!,
        api: this.api,
        errorLog: errorLog,
        onOrderSynced: clearImagesCache,
      );
      _initDriftStream();
    } else {
      syncWorker = null;
    }
  }

  // Gene - Nov, 25, 2026: In-memory cache and fetch helper for GET /api/ServiceOrders/{id}/GetServiceOrderImage.
  final Map<int, ServiceOrderImagesDto> _imagesCache = {};
  // Gene - Nov, 28, 2026: Track 403 NOT_ASSIGNED service order IDs reactively and expose paginated local history query.
  final notAssignedOrderIds = signal<Set<int>>(<int>{});

  bool isOrderNotAssigned(int orderId) =>
      notAssignedOrderIds.value.contains(orderId);

  void _markOrderNotAssigned(int orderId) {
    if (!notAssignedOrderIds.peek().contains(orderId)) {
      notAssignedOrderIds.value = {...notAssignedOrderIds.peek(), orderId};
    }
  }

  // Gene - Dec, 13, 2026: share timing error handling across startOrder, finishOrder, and detail screen
  void markOrderNotAssignedIfForbidden(int orderId, Object error) {
    if (error is ApiException && error.isNotAssigned) {
      clearImagesCache(orderId);
      _markOrderNotAssigned(orderId);
    }
  }

  /*
  Future<String?> _handleTimingFailure(
    ServiceOrderDto updated,
    Object error, {
    required bool replicated,
    required String fallbackPrefix,
  }) async {
    if (error is ApiException) {
      if (error.isNotAssigned) {
        clearImagesCache(updated.id);
        _markOrderNotAssigned(updated.id);
        return 'This service order is no longer assigned to your account.';
      }
      if (error.statusCode == 404) {
        return 'Service order was not found on the server.';
      }
      if (error.statusCode == 400) {
        return 'Could not sync timing: ${error.message}';
      }
    }
    if (replicated) {
      return null;
    }
    final unsynced = updated.copyWith(isSynced: false);
    _upsertInMemoryOrder(unsynced);
    if (dao != null) {
      await dao!.insertOrUpdateOrder(unsynced, synced: false);
      await syncWorker?.refreshPendingCount();
    }
    return '$fallbackPrefix · sync pending ($error)';
  }
  */

  Future<ServiceOrderDto?> fetchRemoteOrderById(int orderId) async {
    if (isOrderNotAssigned(orderId)) return null;
    try {
      return await api.fetchServiceOrderById(orderId);
    } on ApiException catch (e) {
      if (e.isNotAssigned) {
        clearImagesCache(orderId);
        _markOrderNotAssigned(orderId);
        return null;
      }
      rethrow;
    }
  }

  /*
  Future<List<ServiceOrderDto>> getHistoryOrdersPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
  }) async {
    final activeDao = dao;
    if (activeDao == null) return const [];
    return activeDao.getHistoryOrdersPage(
      limit: limit,
      offset: offset,
      technicianEmail: technicianEmail ?? this.technicianEmail.value,
    );
  }
  */
  /*
  // Gene - Nov, 29, 2026: Forward optional statusFilter, city, and search filters to ServiceOrdersDao.getHistoryOrdersPage.
  Future<List<ServiceOrderDto>> getHistoryOrdersPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
    String? statusFilter,
    String? city,
    String? search,
  }) async {
    final activeDao = dao;
    if (activeDao == null) return const [];
    final effectiveEmail = onlyAssignedToMe.value
        ? (technicianEmail ?? this.technicianEmail.value)
        : null;
    return activeDao.getHistoryOrdersPage(
      limit: limit,
      offset: offset,
      technicianEmail: effectiveEmail,
      statusFilter: statusFilter,
      city: city,
      search: search,
    );
  }
  */
  // Gene - Dec, 13, 2026: keep replicated history unfiltered by email and scope local-only history via _matchesScope
  Future<List<ServiceOrderDto>> getHistoryOrdersPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
    String? statusFilter,
    String? city,
    String? search,
  }) async {
    final activeDao = dao;
    if (activeDao == null) return const [];
    final effectiveEmail = onlyAssignedToMe.value
        ? (technicianEmail ?? this.technicianEmail.value)
        : null;
    final rows = await activeDao.getHistoryOrdersPage(
      limit: limit,
      offset: offset,
      technicianEmail: effectiveEmail,
      statusFilter: statusFilter,
      city: city,
      search: search,
    );
    final overlaid = _applyClockOverlays(rows);
    if (_isReplicatedMode()) return overlaid;
    return overlaid.where(_matchesScope).toList();
  }

  /// Clear in-memory and disk service order photo caches (for tests, sync, or manual refresh).
  void clearImagesCache([int? id]) {
    if (id != null) {
      _imagesCache.remove(id);
    } else {
      _imagesCache.clear();
    }
    unawaited(
      RemotePhotoCacheService.instance.invalidate('service_orders', id),
    );
  }

  /// Fetches photo proofs and signature for a Service Order from GET /api/ServiceOrders/{id}/GetServiceOrderImage.
  Future<ServiceOrderImagesDto?> getServiceOrderImages(
    int orderId, {
    bool forceRefresh = false,
  }) async {
    if (isOrderNotAssigned(orderId) && !forceRefresh) {
      return null;
    }
    // Gene - Nov, 28, 2026: Lazy disk cache + pending_attachments overlay for offline Service Order photo previews.
    ServiceOrderImagesDto? baseDto;
    if (forceRefresh) {
      _imagesCache.remove(orderId);
      if (notAssignedOrderIds.peek().contains(orderId)) {
        notAssignedOrderIds.value = {...notAssignedOrderIds.peek()}
          ..remove(orderId);
      }
    } else if (_imagesCache.containsKey(orderId)) {
      baseDto = _imagesCache[orderId];
    } else {
      final diskJson = await RemotePhotoCacheService.instance
          .readCachedJson('service_orders', orderId);
      if (diskJson != null) {
        baseDto = ServiceOrderImagesDto.fromJson(diskJson);
        _imagesCache[orderId] = baseDto;
      }
    }

    if (baseDto == null || forceRefresh) {
      try {
        final data = await api.fetchServiceOrderImages(orderId);
        if (data != null) {
          final dto = ServiceOrderImagesDto.fromJson(data);
          baseDto = dto;
          _imagesCache[orderId] = dto;
          unawaited(
            RemotePhotoCacheService.instance
                .writeCachedJson('service_orders', orderId, dto.toJson()),
          );
        }
      } on ApiException catch (e) {
        if (e.isNotAssigned) {
          clearImagesCache(orderId);
          _markOrderNotAssigned(orderId);
          return null;
        }
        if (baseDto == null) {
          final diskJson = await RemotePhotoCacheService.instance
              .readCachedJson('service_orders', orderId);
          if (diskJson != null) {
            baseDto = ServiceOrderImagesDto.fromJson(diskJson);
          }
        }
      } catch (_) {
        if (baseDto == null) {
          final diskJson = await RemotePhotoCacheService.instance
              .readCachedJson('service_orders', orderId);
          if (diskJson != null) {
            baseDto = ServiceOrderImagesDto.fromJson(diskJson);
          }
        }
      }
    }

    final merged = await _overlayPendingServiceOrderImages(orderId, baseDto);
    if (merged != null) {
      _imagesCache[orderId] = merged;
    }
    return merged;
  }

  Future<ServiceOrderImagesDto?> _overlayPendingServiceOrderImages(
    int orderId,
    ServiceOrderImagesDto? baseDto,
  ) async {
    final attDao = pendingAttachments;
    if (attDao == null) return baseDto;
    final items = await attDao.getAllForEntity('service_orders', '$orderId');
    if (items.isEmpty) return baseDto;

    var sig = baseDto?.clientSignature;
    var img1 = baseDto?.image1;
    var img2 = baseDto?.image2;
    var img3 = baseDto?.image3;
    // Gene - Dec, 14, 2026: overlay pending image4 attachments alongside existing SO slots
    var img4 = baseDto?.image4;
    var hf = baseDto?.houseFrontPicture;

    Future<ServiceOrderImageFileDto?> decodeAttachment(
      PendingAttachment att,
    ) async {
      if (att.deleteFlag) return null;
      final path = att.filePath?.trim();
      if (path == null || path.isEmpty) return null;
      try {
        final f = File(path);
        if (!await f.exists()) return null;
        final bytes = await f.readAsBytes();
        if (bytes.isEmpty) return null;
        final isPng = path.toLowerCase().endsWith('.png') ||
            att.slotName == 'client_signature';
        return ServiceOrderImageFileDto(
          fileContents: base64Encode(bytes),
          contentType: isPng ? 'image/png' : 'image/jpeg',
          fileDownloadName: '${att.slotName}.${isPng ? 'png' : 'jpg'}',
        );
      } catch (_) {
        return null;
      }
    }

    for (final att in items) {
      final overrideFile = await decodeAttachment(att);
      switch (att.slotName) {
        case 'client_signature':
          sig = att.deleteFlag ? null : (overrideFile ?? sig);
          break;
        case 'image1':
          img1 = att.deleteFlag ? null : (overrideFile ?? img1);
          break;
        case 'image2':
          img2 = att.deleteFlag ? null : (overrideFile ?? img2);
          break;
        case 'image3':
          img3 = att.deleteFlag ? null : (overrideFile ?? img3);
          break;
        case 'image4':
          img4 = att.deleteFlag ? null : (overrideFile ?? img4);
          break;
        case 'house_front_picture':
          hf = att.deleteFlag ? null : (overrideFile ?? hf);
          break;
      }
    }

    /*
    return ServiceOrderImagesDto(
      clientSignature: sig,
      image1: img1,
      image2: img2,
      image3: img3,
      houseFrontPicture: hf,
    );
    */
    return ServiceOrderImagesDto(
      clientSignature: sig,
      image1: img1,
      image2: img2,
      image3: img3,
      image4: img4,
      houseFrontPicture: hf,
      landmarkImage: baseDto?.landmarkImage,
    );
  }

  /// Surfaced when a new open Service Order is synced or assigned to the technician.
  final newOrderAlert = signal<ServiceOrderDto?>(null);

  bool _hasInitialSnapshot = false;
  final Set<int> _knownOrderIds = <int>{};
  final Set<int> _myAssignedOrderIds = <int>{};

  // Gene - Nov, 20, 2026: Track read service order IDs per technician session so Repairs bubble only counts unread tickets.
  final readOrderIds = signal<Set<int>>(<int>{});
  int _readLoadEpoch = 0;

  // Gene - Dec, 13, 2026: project v15 work_clock_sessions state onto ServiceOrderDto list without mutating DB columns
  List<ServiceOrderDto> _applyClockOverlays(List<ServiceOrderDto> orders) {
    if (orders.isEmpty) return orders;
    return [
      for (final order in orders) _overlaySingleOrder(order),
    ];
  }

  ServiceOrderDto _overlaySingleOrder(ServiceOrderDto order) {
    final overlay = workClocks.overlayForOrder(
      WorkClockEntityType.serviceOrder,
      order.id,
    );
    if (overlay.statusOverride == null) {
      return order.withClockOverlay(clear: true);
    }
    return order.withClockOverlay(
      statusOverride: overlay.statusOverride,
      startedAtUtc: overlay.startedAt,
      stoppedAtUtc: overlay.stoppedAt,
      sessionCount: overlay.sessionCount,
    );
  }

  void _initClockOverlayEffect() {
    _disposeClockOverlayEffect?.call();
    _disposeClockOverlayEffect = effect(() {
      if (_isDisposed) return;
      workClocks.allSessions.value;
      AuthSignals.instance.currentUser.value;
      final current = allOrders.peek();
      if (current.isEmpty) return;
      final next = _applyClockOverlays(current);
      var changed = false;
      for (var i = 0; i < current.length; i++) {
        if (!identical(current[i], next[i])) {
          changed = true;
          break;
        }
      }
      if (changed) {
        allOrders.value = next;
      }
    });
  }

  void _refreshClockOverlaysNow() {
    final current = allOrders.peek();
    if (current.isEmpty) return;
    allOrders.value = _applyClockOverlays(current);
  }

  void _initDriftStream() {
    if (dao == null || _isDisposed) return;
    _driftSubscription?.cancel();
    _driftSubscription = dao!.watchAllOrders().listen((rawRows) {
      if (_isDisposed) return;
      final rows = _applyClockOverlays(rawRows);
      /*
      final email = technicianEmail.value?.trim();
      */

      /*
      // Prune cached IDs if orders were removed from local cache
      _knownOrderIds.retainAll(rows.map((o) => o.id));
      _myAssignedOrderIds.retainAll(rows.map((o) => o.id));
      */
      // Gene - Oct 3, 2026: Retain _knownOrderIds cumulatively to eliminate phantom alert storms when cached repair orders re-emit.
      _myAssignedOrderIds.retainAll(rows.map((o) => o.id));

      /*
      if (!_hasInitialSnapshot) {
        _hasInitialSnapshot = true;
      */
      // Gene - Dec, 6, 2026: hold initial snapshot open until PowerSync finishes its first account sync so existing repairs don't trigger phantom alerts
      final waitingForFirstSync = _isReplicatedMode() &&
          PowerSyncService.instance.isInitialized &&
          !PowerSyncService.instance.hasSynced;
      if (!_hasInitialSnapshot || waitingForFirstSync) {
        if (!waitingForFirstSync) {
          _hasInitialSnapshot = true;
        }
        _knownOrderIds.addAll(rows.map((o) => o.id));
        for (final order in rows) {
          /*
          final matchesTech =
              email == null || email.isEmpty || order.isAssignedTo(email);
          */
          // Gene - Dec, 13, 2026: match team and work_assignments orders on initial snapshot
          final matchesTech = _matchesScope(order);
          if (matchesTech) {
            _myAssignedOrderIds.add(order.id);
          }
        }
        allOrders.value = rows;
        return;
      }

      // Check for newly added open orders or newly assigned orders
      final newOpenOrders = <ServiceOrderDto>[];
      for (final order in rows) {
        /*
        final matchesTech =
            email == null || email.isEmpty || order.isAssignedTo(email);
        */
        // Gene - Dec, 13, 2026: include team-assigned repairs in new order alerts
        final matchesTech = _matchesScope(order);
        final isNewSynced = !_knownOrderIds.contains(order.id);
        final isNewlyAssigned = _knownOrderIds.contains(order.id) &&
            !_myAssignedOrderIds.contains(order.id) &&
            matchesTech;

        /*
        if (order.isOpen && matchesTech && (isNewSynced || isNewlyAssigned)) {
          newOpenOrders.add(order);
        }
        */
        // Gene - Nov, 20, 2026: Ensure newly reassigned open service orders reset back to unread (NEW) when re-entering the technician queue.
        if (order.isOpen && matchesTech && (isNewSynced || isNewlyAssigned)) {
          if (isNewlyAssigned) {
            markOrderAsUnread(order.id);
          }
          newOpenOrders.add(order);
        }

        _knownOrderIds.add(order.id);
        if (matchesTech) {
          _myAssignedOrderIds.add(order.id);
        } else {
          _myAssignedOrderIds.remove(order.id);
        }
      }

      allOrders.value = rows;

      if (newOpenOrders.isNotEmpty) {
        _triggerAlert(newOpenOrders.last);
      }
    }, onError: (Object error, StackTrace stackTrace) {
      if (_isDisposed) return;
      syncError.value = 'Failed to watch service orders: $error';
    });
  }

  void _triggerAlert(ServiceOrderDto order) {
    newOrderAlert.value = order;
    if (onNewOrderAlert != null) {
      onNewOrderAlert!(order);
    } else {
      /*
      try {
        SystemSound.play(SystemSoundType.alert);
        HapticFeedback.heavyImpact();
      } catch (_) {
        // Ignored when platform channels are unavailable (e.g. headless tests)
      }
      */
      /*
      // Gene - Oct 3, 2026: Added .catchError to unawaited SystemSound and HapticFeedback futures to prevent unhandled async exceptions in headless test environments.
      try {
        SystemSound.play(SystemSoundType.alert).catchError((_) {});
        HapticFeedback.heavyImpact().catchError((_) {});
      } catch (_) {
        // Ignored when platform channels are unavailable (e.g. headless tests)
      }
      */
      // Gene - Oct 3, 2026: Trigger audible chime alert and haptics via SoundService for newly added or assigned service orders.
      SoundService.instance.playAlertSound().catchError((_) {});
    }
  }

  /// Dismisses active top banner alert
  void dismissAlert() {
    newOrderAlert.value = null;
  }

  /// Scopes the service orders to technician and resets alert snapshot caches if changed
  /*
  void setTechnicianEmail(String? email) {
    if (technicianEmail.value != email) {
      _hasInitialSnapshot = false;
      _knownOrderIds.clear();
      _myAssignedOrderIds.clear();
      newOrderAlert.value = null;
    }
    technicianEmail.value = email;
  }
  */
  // Gene - Nov, 20, 2026: Restore and scope persisted read service order IDs whenever the normalized technician email changes.
  void setTechnicianEmail(String? email) {
    final previousNormalized = technicianEmail.value?.trim().toLowerCase();
    final nextNormalized = email?.trim().toLowerCase();
    if (technicianEmail.value != email) {
      _hasInitialSnapshot = false;
      _knownOrderIds.clear();
      _myAssignedOrderIds.clear();
      newOrderAlert.value = null;
    }
    technicianEmail.value = email;
    if (previousNormalized != nextNormalized) {
      if (previousNormalized != null && previousNormalized.isNotEmpty) {
        readOrderIds.value = <int>{};
      }
      if (nextNormalized == null || nextNormalized.isEmpty) {
        _readLoadEpoch++;
      } else {
        unawaited(restoreReadIds());
      }
    }
  }

  Future<void> dispose() async {
    _isDisposed = true;
    _disposeClockOverlayEffect?.call();
    _disposeClockOverlayEffect = null;
    if (_ownsWorkClocks) {
      await workClocks.dispose();
    }
    await _driftSubscription?.cancel();
    _driftSubscription = null;
  }

  /// All service orders currently loaded
  final allOrders = signal<List<ServiceOrderDto>>([]);

  /// Whether a sync request is in-flight
  final isSyncing = signal<bool>(false);

  /// Error message from last sync attempt or stream failure if any
  final syncError = signal<String?>(null);

  /// Alias for [syncError] matching sibling signal containers.
  Signal<String?> get errorMessage => syncError;

  /// Search query (subscriber name, account number, address)
  final searchQuery = signal<String>('');

  /// Filter by priority ('All', 'Urgent', 'High', 'Normal')
  final priorityFilter = signal<String>('All');

  /// Filter by concern ('All', 'Pullout', 'No Connection', 'High Loss', 'Relocation')
  final concernFilter = signal<String>('All');

  /// Filter to only tickets assigned to the logged-in technician
  final onlyAssignedToMe = signal<bool>(true);

  /// Logged-in technician email for matching
  final technicianEmail = signal<String?>(null);
  // Gene - Dec, 13, 2026: assignment filter bar selection (All / Direct / Team / specific team)
  final assignmentFilter =
      signal<AssignmentFilter>(const AssignmentFilter.all());

  void setAssignmentFilter(AssignmentFilter filter) {
    assignmentFilter.value = filter;
  }

  // Gene - Nov, 23, 2026: Sort mode signal (Priority vs Nearest) and base count before filters.
  final sortMode = signal<ServiceOrderSort>(ServiceOrderSort.priority);

  void setSortMode(ServiceOrderSort mode) => sortMode.value = mode;

  // Gene - Nov, 28, 2026: Exclude closed/completed Service Orders from baseOrdersCount so active Repairs counts match filteredOrders.
  late final ReadonlySignal<int> baseOrdersCount = computed(() {
    /*
    final onlyMe = onlyAssignedToMe.value;
    final email = technicianEmail.value?.trim();
    return allOrders.value.where((o) {
      if (!o.isOpen) return false;
      if (onlyMe &&
          email != null &&
          email.isNotEmpty &&
          !o.isAssignedTo(email)) {
        return false;
      }
      return true;
    }).length;
    */
    // Gene - Dec, 13, 2026: count team-assigned open repairs via _matchesScope
    return allOrders.value.where((o) => o.isOpen && _matchesScope(o)).length;
  });

  /// Total count of service orders visible to technician
  late final ReadonlySignal<int> totalCount =
      computed(() => filteredOrders.value.length);

  // Gene - Nov, 29, 2026: Exclude Rescheduled and closed service orders from unreadCount and unread NEW tags, matching Job Orders' unreadScheduledCount rule.
  late final ReadonlySignal<int> unreadCount = computed(() {
    final read = readOrderIds.value;
    /*
    final onlyMe = onlyAssignedToMe.value;
    final email = technicianEmail.value?.trim();
    return allOrders.value.where((order) {
      if (!order.isScheduled) return false;
      if (onlyMe &&
          (email != null && email.isNotEmpty) &&
          !order.isAssignedTo(email)) {
        return false;
      }
      return !read.contains(order.id);
    }).length;
    */
    // Gene - Dec, 13, 2026: count unread team and direct repairs via _matchesScope
    return allOrders.value
        .where((order) =>
            order.isScheduled &&
            _matchesScope(order) &&
            !read.contains(order.id))
        .length;
  });

  // Gene - Nov, 29, 2026: Scheduled, Rescheduled, and Unsynced counts for Service Orders parity with JobsSignals.
  /*
  bool _matchesScope(ServiceOrderDto order) {
    final onlyMe = onlyAssignedToMe.value;
    final email = technicianEmail.value?.trim();
    if (onlyMe &&
        email != null &&
        email.isNotEmpty &&
        !order.isAssignedTo(email)) {
      return false;
    }
    return true;
  }
  */
  // Gene - Dec, 13, 2026: trust PowerSync server scoping in replicated mode and include team/work_assignments locally
  bool _matchesScope(ServiceOrderDto order) {
    if (!onlyAssignedToMe.value) return true;
    if (_isReplicatedMode()) return true;
    final email = technicianEmail.value?.trim() ?? '';
    if (email.isEmpty) return true;
    if (order.isAssignedTo(email)) return true;

    final ts = teamsSignals;
    if (ts != null) {
      return ts.isOrderAssignedToCurrentUser(
        entityType: 'SERVICE_ORDER',
        entityId: order.id,
        assignedTeamId: order.assignedTeamId,
        assignedEmail: order.assignedEmail,
        userEmail: email,
        numericUserId:
            AuthSignals.instance.currentUser.value?.effectiveNumericUserId,
      );
    }

    final userTeams = AuthSignals.instance.currentUser.value?.teams ?? const [];
    if (order.assignedTeamId != null &&
        order.assignedTeamId! > 0 &&
        userTeams.any((t) => t.id == order.assignedTeamId)) {
      return true;
    }
    final assignedLower = order.assignedEmail?.trim().toLowerCase() ?? '';
    if (assignedLower.isNotEmpty &&
        userTeams.any(
          (t) => (t.email?.trim().toLowerCase() ?? '') == assignedLower,
        )) {
      return true;
    }
    return false;
  }

  OrderAssignmentSummary resolveAssignment(ServiceOrderDto order) {
    final ts = teamsSignals;
    if (ts != null) {
      return ts.resolveOrderAssignment(
        entityType: 'SERVICE_ORDER',
        entityId: order.id,
        assignedTeamId: order.assignedTeamId,
        assignedEmail: order.assignedEmail,
      );
    }
    final user = AuthSignals.instance.currentUser.value;
    final teams = user?.teams ?? const <UserTeamSummary>[];
    if (order.assignedTeamId != null && order.assignedTeamId! > 0) {
      final matched =
          teams.where((t) => t.id == order.assignedTeamId).firstOrNull;
      return OrderAssignmentSummary(
        assignees: [
          ResolvedAssignee(
            assigneeType: 'TEAM',
            isPrimary: true,
            teamId: order.assignedTeamId,
            teamCode: matched?.code,
            teamName: matched?.displayName ?? 'Team #${order.assignedTeamId}',
            teamType: matched?.teamType,
            teamColor: matched?.color,
            teamEmail: matched?.email,
            isFallback: true,
          ),
        ],
      );
    }
    final cleanEmail = order.assignedEmail?.trim() ?? '';
    final lowerEmail = cleanEmail.toLowerCase();
    if (lowerEmail.isEmpty) return const OrderAssignmentSummary();
    final matchedTeam = teams
        .where((t) => (t.email?.trim().toLowerCase() ?? '') == lowerEmail)
        .firstOrNull;
    if (matchedTeam != null) {
      return OrderAssignmentSummary(
        assignees: [
          ResolvedAssignee(
            assigneeType: 'TEAM',
            isPrimary: true,
            teamId: matchedTeam.id,
            teamCode: matchedTeam.code,
            teamName: matchedTeam.displayName,
            teamType: matchedTeam.teamType,
            teamColor: matchedTeam.color,
            teamEmail: matchedTeam.email,
            isFallback: true,
          ),
        ],
      );
    }
    final myEmail =
        (technicianEmail.value ?? user?.email ?? '').trim().toLowerCase();
    final isMe = myEmail.isNotEmpty && lowerEmail == myEmail;
    return OrderAssignmentSummary(
      assignees: [
        ResolvedAssignee(
          assigneeType: 'USER',
          isPrimary: true,
          userId: isMe ? user?.effectiveNumericUserId : null,
          userName: isMe ? (user?.fullName ?? cleanEmail) : cleanEmail,
          userEmail: cleanEmail,
          isCurrentUser: isMe,
          isFallback: true,
        ),
      ],
    );
  }

  late final ReadonlySignal<int> scheduledCount = computed(
    () =>
        allOrders.value.where((o) => o.isScheduled && _matchesScope(o)).length,
  );

  late final ReadonlySignal<int> rescheduledCount = computed(
    () => allOrders.value
        .where((o) => o.isRescheduled && _matchesScope(o))
        .length,
  );

  /*
  late final ReadonlySignal<int> unsyncedCount = computed(
    () => allOrders.value.where((o) => !o.isSynced).length,
  );
  */
  // Gene - Dec, 5, 2026: scope repair unsyncedCount to technicianEmail matching other Signals counts
  late final ReadonlySignal<int> unsyncedCount = computed(
    () => allOrders.value.where((o) => !o.isSynced && _matchesScope(o)).length,
  );

  // Gene - Nov, 20, 2026: Helpers to inspect, mutate, and persist read/unread status for service orders.
  String _readStorageKey([String? email]) {
    final normalized = (email ?? technicianEmail.value)?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) {
      return AppConstants.keyReadServiceOrderIds;
    }
    return '${AppConstants.keyReadServiceOrderIds}_$normalized';
  }

  bool isOrderRead(int orderId) => readOrderIds.value.contains(orderId);

  bool isOrderReadPeek(int orderId) => readOrderIds.peek().contains(orderId);

  /*
  bool isOrderUnread(ServiceOrderDto order) =>
      order.isOpen && !readOrderIds.value.contains(order.id);
  */
  bool isOrderUnread(ServiceOrderDto order) =>
      order.isScheduled && !readOrderIds.value.contains(order.id);

  void markOrderAsRead(int orderId) {
    final current = readOrderIds.peek();
    if (current.contains(orderId)) return;
    final updated = {...current, orderId};
    readOrderIds.value = updated;
    unawaited(_storage.writeIntSet(_readStorageKey(), updated));
  }

  void markOrderAsUnread(int orderId) {
    final current = readOrderIds.peek();
    if (!current.contains(orderId)) return;
    final updated = {...current}..remove(orderId);
    readOrderIds.value = updated;
    unawaited(_storage.writeIntSet(_readStorageKey(), updated));
  }

  Future<void> restoreReadIds() async {
    final epoch = ++_readLoadEpoch;
    final key = _readStorageKey();
    final stored = await _storage.readIntSet(key);
    if (epoch != _readLoadEpoch) return;
    if (stored.isEmpty) return;
    final current = readOrderIds.peek();
    final merged = {...stored, ...current};
    if (merged.length != current.length) {
      readOrderIds.value = merged;
    }
    if (current.any((id) => !stored.contains(id))) {
      unawaited(_storage.writeIntSet(key, merged));
    }
  }

  // Gene - Nov, 29, 2026: Dedicated finished-history filter signals and summary counts matching JobsSignals.
  final historyStatus = signal<ServiceOrderHistoryStatusFilter>(
    ServiceOrderHistoryStatusFilter.all,
  );
  final historyRange = signal<HistoryRange>(HistoryRange.all);
  final historyRangeStart = signal<DateTime?>(null);
  final historyRangeEnd = signal<DateTime?>(null);
  final historyCity = signal<String?>(null);
  final historySearch = signal<String>('');

  late final ReadonlySignal<List<ServiceOrderDto>> allCompletedOrders =
      computed(() {
    final list = allOrders.value
        .where((order) => order.isHistory && _matchesScope(order))
        .toList();
    list.sort((a, b) {
      final ad = a.historyDate;
      final bd = b.historyDate;
      if (ad == null && bd == null) return b.id.compareTo(a.id);
      if (ad == null) return 1;
      if (bd == null) return -1;
      final byDate = bd.compareTo(ad);
      return byDate != 0 ? byDate : b.id.compareTo(a.id);
    });
    return list;
  });

  bool _isToday(DateTime? d) {
    if (d == null) return false;
    final now = clock();
    final local = d.toLocal();
    return local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
  }

  late final ReadonlySignal<int> doneTodayCount = computed(
    () => allCompletedOrders.value.where((o) => _isToday(o.historyDate)).length,
  );

  late final ReadonlySignal<List<String>> historyCities = computed(() {
    final cities = <String>{
      for (final o in allCompletedOrders.value)
        if (o.city?.trim().isNotEmpty == true) o.city!.trim(),
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return cities;
  });

  (DateTime?, DateTime?) _windowFor(HistoryRange range) {
    final now = clock();
    final today = DateTime(now.year, now.month, now.day);
    return switch (range) {
      HistoryRange.all => (null, null),
      HistoryRange.today => (today, today.add(const Duration(days: 1))),
      HistoryRange.week => (
          today.subtract(Duration(days: today.weekday - DateTime.monday)),
          today.add(const Duration(days: 1)),
        ),
      HistoryRange.custom => (
          historyRangeStart.value,
          historyRangeEnd.value?.add(const Duration(days: 1)),
        ),
    };
  }

  bool _inWindow(ServiceOrderDto order, (DateTime?, DateTime?) window) {
    final (start, end) = window;
    if (start == null && end == null) return true;
    final d = order.historyDate?.toLocal();
    if (d == null) return false;
    if (start != null && d.isBefore(start)) return false;
    if (end != null && !d.isBefore(end)) return false;
    return true;
  }

  late final ReadonlySignal<List<ServiceOrderDto>> historyOrders = computed(() {
    final status = historyStatus.value;
    final window = _windowFor(historyRange.value);
    final city = historyCity.value?.trim().toLowerCase();
    final query = historySearch.value.trim().toLowerCase();

    return allCompletedOrders.value.where((order) {
      if (status == ServiceOrderHistoryStatusFilter.done &&
          order.isFailedOrCancelled) {
        return false;
      }
      if (status == ServiceOrderHistoryStatusFilter.failed &&
          !order.isFailedOrCancelled) {
        return false;
      }
      if (!_inWindow(order, window)) return false;
      if (city != null &&
          city.isNotEmpty &&
          (order.city ?? '').trim().toLowerCase() != city) {
        return false;
      }
      if (query.isEmpty) return true;
      final soCode = 'so-${order.id.toString().padLeft(4, '0')}';
      return soCode.contains(query) ||
          order.accountNumber.toLowerCase().contains(query) ||
          order.fullName.toLowerCase().contains(query) ||
          order.address.toLowerCase().contains(query) ||
          (order.barangay ?? '').toLowerCase().contains(query) ||
          (order.city ?? '').toLowerCase().contains(query) ||
          order.concern.toLowerCase().contains(query);
    }).toList();
  });

  late final ReadonlySignal<int> historyTotalCount =
      computed(() => allCompletedOrders.value.length);

  late final ReadonlySignal<int> historyDoneCount = computed(
    () => allCompletedOrders.value.where((o) => !o.isFailedOrCancelled).length,
  );

  late final ReadonlySignal<int> historyFailedCount = computed(
    () => allCompletedOrders.value.where((o) => o.isFailedOrCancelled).length,
  );

  late final ReadonlySignal<int> historyThisWeekCount = computed(() {
    final window = _windowFor(HistoryRange.week);
    return allCompletedOrders.value.where((o) => _inWindow(o, window)).length;
  });

  void setHistoryRange(HistoryRange range, {DateTime? start, DateTime? end}) {
    if (range == HistoryRange.custom) {
      historyRangeStart.value =
          start == null ? null : DateTime(start.year, start.month, start.day);
      historyRangeEnd.value =
          end == null ? null : DateTime(end.year, end.month, end.day);
    }
    historyRange.value = range;
  }

  void setHistoryCity(String? city) {
    historyCity.value = (city == null || city.trim().isEmpty) ? null : city;
  }

  void setHistoryStatus(ServiceOrderHistoryStatusFilter status) {
    historyStatus.value = status;
  }

  void setHistorySearch(String query) {
    historySearch.value = query;
  }

  void clearHistoryFilters() {
    historyStatus.value = ServiceOrderHistoryStatusFilter.all;
    historyRange.value = HistoryRange.all;
    historyRangeStart.value = null;
    historyRangeEnd.value = null;
    historyCity.value = null;
    historySearch.value = '';
  }

  // Gene - Nov, 28, 2026: Expose completed/closed Service Orders for the on-demand assigned_service_orders_history view.
  late final ReadonlySignal<List<ServiceOrderDto>> completedOrders =
      computed(() {
    final query = searchQuery.value.trim().toLowerCase();
    return allOrders.value.where((order) {
      /*
      if (order.isOpen) return false;
      */
      // Gene - Nov, 30, 2026: Only include true finished/closed orders in completedOrders, excluding admin-triage non-open statuses.
      if (!order.isHistory || !_matchesScope(order)) return false;
      if (query.isNotEmpty) {
        final matchAccount = order.accountNumber.toLowerCase().contains(query);
        final matchName = order.fullName.toLowerCase().contains(query);
        final matchAddress = order.address.toLowerCase().contains(query);
        final matchConcern = order.concern.toLowerCase().contains(query);
        if (!matchAccount && !matchName && !matchAddress && !matchConcern) {
          return false;
        }
      }
      return true;
    }).toList()
      ..sort((a, b) => b.id.compareTo(a.id));
  });

  /// Urgent service orders count
  late final ReadonlySignal<int> urgentCount =
      computed(() => filteredOrders.value.where((o) => o.isUrgent).length);

  /// Filtered and sorted service orders
  /*
  late final ReadonlySignal<List<ServiceOrderDto>> filteredOrders =
      computed(() {
    final query = searchQuery.value.trim().toLowerCase();
    final priority = priorityFilter.value.trim().toLowerCase();
    final concern = concernFilter.value.trim().toLowerCase();
    final onlyMe = onlyAssignedToMe.value;
    final email = technicianEmail.value?.trim();

    return allOrders.value.where((order) {
      if (onlyMe &&
          (email != null && email.isNotEmpty) &&
          !order.isAssignedTo(email)) {
        return false;
      }

      if (priority != 'all') {
        final orderPriority = (order.priorityLevel ?? '').toLowerCase();
        if (!orderPriority.contains(priority)) {
          return false;
        }
      }

      if (concern != 'all') {
        final orderConcern = order.concern.toLowerCase();
        if (!orderConcern.contains(concern)) {
          return false;
        }
      }

      if (query.isNotEmpty) {
        final matchAccount = order.accountNumber.toLowerCase().contains(query);
        final matchName = order.fullName.toLowerCase().contains(query);
        final matchAddress = order.address.toLowerCase().contains(query);
        final matchConcern = order.concern.toLowerCase().contains(query);
        if (!matchAccount && !matchName && !matchAddress && !matchConcern) {
          return false;
        }
      }

      return true;
    }).toList()
      ..sort((a, b) {
        // Urgent first, then by ID descending
        if (a.isUrgent && !b.isUrgent) return -1;
        if (!a.isUrgent && b.isUrgent) return 1;
        return b.id.compareTo(a.id);
      });
  });
  */
  // Gene - Nov, 23, 2026: Support Nearest-first GPS sorting alongside Priority sorting in filteredOrders.
  late final ReadonlySignal<List<ServiceOrderDto>> filteredOrders =
      computed(() {
    final query = searchQuery.value.trim().toLowerCase();
    final priority = priorityFilter.value.trim().toLowerCase();
    final concern = concernFilter.value.trim().toLowerCase();
    final filter = assignmentFilter.value;
    final mode = sortMode.value;
    final myPos = LocationService.instance.lastKnownPosition;

    /*
    return allOrders.value.where((order) {
    */
    // Gene - Nov, 28, 2026: Exclude closed/completed orders synced via history streams from the active Repairs queue.
    return allOrders.value.where((order) {
      if (!order.isOpen || !_matchesScope(order)) return false;
      if (filter.kind != AssignmentFilterKind.all &&
          !filter.matches(resolveAssignment(order))) {
        return false;
      }

      if (priority != 'all') {
        final orderPriority = (order.priorityLevel ?? '').toLowerCase();
        if (!orderPriority.contains(priority)) {
          return false;
        }
      }

      if (concern != 'all') {
        final orderConcern = order.concern.toLowerCase();
        if (!orderConcern.contains(concern)) {
          return false;
        }
      }

      if (query.isNotEmpty) {
        final matchAccount = order.accountNumber.toLowerCase().contains(query);
        final matchName = order.fullName.toLowerCase().contains(query);
        final matchAddress = order.address.toLowerCase().contains(query);
        final matchConcern = order.concern.toLowerCase().contains(query);
        if (!matchAccount && !matchName && !matchAddress && !matchConcern) {
          return false;
        }
      }

      return true;
    }).toList()
      ..sort((a, b) {
        // Gene - Nov, 28, 2026: Group Rescheduled repair tickets at the bottom of the queue in all sort modes.
        if (a.isRescheduled != b.isRescheduled) {
          return a.isRescheduled ? 1 : -1;
        }
        if (mode == ServiceOrderSort.nearest && myPos != null) {
          final aPos = a.latLng;
          final bPos = b.latLng;
          if (aPos != null && bPos != null) {
            final dA = LocationService.instance.distanceBetween(
              startLat: myPos.latitude,
              startLng: myPos.longitude,
              endLat: aPos.latitude,
              endLng: aPos.longitude,
            );
            final dB = LocationService.instance.distanceBetween(
              startLat: myPos.latitude,
              startLng: myPos.longitude,
              endLat: bPos.latitude,
              endLng: bPos.longitude,
            );
            final cmp = dA.compareTo(dB);
            if (cmp != 0) return cmp;
          } else if (aPos != null) {
            return -1;
          } else if (bPos != null) {
            return 1;
          }
        }
        // Urgent first, then by ID descending
        if (a.isUrgent && !b.isUrgent) return -1;
        if (!a.isUrgent && b.isUrgent) return 1;
        return b.id.compareTo(a.id);
      });
  });

  /// Fetch latest service orders from the server scoped to the logged-in technician
  /*
  Future<void> fetchRemote({String? technicianEmail}) async {
  */
  // Gene - Dec, 5, 2026: add initial flag so startup fetch joins existing connect instead of restarting sync
  Future<void> fetchRemote({
    String? technicianEmail,
    bool initial = false,
  }) async {
    /*
    final effectiveEmail =
        (technicianEmail ?? this.technicianEmail.value)?.trim();
    */
    // Gene - Nov, 28, 2026: Retry profile refresh when technicianEmail is missing in REST mode and reconnect PowerSync when manually refreshing in replicated mode.
    var effectiveEmail =
        (technicianEmail ?? this.technicianEmail.value)?.trim();
    /*
    if (effectiveEmail != null && effectiveEmail.isNotEmpty) {
      this.technicianEmail.value = effectiveEmail;
    }
    */
    // Gene - Oct 3, 2026: Used setTechnicianEmail to reset snapshot and assigned caches when scoping to an email on fetch.
    if (effectiveEmail != null && effectiveEmail.isNotEmpty) {
      setTechnicianEmail(effectiveEmail);
    }
    // Gene - Nov, 27, 2026: Downstream rows arrive via PowerSync streaming when replicated mode is active.
    /*
    if (_isReplicatedMode()) {
      _imagesCache.clear();
      if (PowerSyncService.instance.isInitialized) {
        await PowerSyncService.instance.reconnect();
      }
      return;
    }
    */
    // Gene - Dec, 5, 2026: let initial startup connect without forcing a stream restart
    if (_isReplicatedMode()) {
      _imagesCache.clear();
      if (PowerSyncService.instance.isInitialized) {
        if (initial) {
          await PowerSyncService.instance.connectIfConfigured();
        } else {
          await PowerSyncService.instance.reconnect();
        }
      }
      return;
    }
    if (effectiveEmail == null || effectiveEmail.isEmpty) {
      await AuthSignals.instance.refreshProfile();
      final refreshedEmail =
          AuthSignals.instance.currentUser.value?.email.trim() ?? '';
      if (refreshedEmail.isNotEmpty) {
        effectiveEmail = refreshedEmail;
        setTechnicianEmail(refreshedEmail);
      }
    }
    isSyncing.value = true;
    syncError.value = null;

    try {
      /*
      if (syncWorker != null && syncWorker!.pendingCount.value > 0) {
        await syncWorker!.syncPendingOrders();
      }
      */
      // Gene - Nov, 8, 2026: Refresh pendingCount from SQLite before checking so offline-queued service orders always flush on startup/sync.
      if (syncWorker != null) {
        await syncWorker!.refreshPendingCount();
        if (syncWorker!.pendingCount.value > 0) {
          await syncWorker!.syncPendingOrders();
        }
      }
      final remoteList = await api.fetchServiceOrders();
      /*
      final scopedList = (effectiveEmail != null && effectiveEmail.isNotEmpty)
          ? remoteList.where((dto) => dto.isAssignedTo(effectiveEmail)).toList()
          : remoteList;
      */
      // Gene - Dec, 13, 2026: keep team-assigned repairs in REST fetch fallback using _matchesScope
      final scopedList = (effectiveEmail != null && effectiveEmail.isNotEmpty)
          ? remoteList.where(_matchesScope).toList()
          : remoteList;

      if (dao != null) {
        final pending = await dao!.getUnsyncedIds();
        // Gene - Nov, 25, 2026: Preserve local Start/Stop timestamps when server GET rows omit them.
        final existingOrders = await dao!.getAllOrders();
        final existingMap = {for (final o in existingOrders) o.id: o};
        final fresh = <ServiceOrderDto>[];
        final keep = <int>{};
        for (final dto in scopedList) {
          keep.add(dto.id);
          if (pending.contains(dto.id)) continue;
          final existing = existingMap[dto.id];
          if (existing != null) {
            /*
            final mergedStart = normalizeTimingTimestamp(dto.startTimestamp) ??
                normalizeTimingTimestamp(existing.startTimestamp);
            final serverStop = normalizeTimingTimestamp(dto.stopTimestamp);
            final localStop = normalizeTimingTimestamp(existing.stopTimestamp);
            final mergedStop = (mergedStart != null &&
                    serverStop != null &&
                    serverStop.isAfter(mergedStart))
                ? serverStop
                : (mergedStart != null &&
                        localStop != null &&
                        localStop.isAfter(mergedStart))
                    ? localStop
                    : (serverStop ?? localStop);
            */
            // Gene - Nov, 26, 2026: Use mergeWorkTimingTimestamps so a restarted local session is never reverted by an older server session.
            final (mergedStart, mergedStop) = mergeWorkTimingTimestamps(
              serverStart: dto.startTimestamp,
              serverEnd: dto.stopTimestamp,
              localStart: existing.startTimestamp,
              localEnd: existing.stopTimestamp,
            );
            fresh.add(dto.copyWith(
              startTimestamp: mergedStart,
              stopTimestamp: mergedStop,
            ));
          } else {
            fresh.add(dto);
          }
        }
        if (fresh.isNotEmpty) {
          await dao!.insertAllOrders(fresh, synced: true);
        }
        /*
        await dao!.deleteSyncedOrdersNotIn(keep);
        */
        /*
        // Gene - Oct 3, 2026: Guard deleteSyncedOrdersNotIn with keep.isNotEmpty to prevent wiping all service orders on empty responses.
        if (keep.isNotEmpty) {
          await dao!.deleteSyncedOrdersNotIn(keep);
        }
        */
        // Gene - Nov, 13, 2026: Always prune synced service orders absent from verified remote list responses (even when keep is empty).
        await dao!.deleteSyncedOrdersNotIn(keep);
        // Gene - Nov, 25, 2026: Evict stale photo cache for refreshed/deleted service orders.
        /*
        _imagesCache.removeWhere((id, _) => !pending.contains(id));
        */
        // Gene - Nov, 30, 2026: Also invalidate disk photo cache for refreshed/deleted non-pending service orders.
        for (final id in _imagesCache.keys.toList()) {
          if (!pending.contains(id)) {
            clearImagesCache(id);
          }
        }
        for (final dto in fresh) {
          if (!pending.contains(dto.id)) {
            unawaited(
              RemotePhotoCacheService.instance
                  .invalidate('service_orders', dto.id),
            );
          }
        }
      } else {
        allOrders.value = _applyClockOverlays(scopedList);
      }
    } catch (e) {
      syncError.value = 'Failed to load service orders: $e';
    } finally {
      isSyncing.value = false;
    }
  }

  /// Update single service order locally and remotely
  Future<bool> submitCompletion(ServiceOrderDto updated) async {
    isSyncing.value = true;
    syncError.value = null;

    // Gene - Dec, 8, 2026: reject completion or edits on orders that are already rescheduled or finished
    /*
    final existingOrder =
        (dao != null ? await dao!.getOrderById(updated.id) : null) ??
            allOrders.value.where((o) => o.id == updated.id).firstOrNull;
    */
    // Gene - Dec, 8, 2026: check in-memory orders first so submitCompletion avoids an extra SQLite round-trip before writing
    final existingOrder =
        allOrders.value.where((o) => o.id == updated.id).firstOrNull ??
            (dao != null ? await dao!.getOrderById(updated.id) : null);
    if (existingOrder != null &&
        (existingOrder.isHistory || existingOrder.isRescheduled)) {
      syncError.value =
          'This service order is view-only and cannot be modified.';
      isSyncing.value = false;
      return false;
    }

    // Offload Base64 photos & signatures to disk files before SQLite write
    final photoStorage = PhotoStorageService.instance;
    /*
    final savedSig = await photoStorage.savePhotoLocally(
      updated.clientSignature,
      tag: 'sig',
      entityId: updated.id,
    );
    final savedImg1 = await photoStorage.savePhotoLocally(
      updated.image1,
      tag: 'img1',
      entityId: updated.id,
    );
    final savedImg2 = await photoStorage.savePhotoLocally(
      updated.image2,
      tag: 'img2',
      entityId: updated.id,
    );
    final savedImg3 = await photoStorage.savePhotoLocally(
      updated.image3,
      tag: 'img3',
      entityId: updated.id,
    );
    // Gene - Dec, 14, 2026: persist image4 locally before SO sync
    final savedImg4 = await photoStorage.savePhotoLocally(
      updated.image4,
      tag: 'img4',
      entityId: updated.id,
    );
    final savedHf = await photoStorage.savePhotoLocally(
      updated.houseFrontPicture,
      tag: 'house_front',
      entityId: updated.id,
    );

    /*
    final prepared = updated.copyWith(
      clientSignature: savedSig,
      image1: savedImg1,
      image2: savedImg2,
      image3: savedImg3,
      houseFrontPicture: savedHf,
      isSynced: false,
      updatedAt: DateTime.now(),
    );
    */
    final prepared = updated.copyWith(
      clientSignature: savedSig,
      image1: savedImg1,
      image2: savedImg2,
      image3: savedImg3,
      image4: savedImg4,
      houseFrontPicture: savedHf,
      isSynced: false,
      updatedAt: DateTime.now(),
    );
    // Gene - Nov, 25, 2026: Invalidate cached remote photos for this order so UI reflects local edits/clears immediately.
    _imagesCache.remove(updated.id);

    if (dao != null) {
      // Optimistic local persist; PowerSync or the sync worker pushes it to the server.
      await dao!.insertOrUpdateOrder(prepared, synced: false);
      if (_isReplicatedMode()) {
        if (prepared.isHistory || prepared.isRescheduled) {
          await DraftStorageService.instance
              .clearDraft('service_order_${updated.id}');
        }
        isSyncing.value = false;
        return true;
      }
      // Gene - Nov, 8, 2026: Update pendingCount before triggering background sync worker.
      await syncWorker?.refreshPendingCount();
      // Proactively trigger background sync
      unawaited(syncWorker?.syncPendingOrders());
      if (prepared.isHistory || prepared.isRescheduled) {
        await DraftStorageService.instance
            .clearDraft('service_order_${updated.id}');
      }
      isSyncing.value = false;
      return true;
    }
    */
    // Gene - Nov, 28, 2026: In replicated PowerSync v12 mode, stage compressed photos strictly in pending_attachments atomically inside the same writeTransaction as scalar fields.
    if (dao != null && _isReplicatedMode() && pendingAttachments != null) {
      final existing = await dao!.getOrderById(updated.id);
      final stagedAttachments =
          <({String slotName, String? filePath, bool deleteFlag})>[];

      Future<void> stageSlot(
        String slotName,
        String? incoming,
        String? previous,
      ) async {
        if (incoming == null) return;
        final clean = incoming.trim();
        if (clean.isEmpty) {
          if (previous != null && previous.trim().isNotEmpty) {
            stagedAttachments
                .add((slotName: slotName, filePath: null, deleteFlag: true));
          }
          return;
        }
        if (previous != null && clean == previous.trim()) return;
        final savedPath = await photoStorage.savePendingMediaFromValue(
          clean,
          isSignature: slotName == 'client_signature',
        );
        if (savedPath != null && savedPath.isNotEmpty) {
          stagedAttachments.add(
            (slotName: slotName, filePath: savedPath, deleteFlag: false),
          );
        }
      }

      await stageSlot('client_signature', updated.clientSignature,
          existing?.clientSignature);
      await stageSlot('image1', updated.image1, existing?.image1);
      await stageSlot('image2', updated.image2, existing?.image2);
      await stageSlot('image3', updated.image3, existing?.image3);
      // Gene - Dec, 14, 2026: stage image4 attachment in replicated SO submit flow
      await stageSlot('image4', updated.image4, existing?.image4);
      await stageSlot('house_front_picture', updated.houseFrontPicture,
          existing?.houseFrontPicture);

      final prepared = updated.copyWith(
        isSynced: false,
        updatedAt: DateTime.now(),
      );

      Future<void> writeAtomic(SqliteWriteContext? tx) async {
        if (tx != null) {
          await dao!.insertOrUpdateOrderInTx(
            tx,
            prepared,
            synced: false,
            omitPhotoColumns: true,
          );
          for (final item in stagedAttachments) {
            await pendingAttachments!.upsertInTx(
              tx,
              entityType: 'service_orders',
              entityId: '${updated.id}',
              slotName: item.slotName,
              filePath: item.filePath,
              deleteFlag: item.deleteFlag,
            );
          }
        } else {
          await dao!.insertOrUpdateOrder(
            prepared,
            synced: false,
            omitPhotoColumns: true,
          );
          for (final item in stagedAttachments) {
            await pendingAttachments!.upsert(
              entityType: 'service_orders',
              entityId: '${updated.id}',
              slotName: item.slotName,
              filePath: item.filePath,
              deleteFlag: item.deleteFlag,
            );
          }
        }
      }

      // Gene - Nov, 30, 2026: Optimistically update in-memory allOrders and clear both memory and disk photo caches in replicated mode.
      _upsertInMemoryOrder(prepared);
      if (runInTransaction != null) {
        await runInTransaction!((tx) => writeAtomic(tx));
      } else {
        await writeAtomic(null);
      }
      /*
      _imagesCache.remove(updated.id);
      */
      clearImagesCache(updated.id);
      if (prepared.isHistory || prepared.isRescheduled) {
        await DraftStorageService.instance
            .clearDraft('service_order_${updated.id}');
      }
      isSyncing.value = false;
      return true;
    }

    final savedSig = await photoStorage.savePhotoLocally(
      updated.clientSignature,
      tag: 'sig',
      entityId: updated.id,
    );
    final savedImg1 = await photoStorage.savePhotoLocally(
      updated.image1,
      tag: 'img1',
      entityId: updated.id,
    );
    final savedImg2 = await photoStorage.savePhotoLocally(
      updated.image2,
      tag: 'img2',
      entityId: updated.id,
    );
    final savedImg3 = await photoStorage.savePhotoLocally(
      updated.image3,
      tag: 'img3',
      entityId: updated.id,
    );
    // Gene - Dec, 14, 2026: persist image4 locally before SO sync
    final savedImg4 = await photoStorage.savePhotoLocally(
      updated.image4,
      tag: 'img4',
      entityId: updated.id,
    );
    final savedHf = await photoStorage.savePhotoLocally(
      updated.houseFrontPicture,
      tag: 'house_front',
      entityId: updated.id,
    );

    /*
    final prepared = updated.copyWith(
      clientSignature: savedSig,
      image1: savedImg1,
      image2: savedImg2,
      image3: savedImg3,
      houseFrontPicture: savedHf,
      isSynced: false,
      updatedAt: DateTime.now(),
    );
    */
    final prepared = updated.copyWith(
      clientSignature: savedSig,
      image1: savedImg1,
      image2: savedImg2,
      image3: savedImg3,
      image4: savedImg4,
      houseFrontPicture: savedHf,
      isSynced: false,
      updatedAt: DateTime.now(),
    );
    // Gene - Nov, 25, 2026: Invalidate cached remote photos for this order so UI reflects local edits/clears immediately.
    /*
    _imagesCache.remove(updated.id);
    */
    // Gene - Nov, 30, 2026: Evict both memory and disk photo caches after local Service Order photo/report submission.
    clearImagesCache(updated.id);

    if (dao != null) {
      // Optimistic local persist; PowerSync or the sync worker pushes it to the server.
      // Gene - Nov, 29, 2026: Optimistically update in-memory allOrders before local SQLite write so detail/list UI reflects status changes immediately.
      _upsertInMemoryOrder(prepared);
      await dao!.insertOrUpdateOrder(prepared, synced: false);
      if (_isReplicatedMode()) {
        if (prepared.isHistory || prepared.isRescheduled) {
          await DraftStorageService.instance
              .clearDraft('service_order_${updated.id}');
        }
        isSyncing.value = false;
        return true;
      }
      // Gene - Nov, 8, 2026: Update pendingCount before triggering background sync worker.
      await syncWorker?.refreshPendingCount();
      // Proactively trigger background sync
      unawaited(syncWorker?.syncPendingOrders());
      if (prepared.isHistory || prepared.isRescheduled) {
        await DraftStorageService.instance
            .clearDraft('service_order_${updated.id}');
      }
      isSyncing.value = false;
      return true;
    }

    try {
      final payload = await prepared.toApiJsonAsync();
      // Gene - Nov, 30, 2026: Re-hydrate untouched existing server images in direct-API fallback so prior uploads are preserved on subsequent PUTs.
      await ServiceOrdersSyncWorker.hydrateExistingServerImages(
        prepared.id,
        payload,
        api,
      );
      final ok = await api.updateServiceOrder(prepared.id, payload);
      if (ok) {
        if (prepared.isHistory || prepared.isRescheduled) {
          await DraftStorageService.instance
              .clearDraft('service_order_${updated.id}');
        }
        // Update in-memory list
        final list = List<ServiceOrderDto>.from(allOrders.value);
        final idx = list.indexWhere((o) => o.id == prepared.id);
        if (idx != -1) {
          list[idx] = prepared.copyWith(isSynced: true);
        } else {
          list.insert(0, prepared.copyWith(isSynced: true));
        }
        allOrders.value = list;
        return true;
      }
    } catch (e) {
      syncError.value = 'Failed to update service order: $e';
    } finally {
      isSyncing.value = false;
    }
    return false;
  }

  // Gene - Nov, 25, 2026: Track in-flight Start/Finish timing calls and persist/sync Service Order work timing.
  final busyTimingOrderIds = signal<Set<int>>(<int>{});

  // Gene - Nov, 26, 2026: Expose currently started (in-progress) Service Order so other Service Orders and Job Orders hide Start.
  late final ReadonlySignal<ServiceOrderDto?> activeStartedOrder = computed(() {
    for (final order in allOrders.value) {
      /*
      if (!order.isOpen || !order.isTimingInProgress) continue;
      */
      // Gene - Nov, 28, 2026: Exclude Rescheduled orders from locking Start across active repairs.
      if (!order.isOpen ||
          order.isRescheduled ||
          !order.isTimingInProgress ||
          !_matchesScope(order)) {
        continue;
      }
      return order;
    }
    return null;
  });

  /*
  String _resolveTechId([String? override]) {
    final explicit = override?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final user = AuthSignals.instance.currentUser.value;
    if (user != null) {
      if (user.id > 0) return user.id.toString();
      if (user.email.trim().isNotEmpty) return user.email.trim();
    }
    final email = technicianEmail.value?.trim();
    if (email != null && email.isNotEmpty) return email;
    return '0';
  }
  */
  /*
  // Gene - Nov, 26, 2026: Use shared resolveTimingUserId so Service Order timing and history share the exact same userId.
  String _resolveTechId([String? override]) => resolveTimingUserId(
        override: override,
        fallbackEmail: technicianEmail.value,
      );
  */

  /*
  // Gene - Nov, 26, 2026: Helpers to resolve technician identity/email metadata for Service Order audit fields.
  String? _resolveModifiedBy(ServiceOrderDto order) {
    final fullName = AuthSignals.instance.currentUser.value?.fullName.trim();
    if (fullName != null && fullName.isNotEmpty) return fullName;
    final email = technicianEmail.value?.trim();
    if (email != null && email.isNotEmpty) return email;
    return order.modifiedBy;
  }
  */
  // Gene - Dec, 13, 2026: record signed-in technician email in modifiedBy instead of display name
  String? _resolveModifiedBy(ServiceOrderDto order) {
    final authEmail = AuthSignals.instance.currentUser.value?.email.trim();
    if (authEmail != null && authEmail.isNotEmpty) return authEmail;
    final email = technicianEmail.value?.trim();
    if (email != null && email.isNotEmpty) return email;
    final fullName = AuthSignals.instance.currentUser.value?.fullName.trim();
    if (fullName != null && fullName.isNotEmpty) return fullName;
    return order.modifiedBy;
  }

  String? _resolveUserEmail(ServiceOrderDto order) {
    final authEmail = AuthSignals.instance.currentUser.value?.email.trim();
    if (authEmail != null && authEmail.isNotEmpty) return authEmail;
    final email = technicianEmail.value?.trim();
    if (email != null && email.isNotEmpty) return email;
    return order.userEmail;
  }

  void _upsertInMemoryOrder(ServiceOrderDto order) {
    final nextOrder = _overlaySingleOrder(order);
    final list = List<ServiceOrderDto>.from(allOrders.value);
    final idx = list.indexWhere((o) => o.id == nextOrder.id);
    if (idx != -1) {
      list[idx] = nextOrder;
    } else {
      list.insert(0, nextOrder);
    }
    allOrders.value = list;
  }

  /*
  Future<String?> startOrder(ServiceOrderDto order, {String? techId}) async {
    if (busyTimingOrderIds.value.contains(order.id)) return null;
    busyTimingOrderIds.value = {...busyTimingOrderIds.value, order.id};
    final now = DateTime.now().toUtc();
    final updated = order.copyWith(
      startTimestamp: now,
      updatedAt: now,
    );
    _upsertInMemoryOrder(updated);
    if (dao != null) {
      await dao!.insertOrUpdateOrder(updated, synced: true);
    }
    try {
      await api.createTiming(
        joId: order.id,
        techId: _resolveTechId(techId),
        startTime: now,
        endTime: now,
      );
      return null;
    } catch (e) {
      final unsynced = updated.copyWith(isSynced: false);
      _upsertInMemoryOrder(unsynced);
      if (dao != null) {
        await dao!.insertOrUpdateOrder(unsynced, synced: false);
        await syncWorker?.refreshPendingCount();
      }
      return 'Started locally · sync pending ($e)';
    } finally {
      busyTimingOrderIds.value = {...busyTimingOrderIds.value}
        ..remove(order.id);
    }
  }

  Future<String?> finishOrder(ServiceOrderDto order, {String? techId}) async {
    if (busyTimingOrderIds.value.contains(order.id)) return null;
    busyTimingOrderIds.value = {...busyTimingOrderIds.value, order.id};
    final start = normalizeTimingTimestamp(order.startTimestamp) ??
        DateTime.now().toUtc().subtract(const Duration(seconds: 1));
    var end = DateTime.now().toUtc();
    if (!end.isAfter(start)) {
      end = start.add(const Duration(seconds: 1));
    }
    final updated = order.copyWith(
      startTimestamp: start,
      stopTimestamp: end,
      updatedAt: end,
    );
    _upsertInMemoryOrder(updated);
    if (dao != null) {
      await dao!.insertOrUpdateOrder(updated, synced: true);
    }
    try {
      await api.updateTiming(
        joId: order.id,
        techId: _resolveTechId(techId),
        startTime: start,
        endTime: end,
      );
      return null;
    } catch (e) {
      final unsynced = updated.copyWith(isSynced: false);
      _upsertInMemoryOrder(unsynced);
      if (dao != null) {
        await dao!.insertOrUpdateOrder(unsynced, synced: false);
        await syncWorker?.refreshPendingCount();
      }
      return 'Finished locally · sync pending ($e)';
    } finally {
      busyTimingOrderIds.value = {...busyTimingOrderIds.value}
        ..remove(order.id);
    }
  }
  */
  // Gene - Dec, 13, 2026: migrate ServiceOrder start, finish, and cancel timing to v15 work_clock_sessions
  Future<String?> startOrder(
    ServiceOrderDto order, {
    String? techId,
    bool hasOtherActiveOrder = false,
    String? startNotes,
  }) async {
    if (!order.canWork) {
      return order.isRescheduled
          ? 'Rescheduled service orders are view-only.'
          : 'Finished service orders cannot be started.';
    }
    if (order.id <= 0) {
      return 'Could not sync timing: invalid service order ID.';
    }
    if (busyTimingOrderIds.value.contains(order.id)) return null;
    final currentActive = activeStartedOrder.value;
    final hasOtherBusyStart =
        busyTimingOrderIds.value.any((id) => id != order.id);
    if (hasOtherActiveOrder ||
        hasOtherBusyStart ||
        (currentActive != null && currentActive.id != order.id)) {
      return 'Finish the active order before starting another.';
    }
    busyTimingOrderIds.value = {...busyTimingOrderIds.value, order.id};
    try {
      final parsedExplicitUid = int.tryParse(techId?.trim() ?? '');
      final res = await workClocks.startClock(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: order.id,
        startNotes: startNotes,
        userId: parsedExplicitUid,
        orderReference: 'SO-${order.id.toString().padLeft(4, '0')}',
        customerName: order.fullName,
      );
      if (res.isNotAssigned) {
        clearImagesCache(order.id);
        _markOrderNotAssigned(order.id);
      }
      _refreshClockOverlaysNow();
      return res.error;
    } finally {
      busyTimingOrderIds.value = {...busyTimingOrderIds.value}
        ..remove(order.id);
    }
  }

  Future<String?> finishOrder(
    ServiceOrderDto order, {
    String? techId,
    String? stopNotes,
    String? pauseReason,
  }) async {
    if (order.id <= 0) {
      return 'Could not sync timing: invalid service order ID.';
    }
    if (busyTimingOrderIds.value.contains(order.id)) return null;
    busyTimingOrderIds.value = {...busyTimingOrderIds.value, order.id};
    try {
      final parsedExplicitUid = int.tryParse(techId?.trim() ?? '');
      final res = await workClocks.stopActiveClockForOrder(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: order.id,
        stopNotes: stopNotes,
        pauseReason: pauseReason,
        userId: parsedExplicitUid,
      );
      if (res.isNotAssigned) {
        clearImagesCache(order.id);
        _markOrderNotAssigned(order.id);
      }
      _refreshClockOverlaysNow();
      return res.error;
    } finally {
      busyTimingOrderIds.value = {...busyTimingOrderIds.value}
        ..remove(order.id);
    }
  }

  Future<String?> cancelOrderClock(
    ServiceOrderDto order, {
    required String sessionUid,
    String? stopNotes,
    String? pauseReason,
  }) async {
    if (busyTimingOrderIds.value.contains(order.id)) return null;
    busyTimingOrderIds.value = {...busyTimingOrderIds.value, order.id};
    try {
      final res = await workClocks.cancelClock(
        sessionUid: sessionUid,
        entityType: WorkClockEntityType.serviceOrder,
        entityId: order.id,
        stopNotes: stopNotes,
        pauseReason: pauseReason,
      );
      _refreshClockOverlaysNow();
      return res.error;
    } finally {
      busyTimingOrderIds.value = {...busyTimingOrderIds.value}
        ..remove(order.id);
    }
  }
  /*
  // Gene - Nov, 26, 2026: Enforce single active order guard in startOrder, support restarting stopped orders (resetting stopTimestamp = now), and record Start/Stop history.
  Future<String?> startOrder(
    ServiceOrderDto order, {
    String? techId,
    bool hasOtherActiveOrder = false,
  }) async {
    // Gene - Nov, 29, 2026: Reject starting Rescheduled or finished Service Orders matching Job Orders rules.
    if (!order.canWork) {
      return order.isRescheduled
          ? 'Rescheduled service orders are view-only.'
          : 'Finished service orders cannot be started.';
    }
    // Gene - Dec, 13, 2026: reject invalid or non-positive order IDs before starting timing
    if (order.id <= 0) {
      return 'Could not sync timing: invalid service order ID.';
    }
    if (busyTimingOrderIds.value.contains(order.id)) return null;
    final currentActive = activeStartedOrder.value;
    /*
    if (hasOtherActiveOrder ||
        (currentActive != null && currentActive.id != order.id)) {
      return 'Finish the active order before starting another.';
    }
    */
    // Gene - Nov, 28, 2026: Also block concurrent Start taps on another Service Order while an in-flight startOrder write is pending.
    final hasOtherBusyStart =
        busyTimingOrderIds.value.any((id) => id != order.id);
    if (hasOtherActiveOrder ||
        hasOtherBusyStart ||
        (currentActive != null && currentActive.id != order.id)) {
      return 'Finish the active order before starting another.';
    }
    busyTimingOrderIds.value = {...busyTimingOrderIds.value, order.id};
    var now = DateTime.now().toUtc();
    final prevStart = normalizeTimingTimestamp(order.startTimestamp);
    final prevStop = normalizeTimingTimestamp(order.stopTimestamp);
    for (final prev in [prevStart, prevStop]) {
      if (prev != null && !now.isAfter(prev)) {
        now = prev.add(const Duration(seconds: 1));
      }
    }
    final resolvedTechId = _resolveTechId(techId);
    final resolvedUserName = _resolveModifiedBy(order);
    final updated = order.copyWith(
      startTimestamp: now,
      stopTimestamp: now,
      modifiedBy: resolvedUserName,
      modifiedDate: now,
      techModifiedDate: now,
      userEmail: _resolveUserEmail(order),
      updatedAt: now,
    );
    _upsertInMemoryOrder(updated);
    final replicated = _isReplicatedMode();
    if (dao != null) {
      await dao!.insertOrUpdateOrder(updated, synced: !replicated);
    }
    final entryId = await timingHistory?.recordStart(
      orderType: WorkTimingEntry.orderTypeServiceOrder,
      orderId: order.id,
      orderReference: 'SO-${order.id.toString().padLeft(4, '0')}',
      customerName: order.fullName,
      userId: resolvedTechId,
      userName: resolvedUserName,
      startTime: now,
      isSynced: false,
    );
    try {
      await api.createTiming(
        joId: order.id,
        techId: resolvedTechId,
        startTime: now,
        endTime: now,
        idempotencyKey:
            'so_${order.id}_create_${now.toUtc().millisecondsSinceEpoch}',
      );
      if (entryId != null) {
        await timingHistory?.markSynced(entryId, isSynced: true);
      }
      return null;
    /*
    } catch (e) {
      if (replicated) {
        // start_timestamp & audit fields are queued via PowerSync ps_crud on service_orders.
        return null;
      }
      final unsynced = updated.copyWith(isSynced: false);
      _upsertInMemoryOrder(unsynced);
      if (dao != null) {
        await dao!.insertOrUpdateOrder(unsynced, synced: false);
        await syncWorker?.refreshPendingCount();
      }
      return 'Started locally · sync pending ($e)';
    */
    // Gene - Dec, 13, 2026: handle 400, 403 NOT_ASSIGNED, and 404 without re-queueing or wiping DB
    } catch (e) {
      return _handleTimingFailure(
        updated,
        e,
        replicated: replicated,
        fallbackPrefix: 'Started locally',
      );
    } finally {
      busyTimingOrderIds.value = {...busyTimingOrderIds.value}
        ..remove(order.id);
    }
  }

  Future<String?> finishOrder(ServiceOrderDto order, {String? techId}) async {
    // Gene - Dec, 13, 2026: reject invalid or non-positive order IDs before finishing timing
    if (order.id <= 0) {
      return 'Could not sync timing: invalid service order ID.';
    }
    if (busyTimingOrderIds.value.contains(order.id)) return null;
    busyTimingOrderIds.value = {...busyTimingOrderIds.value, order.id};
    final start = normalizeTimingTimestamp(order.startTimestamp) ??
        DateTime.now().toUtc().subtract(const Duration(seconds: 1));
    var end = DateTime.now().toUtc();
    if (!end.isAfter(start)) {
      end = start.add(const Duration(seconds: 1));
    }
    final resolvedTechId = _resolveTechId(techId);
    final resolvedUserName = _resolveModifiedBy(order);
    final updated = order.copyWith(
      startTimestamp: start,
      stopTimestamp: end,
      modifiedBy: resolvedUserName,
      modifiedDate: end,
      techModifiedDate: end,
      userEmail: _resolveUserEmail(order),
      updatedAt: end,
    );
    _upsertInMemoryOrder(updated);
    final replicated = _isReplicatedMode();
    if (dao != null) {
      await dao!.insertOrUpdateOrder(updated, synced: !replicated);
    }
    final entryId = await timingHistory?.recordFinish(
      orderType: WorkTimingEntry.orderTypeServiceOrder,
      orderId: order.id,
      orderReference: 'SO-${order.id.toString().padLeft(4, '0')}',
      customerName: order.fullName,
      userId: resolvedTechId,
      userName: resolvedUserName,
      startTime: start,
      endTime: end,
      isSynced: false,
    );
    try {
      await api.updateTiming(
        joId: order.id,
        techId: resolvedTechId,
        startTime: start,
        endTime: end,
        idempotencyKey:
            'so_${order.id}_update_${end.toUtc().millisecondsSinceEpoch}',
      );
      if (entryId != null) {
        await timingHistory?.markSynced(entryId, isSynced: true);
      }
      return null;
    /*
    } catch (e) {
      if (replicated) {
        // stop_timestamp & duration are queued via PowerSync ps_crud on service_orders.
        return null;
      }
      final unsynced = updated.copyWith(isSynced: false);
      _upsertInMemoryOrder(unsynced);
      if (dao != null) {
        await dao!.insertOrUpdateOrder(unsynced, synced: false);
        await syncWorker?.refreshPendingCount();
      }
      return 'Finished locally · sync pending ($e)';
    */
    // Gene - Dec, 13, 2026: handle 400, 403 NOT_ASSIGNED, and 404 without re-queueing or wiping DB
    } catch (e) {
      return _handleTimingFailure(
        updated,
        e,
        replicated: replicated,
        fallbackPrefix: 'Finished locally',
      );
    } finally {
      busyTimingOrderIds.value = {...busyTimingOrderIds.value}
        ..remove(order.id);
    }
  }
  */

  // Gene - Dec, 13, 2026: stop active v2 clock on reschedule without mutating service_orders timestamps or calling legacy updatetiming
  /*
  Future<bool> changeOrderStatus(
    ServiceOrderDto order, {
    required String visitStatus,
    String? visitRemarks,
  }) async {
    if (order.isHistory || order.isRescheduled) {
      syncError.value =
          'This service order is view-only and cannot be modified.';
      return false;
    }
    final normalized = visitStatus.trim();
    final isReschedule = normalized.toLowerCase().startsWith('reschedule');
    final now = DateTime.now().toUtc();
    final resolvedUserName = _resolveModifiedBy(order);
    final resolvedEmail = _resolveUserEmail(order);

    if (isReschedule) {
      await workClocks.stopActiveClockForOrder(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: order.id,
        pauseReason: WorkClockPauseReasons.rescheduled,
        stopNotes: visitRemarks,
      );
      _refreshClockOverlaysNow();
    }

    final cleanRemarks = visitRemarks?.trim();
    final updated = order.copyWith(
      visitStatus: isReschedule ? 'Rescheduled' : normalized,
      visitRemarks: isReschedule
          ? (cleanRemarks != null && cleanRemarks.isNotEmpty
              ? cleanRemarks
              : order.visitRemarks)
          : order.visitRemarks,
      supportStatus: normalized.toLowerCase() == 'in progress'
          ? 'In Progress'
          : (order.supportStatus.toLowerCase() == 'in progress' && !isReschedule
              ? 'Open'
              : order.supportStatus),
      modifiedBy: resolvedUserName,
      modifiedDate: now,
      techModifiedDate: now,
      userEmail: resolvedEmail,
      updatedAt: now,
    );
    return submitCompletion(updated);
  }
  */
  // Gene - Dec, 14, 2026: close active v2 clock and persist reason for Failed as well as Rescheduled
  /*
  Future<bool> changeOrderStatus(
    ServiceOrderDto order, {
    required String visitStatus,
    String? visitRemarks,
  }) async {
  */
  // Gene - Dec, 15, 2026: accept visitBy when changing SO status to Rescheduled or Failed
  Future<bool> changeOrderStatus(
    ServiceOrderDto order, {
    required String visitStatus,
    String? visitBy,
    String? visitRemarks,
  }) async {
    if (order.isHistory || order.isRescheduled) {
      syncError.value =
          'This service order is view-only and cannot be modified.';
      return false;
    }
    final normalized = visitStatus.trim();
    final lower = normalized.toLowerCase();
    final isReschedule = lower.startsWith('reschedule');
    final isFailed = lower == 'failed';
    final closesWork = isReschedule || isFailed;
    final now = DateTime.now().toUtc();
    final resolvedUserName = _resolveModifiedBy(order);
    final resolvedEmail = _resolveUserEmail(order);

    if (closesWork) {
      await workClocks.stopActiveClockForOrder(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: order.id,
        pauseReason: isFailed
            ? WorkClockPauseReasons.failed
            : WorkClockPauseReasons.rescheduled,
        stopNotes: visitRemarks,
      );
      _refreshClockOverlaysNow();
    }

    final cleanRemarks = visitRemarks?.trim();
    final cleanVisitBy = visitBy?.trim();
    final nextVisitStatus =
        isReschedule ? 'Rescheduled' : (isFailed ? 'Failed' : normalized);
    final updated = order.copyWith(
      visitStatus: nextVisitStatus,
      visitBy: closesWork && cleanVisitBy != null && cleanVisitBy.isNotEmpty
          ? cleanVisitBy
          : order.visitBy,
      visitRemarks: closesWork
          ? (cleanRemarks != null && cleanRemarks.isNotEmpty
              ? cleanRemarks
              : order.visitRemarks)
          : order.visitRemarks,
      supportStatus: lower == 'in progress'
          ? 'In Progress'
          : (order.supportStatus.toLowerCase() == 'in progress' && !isReschedule
              ? 'Open'
              : order.supportStatus),
      modifiedBy: resolvedUserName,
      modifiedDate: now,
      techModifiedDate: now,
      userEmail: resolvedEmail,
      updatedAt: now,
    );
    return submitCompletion(updated);
  }
  /*
  // Gene - Nov, 29, 2026: Move an open Service Order between Scheduled, In Progress, and Rescheduled (with reason in visitRemarks), auto-finishing any active timing session when Rescheduled.
  Future<bool> changeOrderStatus(
    ServiceOrderDto order, {
    required String visitStatus,
    String? visitRemarks,
  }) async {
    // Gene - Dec, 8, 2026: reject status changes on rescheduled or finished service orders
    if (order.isHistory || order.isRescheduled) {
      syncError.value =
          'This service order is view-only and cannot be modified.';
      return false;
    }
    final normalized = visitStatus.trim();
    final isReschedule = normalized.toLowerCase().startsWith('reschedule');
    final now = DateTime.now().toUtc();
    final resolvedTechId = _resolveTechId();
    final resolvedUserName = _resolveModifiedBy(order);
    final resolvedEmail = _resolveUserEmail(order);

    DateTime? nextStart = order.startTimestamp;
    DateTime? nextStop = order.stopTimestamp;
    if (isReschedule && order.isTimingInProgress) {
      final start = normalizeTimingTimestamp(order.startTimestamp) ??
          now.subtract(const Duration(seconds: 1));
      var end = now;
      if (!end.isAfter(start)) {
        end = start.add(const Duration(seconds: 1));
      }
      nextStart = start;
      nextStop = end;
      /*
      await timingHistory?.recordFinish(
        orderType: WorkTimingEntry.orderTypeServiceOrder,
        orderId: order.id,
        orderReference: 'SO-${order.id.toString().padLeft(4, '0')}',
        customerName: order.fullName,
        userId: resolvedTechId,
        userName: resolvedUserName,
        startTime: start,
        endTime: end,
        isSynced: false,
      );
      */
      // Gene - Nov, 30, 2026: Capture finish entry ID and perform best-effort api.updateTiming + markSynced on online reschedule.
      final entryId = await timingHistory?.recordFinish(
        orderType: WorkTimingEntry.orderTypeServiceOrder,
        orderId: order.id,
        orderReference: 'SO-${order.id.toString().padLeft(4, '0')}',
        customerName: order.fullName,
        userId: resolvedTechId,
        userName: resolvedUserName,
        startTime: start,
        endTime: end,
        isSynced: false,
      );
      try {
        final ok = await api.updateTiming(
          joId: order.id,
          techId: resolvedTechId,
          startTime: start,
          endTime: end,
          idempotencyKey:
              'so_${order.id}_update_${end.toUtc().millisecondsSinceEpoch}',
        );
        if (ok && entryId != null) {
          await timingHistory?.markSynced(entryId, isSynced: true);
        }
      /*
      } catch (_) {
        // Best-effort timing sync; local finish entry stays recorded.
      }
      */
      // Gene - Dec, 13, 2026: record 403 NOT_ASSIGNED on best-effort reschedule timing update without wiping DB
      } catch (e) {
        markOrderNotAssignedIfForbidden(order.id, e);
      }
    }

    final cleanRemarks = visitRemarks?.trim();
    final updated = order.copyWith(
      visitStatus: isReschedule ? 'Rescheduled' : normalized,
      visitRemarks: isReschedule
          ? (cleanRemarks != null && cleanRemarks.isNotEmpty
              ? cleanRemarks
              : order.visitRemarks)
          : order.visitRemarks,
      supportStatus: normalized.toLowerCase() == 'in progress'
          ? 'In Progress'
          : (order.supportStatus.toLowerCase() == 'in progress' && !isReschedule
              ? 'Open'
              : order.supportStatus),
      startTimestamp: nextStart,
      stopTimestamp: nextStop,
      modifiedBy: resolvedUserName,
      modifiedDate: now,
      techModifiedDate: now,
      userEmail: resolvedEmail,
      updatedAt: now,
    );
    return submitCompletion(updated);
  }
  */
}
