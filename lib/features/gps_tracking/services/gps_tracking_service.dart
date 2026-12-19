import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/database/models/work_clock_session.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/utils/app_environment.dart';
import '../models/gps_models.dart';
import '../storage/gps_queue_store.dart';
// Gene - Dec, 19, 2026: request Android 13+ notification permission before starting FGS tracking
import 'android_notification_permission_service.dart';
import 'device_battery_service.dart';
import 'gps_api_client.dart';

// Gene - Dec, 19, 2026: separate device GPS off from app permission denial
enum _LocationAccessState {
  granted,
  serviceDisabled,
  denied,
  deniedForever,
}

/// Adaptive live GPS tracking and offline queue flush service.
///
/// Mirrors `SwitchReadApi/Docs/FLUTTER_GPS_INTEGRATION.md`:
/// - Never touches PowerSync (`ps_crud`); writes breadcrumbs to [GpsQueueStore].
/// - Enforces server policy from `GET /api/v2/gps/config` (`trackingEnabled`,
///   `shiftOnly`, `movingIntervalSeconds`, `minDistanceMeters`,
///   `stationaryHeartbeatSeconds`, `maxAccuracyMeters`, `maxBatchSize`).
/// - Sends `heartbeatOnly: true` updates when stationary to keep online status
///   and battery percentage current without writing duplicate breadcrumbs.
class GpsTrackingService {
  static final GpsTrackingService instance = GpsTrackingService._internal();

  final GpsQueueStore _store;
  final GpsApiClient _apiClient;
  final DeviceBatteryService _batteryService;
  final SecureStorageService _storage;
  final AndroidNotificationPermissionService _notificationPermissionService;
  final Stream<Position> Function(LocationSettings settings)?
      _positionStreamFactory;
  final Future<Position?> Function()? _currentPositionGetter;
  final Future<bool> Function()? _permissionChecker;
  final Future<bool> Function()? _locationServiceEnabledChecker;
  final DateTime Function() _clock;
  final bool _enablePlatformTracking;
  final bool _requireDisclosure;

  // Reactive state
  final config = signal<GpsTrackingConfig>(GpsTrackingConfig.defaults);
  final status = signal<GpsTrackingStatus>(GpsTrackingStatus.pausedOffDuty);
  final pendingCount = signal<int>(0);
  final isOnDuty = signal<bool>(true);
  // Gene - Dec, 19, 2026: track whether the user accepted the prominent location disclosure
  final disclosureAccepted = signal<bool>(false);
  final lastFixAtUtc = signal<DateTime?>(null);
  final lastUploadAtUtc = signal<DateTime?>(null);
  final lastActivityState = signal<String>(GpsActivityState.idle);
  final lastError = signal<String?>(null);

  // Active technician context
  String _actorEmail = '';
  int _actorId = 0;
  int? _teamId;
  AppEnvironmentMode _environmentMode = AppEnvironmentMode.staging;
  WorkClockSession? _activeClock;
  bool _initialized = false;
  Future<void>? _initFuture;
  bool _disposed = false;
  bool _isFlushing = false;
  bool _hasPermission = false;
  bool _isAppForeground = true;

  // Adaptive sampling state
  StreamSubscription<Position>? _positionSub;
  int? _activeStreamDistanceFilter;
  int? _activeStreamIntervalSec;
  Timer? _flushTimer;
  Timer? _heartbeatTimer;
  int? _activeHeartbeatSeconds;
  Position? _lastAcceptedPosition;
  Position? _lastRecordedPosition;
  DateTime? _lastRecordedAtUtc;

  GpsTrackingService._internal({
    GpsQueueStore? store,
    GpsApiClient? apiClient,
    DeviceBatteryService? batteryService,
    SecureStorageService? storage,
    AndroidNotificationPermissionService? notificationPermissionService,
    Stream<Position> Function(LocationSettings settings)? positionStreamFactory,
    Future<Position?> Function()? currentPositionGetter,
    Future<bool> Function()? permissionChecker,
    Future<bool> Function()? locationServiceEnabledChecker,
    DateTime Function()? clock,
    bool? enablePlatformTracking,
    bool requireDisclosure = true,
  })  : _store = store ?? GpsQueueStore(),
        _apiClient = apiClient ?? GpsApiClient(),
        _batteryService = batteryService ?? DeviceBatteryService.instance,
        _storage = storage ?? SecureStorageService.instance,
        _notificationPermissionService = notificationPermissionService ??
            AndroidNotificationPermissionService.instance,
        _positionStreamFactory = positionStreamFactory,
        _currentPositionGetter = currentPositionGetter,
        _permissionChecker = permissionChecker,
        _locationServiceEnabledChecker = locationServiceEnabledChecker,
        _clock = clock ?? (() => DateTime.now().toUtc()),
        _enablePlatformTracking =
            enablePlatformTracking ?? _defaultPlatformEnabled(),
        _requireDisclosure = requireDisclosure;

  @visibleForTesting
  factory GpsTrackingService.forTesting({
    required GpsQueueStore store,
    required GpsApiClient apiClient,
    DeviceBatteryService? batteryService,
    SecureStorageService? storage,
    AndroidNotificationPermissionService? notificationPermissionService,
    Stream<Position> Function(LocationSettings settings)? positionStreamFactory,
    Future<Position?> Function()? currentPositionGetter,
    Future<bool> Function()? permissionChecker,
    Future<bool> Function()? locationServiceEnabledChecker,
    DateTime Function()? clock,
    bool enablePlatformTracking = true,
    bool requireDisclosure = false,
  }) =>
      GpsTrackingService._internal(
        store: store,
        apiClient: apiClient,
        batteryService: batteryService,
        storage: storage,
        notificationPermissionService: notificationPermissionService,
        positionStreamFactory: positionStreamFactory,
        currentPositionGetter: currentPositionGetter,
        permissionChecker: permissionChecker,
        locationServiceEnabledChecker: locationServiceEnabledChecker,
        clock: clock,
        enablePlatformTracking: enablePlatformTracking,
        requireDisclosure: requireDisclosure,
      );

  static bool _defaultPlatformEnabled() =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  String get accountScope {
    final cleanEmail = _actorEmail.trim().toLowerCase();
    if (cleanEmail.isEmpty && _actorId <= 0) return '';
    final identity = cleanEmail.isNotEmpty ? cleanEmail : 'id:$_actorId';
    return '${_environmentMode.storageValue}:$identity';
  }

  bool get _hasActor =>
      _actorEmail.trim().isNotEmpty || _actorId > 0;

  bool get _isNoopTestSingleton =>
      !_store.isTestingStore && Platform.environment.containsKey('FLUTTER_TEST');

  bool get _shouldCollect {
    if (_disposed || !_hasActor) return false;
    final cfg = config.value;
    if (!cfg.trackingEnabled) return false;
    if (!isOnDuty.value && _activeClock == null) return false;
    // Gene - Dec, 19, 2026: manual Off Duty already pauses tracking unless a work clock is active
    // if (cfg.shiftOnly && !isOnDuty.value && _activeClock == null) return false;
    return true;
  }

  // Gene - Dec, 19, 2026: gate OS prompts behind the prominent in-app disclosure
  bool get requiresInteractiveDisclosure =>
      _requireDisclosure &&
      !_isNoopTestSingleton &&
      _hasActor &&
      config.value.trackingEnabled &&
      _shouldCollect &&
      !disclosureAccepted.value;

  /// Opens the standalone GPS queue DB and restores persisted on-duty state.
  /*
  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    if (_isNoopTestSingleton) return;
    try {
      await _store.initialize();
      await _store.pruneExpired(nowUtc: _clock().toUtc());
    } catch (_) {}
    try {
      final raw =
          (await _storage.read(AppConstants.keyGpsTrackingOnDuty))?.trim();
      if (raw == 'false' || raw == '0') {
        isOnDuty.value = false;
      } else if (raw == 'true' || raw == '1') {
        isOnDuty.value = true;
      }
    } catch (_) {}
    await _refreshPendingCount();
  }
  */
  // Gene - Dec, 19, 2026: serialize initialization so concurrent callers wait for DB and prefs restore
  Future<void> initialize() {
    if (_disposed) return Future<void>.value();
    if (_initialized) return _initFuture ?? Future<void>.value();
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    if (_isNoopTestSingleton) {
      _initialized = true;
      return;
    }
    try {
      await _store.initialize();
      await _store.pruneExpired(nowUtc: _clock().toUtc());
    } catch (_) {}
    try {
      final raw =
          (await _storage.read(AppConstants.keyGpsTrackingOnDuty))?.trim();
      if (raw == 'false' || raw == '0') {
        isOnDuty.value = false;
      } else if (raw == 'true' || raw == '1') {
        isOnDuty.value = true;
      }
    } catch (_) {}
    try {
      final acceptedRaw =
          (await _storage.read(AppConstants.keyGpsDisclosureAccepted))?.trim();
      if (acceptedRaw == 'true' || acceptedRaw == '1') {
        disclosureAccepted.value = true;
      } else if (acceptedRaw == 'false' || acceptedRaw == '0') {
        disclosureAccepted.value = false;
      }
    } catch (_) {}
    await _refreshPendingCount();
    _initialized = true;
  }

  // Gene - Dec, 19, 2026: persist disclosure acceptance before requesting location or notification rights
  Future<void> acceptDisclosure() async {
    if (_disposed) return;
    await initialize();
    disclosureAccepted.value = true;
    try {
      await _storage.write(AppConstants.keyGpsDisclosureAccepted, 'true');
    } catch (_) {}
    if (!_isNoopTestSingleton &&
        !kIsWeb &&
        Platform.isAndroid &&
        _isAppForeground) {
      await _notificationPermissionService.requestPermission();
    }
    await _syncPipelineState();
  }

  // Gene - Dec, 19, 2026: track foreground lifecycle so Android 14+ never starts a location FGS in background
  void setAppForeground(bool isForeground) {
    _isAppForeground = isForeground;
  }

  Future<bool> openLocationSettings() async {
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppSettings() async {
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  /// Updates the active technician, team, environment mode, and WorkClock context.
  Future<void> updateTechnicianContext({
    required String? email,
    required int? numericUserId,
    int? teamId,
    required AppEnvironmentMode environmentMode,
    WorkClockSession? activeClock,
  }) async {
    if (_disposed) return;
    await initialize();

    final nextEmail = (email ?? '').trim().toLowerCase();
    final nextId = numericUserId ?? 0;
    final nextTeamId = (teamId != null && teamId > 0) ? teamId : null;
    final prevScope = accountScope;

    _actorEmail = nextEmail;
    _actorId = nextId;
    _teamId = nextTeamId;
    _environmentMode = environmentMode;
    _activeClock = activeClock;

    if (_isNoopTestSingleton) {
      if (!_hasActor || (!isOnDuty.value && _activeClock == null)) {
        status.value = GpsTrackingStatus.pausedOffDuty;
      } else if (!config.value.trackingEnabled) {
        status.value = GpsTrackingStatus.disabledByPolicy;
      } else if (_activeClock != null) {
        status.value = GpsTrackingStatus.trackingOnSite;
      } else {
        status.value = GpsTrackingStatus.waitingForFix;
      }
      return;
    }

    final scopeChanged = prevScope != accountScope;
    if (scopeChanged) {
      _lastAcceptedPosition = null;
      _lastRecordedPosition = null;
      _lastRecordedAtUtc = null;
      await _refreshPendingCount();
    }

    if (!_hasActor) {
      await _stopCollection();
      status.value = GpsTrackingStatus.pausedOffDuty;
      return;
    }

    if (scopeChanged) {
      await refreshConfig();
    }
    await _syncPipelineState();
  }

  /// Starts tracking for the already-bound technician context.
  Future<void> startForCurrentContext() async {
    if (_disposed || _isNoopTestSingleton) return;
    await initialize();
    if (!_hasActor) return;
    await refreshConfig();
    await _syncPipelineState();
    await flushQueue();
  }

  /// Fetches policy from `/api/v2/gps/config` and adjusts timers/stream.
  Future<GpsTrackingConfig> refreshConfig() async {
    if (!_hasActor || _isNoopTestSingleton) return config.value;
    final fetched = await _apiClient.fetchConfig(
      actorEmail: _actorEmail,
      actorId: _actorId,
    );
    if (fetched != null && !_disposed) {
      config.value = fetched;
      await _syncPipelineState();
    }
    return config.value;
  }

  /// Toggles the technician's on-duty shift state and records a transition pin.
  Future<void> setOnDuty(bool nextOnDuty) async {
    isOnDuty.value = nextOnDuty;
    if (_isNoopTestSingleton) {
      if (!config.value.trackingEnabled) {
        status.value = GpsTrackingStatus.disabledByPolicy;
      } else if (!nextOnDuty && _activeClock == null) {
        status.value = GpsTrackingStatus.pausedOffDuty;
      } else if (_activeClock != null) {
        status.value = GpsTrackingStatus.trackingOnSite;
      } else {
        status.value = GpsTrackingStatus.waitingForFix;
      }
      return;
    }
    try {
      await _storage.write(
        AppConstants.keyGpsTrackingOnDuty,
        nextOnDuty ? 'true' : 'false',
      );
    } catch (_) {}

    if (!nextOnDuty && _activeClock == null) {
      await recordEventPin(activityState: GpsActivityState.offDuty);
      await _stopCollection();
      status.value = config.value.trackingEnabled
          ? GpsTrackingStatus.pausedOffDuty
          : GpsTrackingStatus.disabledByPolicy;
      return;
    }

    await _syncPipelineState();
    if (nextOnDuty) {
      await recordEventPin(
        activityState: _activeClock != null
            ? GpsActivityState.onSite
            : GpsActivityState.idle,
      );
    }
  }

  /// Called when the app returns to foreground.
  Future<void> onAppResumed() async {
    // Gene - Dec, 19, 2026: mark foreground before syncing pipeline so FGS starts only while visible
    setAppForeground(true);
    if (_disposed || !_hasActor || _isNoopTestSingleton) return;
    await refreshConfig();
    await _syncPipelineState();
    await flushQueue();
  }

  /// Sends a best-effort `OFF_DUTY` pin and halts GPS streams before logout.
  Future<void> stopForLogout() async {
    if (!_isNoopTestSingleton && _hasActor && config.value.trackingEnabled) {
      try {
        await recordEventPin(activityState: GpsActivityState.offDuty);
      } catch (_) {}
    }
    await _stopCollection();
    _actorEmail = '';
    _actorId = 0;
    _teamId = null;
    _activeClock = null;
    _lastAcceptedPosition = null;
    _lastRecordedPosition = null;
    _lastRecordedAtUtc = null;
    pendingCount.value = 0;
    status.value = GpsTrackingStatus.pausedOffDuty;
  }

  /// Stops active streams/timers when switching between Staging and Live.
  Future<void> stopForEnvironmentSwitch() async {
    await _stopCollection();
    _lastAcceptedPosition = null;
    _lastRecordedPosition = null;
    _lastRecordedAtUtc = null;
    status.value = GpsTrackingStatus.pausedOffDuty;
  }

  /// Records an immediate event pin (e.g. WorkClock Start/Stop, Off Duty).
  Future<void> recordEventPin({
    String? activityState,
    String? entityType,
    int? entityId,
    int? workClockServerId,
  }) async {
    if (_disposed ||
        !_hasActor ||
        !config.value.trackingEnabled ||
        _isNoopTestSingleton) {
      return;
    }
    await initialize();

    final pos = await _acquireCurrentOrLastPosition();
    if (pos == null || !_passesNoiseGate(pos)) return;

    final now = _clock().toUtc();
    final battery = await _batteryService.readBattery();
    final speedKmh = _speedKmhOf(pos);
    final clock = _activeClock;
    final resolvedState = activityState ??
        (clock != null
            ? GpsActivityState.onSite
            : (speedKmh >= 3.0 ? GpsActivityState.moving : GpsActivityState.idle));

    final ping = GpsPingRecord(
      accountScope: accountScope,
      recordedAtUtc: now,
      latitude: pos.latitude,
      longitude: pos.longitude,
      accuracyMeters: _accuracyMetersOf(pos),
      speedKmh: speedKmh,
      headingDeg: _headingDegOf(pos),
      batteryPct: battery.batteryPct,
      isMoving: resolvedState == GpsActivityState.moving || speedKmh >= 3.0,
      isMocked: pos.isMocked,
      isCharging: battery.isCharging,
      activityState: resolvedState,
      teamId: _teamId,
      workClockSessionId: workClockServerId ?? clock?.serverId,
      entityType: entityType ?? clock?.entityType,
      entityId: entityId ?? clock?.entityId,
      createdAtUtc: now,
    );

    _lastAcceptedPosition = pos;
    _lastRecordedPosition = pos;
    _lastRecordedAtUtc = ping.recordedAtUtc;
    lastFixAtUtc.value = ping.recordedAtUtc;
    lastActivityState.value = ping.activityState;

    await _store.enqueue(ping);
    await _refreshPendingCount();
    await flushQueue();
  }

  /// Evaluates a location fix against noise, distance, moving-interval, and
  /// heading-change thresholds, queuing only meaningful breadcrumbs.
  @visibleForTesting
  Future<bool> handlePosition(Position pos) async {
    if (_disposed || !_shouldCollect || _isNoopTestSingleton) return false;
    await initialize();

    if (!_passesNoiseGate(pos)) {
      return false;
    }

    _lastAcceptedPosition = pos;
    final now = _clock().toUtc();
    final cfg = config.value;
    final speedKmh = _speedKmhOf(pos);
    final headingDeg = _headingDegOf(pos);

    final prevPos = _lastRecordedPosition;
    final prevAt = _lastRecordedAtUtc;
    final elapsedSec =
        prevAt == null ? cfg.movingIntervalSeconds : now.difference(prevAt).inSeconds;
    final distMeters = prevPos == null
        ? cfg.minDistanceMeters.toDouble()
        : Geolocator.distanceBetween(
            prevPos.latitude,
            prevPos.longitude,
            pos.latitude,
            pos.longitude,
          );
    final headingDelta = _headingDeltaDeg(prevPos, headingDeg);
    final isMoving = speedKmh >= 3.0 ||
        (prevPos != null && distMeters >= cfg.minDistanceMeters);

    final shouldRecord = prevPos == null ||
        (isMoving &&
            (elapsedSec >= cfg.movingIntervalSeconds ||
                (headingDelta >= 25 && elapsedSec >= 5))) ||
        (distMeters >= cfg.minDistanceMeters && elapsedSec >= 5);

    if (!shouldRecord) {
      return false;
    }

    final battery = await _batteryService.readBattery();
    final clock = _activeClock;
    final activityState = isMoving
        ? GpsActivityState.moving
        : (clock != null ? GpsActivityState.onSite : GpsActivityState.idle);

    final ping = GpsPingRecord(
      accountScope: accountScope,
      recordedAtUtc: now,
      latitude: pos.latitude,
      longitude: pos.longitude,
      accuracyMeters: _accuracyMetersOf(pos),
      speedKmh: speedKmh,
      headingDeg: headingDeg,
      batteryPct: battery.batteryPct,
      isMoving: isMoving,
      isMocked: pos.isMocked,
      isCharging: battery.isCharging,
      activityState: activityState,
      teamId: _teamId,
      workClockSessionId: clock?.serverId,
      entityType: clock?.entityType,
      entityId: clock?.entityId,
      createdAtUtc: now,
    );

    _lastRecordedPosition = pos;
    _lastRecordedAtUtc = ping.recordedAtUtc;
    lastFixAtUtc.value = ping.recordedAtUtc;
    lastActivityState.value = activityState;
    _updateActiveStatus();

    await _store.enqueue(ping);
    final count = await _refreshPendingCount();

    if (prevPos == null || count >= 25) {
      unawaited(flushQueue());
    }
    return true;
  }

  /// Sends a stationary `heartbeatOnly: true` status/battery refresh when no
  /// moving breadcrumb was uploaded within `stationaryHeartbeatSeconds`.
  @visibleForTesting
  Future<bool> sendStationaryHeartbeat({bool force = false}) async {
    if (_disposed || !_shouldCollect || _isNoopTestSingleton) return false;
    await initialize();

    final cfg = config.value;
    final now = _clock().toUtc();
    final lastUpload = lastUploadAtUtc.value;
    if (!force &&
        lastUpload != null &&
        now.difference(lastUpload).inSeconds < cfg.stationaryHeartbeatSeconds) {
      return false;
    }

    final pos = _lastAcceptedPosition ?? await _acquireCurrentOrLastPosition();
    if (pos == null || !_passesNoiseGate(pos)) return false;

    final battery = await _batteryService.readBattery();
    final clock = _activeClock;
    final activityState =
        clock != null ? GpsActivityState.onSite : GpsActivityState.idle;

    final ping = GpsPingRecord(
      accountScope: accountScope,
      recordedAtUtc: now,
      latitude: pos.latitude,
      longitude: pos.longitude,
      accuracyMeters: _accuracyMetersOf(pos),
      speedKmh: 0.0,
      headingDeg: _headingDegOf(pos),
      batteryPct: battery.batteryPct,
      isMoving: false,
      isMocked: pos.isMocked,
      isCharging: battery.isCharging,
      activityState: activityState,
      teamId: _teamId,
      workClockSessionId: clock?.serverId,
      entityType: clock?.entityType,
      entityId: clock?.entityId,
      createdAtUtc: now,
    );

    try {
      final res = await _apiClient.uploadBatch(
        pings: [ping],
        heartbeatOnly: true,
        actorEmail: _actorEmail,
        actorId: _actorId,
      );
      if (res == null) return false;
      if (res.rejectedAllForDisabledPolicy) {
        config.value = GpsTrackingConfig(
          schemaReady: cfg.schemaReady,
          trackingEnabled: false,
          shiftOnly: cfg.shiftOnly,
          movingIntervalSeconds: cfg.movingIntervalSeconds,
          minDistanceMeters: cfg.minDistanceMeters,
          stationaryHeartbeatSeconds: cfg.stationaryHeartbeatSeconds,
          maxAccuracyMeters: cfg.maxAccuracyMeters,
          rawRetentionDays: cfg.rawRetentionDays,
          liveStaleMinutes: cfg.liveStaleMinutes,
          maxBatchSize: cfg.maxBatchSize,
        );
        await _stopCollection();
        status.value = GpsTrackingStatus.disabledByPolicy;
        return false;
      }
      lastUploadAtUtc.value = _clock().toUtc();
      lastActivityState.value = activityState;
      lastError.value = null;
      _updateActiveStatus();
      return true;
    } on GpsUploadRejectedException catch (e) {
      lastError.value = e.message;
      return false;
    }
  }

  /// Flushes queued breadcrumbs for the active technician in batches up to
  /// `config.maxBatchSize`. Deletes local rows ONLY after HTTP `200 OK`.
  Future<int> flushQueue() async {
    if (_disposed || _isFlushing || _isNoopTestSingleton) return 0;
    final scope = accountScope;
    if (scope.isEmpty) return 0;
    // Gene - Dec, 19, 2026: snapshot actor headers so an account switch mid-flush never mixes scopes
    final actorEmail = _actorEmail;
    final actorId = _actorId;

    _isFlushing = true;
    var uploadedTotal = 0;
    try {
      await initialize();
      await _store.pruneExpired(nowUtc: _clock().toUtc());
      final batchSize = config.value.maxBatchSize.clamp(1, 250);

      for (var round = 0; round < 20; round++) {
        if (_disposed || accountScope != scope) break;
        final batch = await _store.peekBatch(
          accountScope: scope,
          limit: batchSize,
        );
        if (batch.isEmpty) break;

        try {
          final res = await _apiClient.uploadBatch(
            pings: batch,
            heartbeatOnly: false,
            actorEmail: actorEmail,
            actorId: actorId,
          );
          if (res == null) {
            break;
          }
          if (res.rejectedAllForDisabledPolicy) {
            await _store.deleteByIds([
              for (final p in batch)
                if (p.id != null) p.id!,
            ]);
            config.value = GpsTrackingConfig(
              schemaReady: config.value.schemaReady,
              trackingEnabled: false,
              shiftOnly: config.value.shiftOnly,
              movingIntervalSeconds: config.value.movingIntervalSeconds,
              minDistanceMeters: config.value.minDistanceMeters,
              stationaryHeartbeatSeconds:
                  config.value.stationaryHeartbeatSeconds,
              maxAccuracyMeters: config.value.maxAccuracyMeters,
              rawRetentionDays: config.value.rawRetentionDays,
              liveStaleMinutes: config.value.liveStaleMinutes,
              maxBatchSize: config.value.maxBatchSize,
            );
            await _stopCollection();
            status.value = GpsTrackingStatus.disabledByPolicy;
            break;
          }

          await _store.deleteByIds([
            for (final p in batch)
              if (p.id != null) p.id!,
          ]);
          uploadedTotal += res.accepted + res.skippedDuplicates;
          lastUploadAtUtc.value = _clock().toUtc();
          lastError.value = null;
        } on GpsUploadRejectedException catch (e) {
          lastError.value = e.message;
          if (e.statusCode == 400) {
            await _store.deleteByIds([
              for (final p in batch)
                if (p.id != null) p.id!,
            ]);
          }
          break;
        }
      }

      await _refreshPendingCount();
    } finally {
      _isFlushing = false;
    }
    return uploadedTotal;
  }

  /// Drains pending GPS pings in a Workmanager background execution without
  /// touching PowerSync.
  static Future<void> flushPendingInBackground({
    SecureStorageService? storage,
    GpsQueueStore? store,
    GpsApiClient? apiClient,
  }) async {
    if (store == null && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final sec = storage ?? SecureStorageService.instance;
    final email =
        (await sec.read(AppConstants.keyLastSyncedUserEmail))?.trim().toLowerCase() ??
            '';
    final rawUid =
        (await sec.read(AppConstants.keyPowerSyncNumericUserId))?.trim() ?? '';
    final actorId = int.tryParse(rawUid) ?? 0;
    if (email.isEmpty && actorId <= 0) return;

    final rawMode = await sec.read(AppConstants.keyAppEnvironmentMode);
    final envMode = AppEnvironmentMode.parse(rawMode);
    final identity = email.isNotEmpty ? email : 'id:$actorId';
    final scope = '${envMode.storageValue}:$identity';

    final queue = store ?? GpsQueueStore();
    final ownsStore = store == null;
    try {
      await queue.initialize();
      await queue.pruneExpired();
      final pending = await queue.countPending(accountScope: scope);
      if (pending <= 0) return;

      final client = apiClient ?? GpsApiClient();
      final cfg = await client.fetchConfig(actorEmail: email, actorId: actorId);
      final batchSize = (cfg?.maxBatchSize ?? 250).clamp(1, 250);

      for (var i = 0; i < 4; i++) {
        final batch = await queue.peekBatch(accountScope: scope, limit: batchSize);
        if (batch.isEmpty) break;
        final res = await client.uploadBatch(
          pings: batch,
          heartbeatOnly: false,
          actorEmail: email,
          actorId: actorId,
        );
        if (res == null) break;
        await queue.deleteByIds([
          for (final p in batch)
            if (p.id != null) p.id!,
        ]);
        // Gene - Dec, 19, 2026: stop draining right away when admin policy disabled tracking
        if (res.rejectedAllForDisabledPolicy) break;
      }
    } catch (_) {
      // Background GPS drain is best-effort and must never fail PowerSync sync.
    } finally {
      if (ownsStore) {
        await queue.close();
      }
    }
  }

  Future<void> _syncPipelineState() async {
    if (_disposed) return;
    if (!config.value.trackingEnabled) {
      await _stopCollection();
      status.value = GpsTrackingStatus.disabledByPolicy;
      return;
    }
    if (!_shouldCollect) {
      await _stopCollection();
      status.value = GpsTrackingStatus.pausedOffDuty;
      return;
    }

    // Gene - Dec, 19, 2026: stop before OS prompts if the prominent disclosure was not accepted yet
    if (_requireDisclosure && !disclosureAccepted.value) {
      await _stopCollection();
      status.value = GpsTrackingStatus.disclosureRequired;
      return;
    }

    if (!_enablePlatformTracking &&
        _positionStreamFactory == null &&
        _locationServiceEnabledChecker == null) {
      _updateActiveStatus();
      return;
    }

    /*
    final permitted = await _checkPermission();
    _hasPermission = permitted;
    if (!permitted) {
      await _stopCollection();
      status.value = GpsTrackingStatus.permissionDenied;
      return;
    }

    _updateActiveStatus();
    _startTimersAndStream();
    */
    final access = await _checkLocationAccess();
    _hasPermission = access == _LocationAccessState.granted;
    if (access == _LocationAccessState.serviceDisabled) {
      await _stopCollection();
      status.value = GpsTrackingStatus.locationDisabled;
      return;
    }
    if (access != _LocationAccessState.granted) {
      await _stopCollection();
      status.value = GpsTrackingStatus.permissionDenied;
      return;
    }

    if (!_enablePlatformTracking && _positionStreamFactory == null) {
      _updateActiveStatus();
      return;
    }

    _updateActiveStatus();
    await _startTimersAndStream();
  }

  void _updateActiveStatus() {
    if (!config.value.trackingEnabled) {
      status.value = GpsTrackingStatus.disabledByPolicy;
      return;
    }
    if (!_shouldCollect) {
      status.value = GpsTrackingStatus.pausedOffDuty;
      return;
    }
    if (_requireDisclosure && !disclosureAccepted.value) {
      status.value = GpsTrackingStatus.disclosureRequired;
      return;
    }
    if (_activeClock != null) {
      status.value = GpsTrackingStatus.trackingOnSite;
      return;
    }
    status.value = _lastAcceptedPosition != null
        ? GpsTrackingStatus.trackingActive
        : GpsTrackingStatus.waitingForFix;
  }

  Future<void> _startTimersAndStream() async {
    final distanceFilter = (config.value.minDistanceMeters ~/ 3).clamp(5, 50);
    final intervalSec = config.value.movingIntervalSeconds.clamp(5, 300);

    final settingsChanged = _activeStreamDistanceFilter != distanceFilter ||
        _activeStreamIntervalSec != intervalSec;
    if (_positionSub != null && settingsChanged) {
      await _positionSub?.cancel();
      _positionSub = null;
      _activeStreamDistanceFilter = null;
      _activeStreamIntervalSec = null;
    }

    // Gene - Dec, 19, 2026: skip starting a new Android location FGS while backgrounded
    final needsForegroundStart =
        !kIsWeb && Platform.isAndroid && _positionStreamFactory == null;
    if (_positionSub == null && (!needsForegroundStart || _isAppForeground)) {
      if (needsForegroundStart) {
        await _notificationPermissionService.requestPermission();
        if (_disposed || !_shouldCollect || !_isAppForeground) return;
      }
      if (_positionSub == null) {
        final settings = _buildLocationSettings();
        final stream = _positionStreamFactory != null
            ? _positionStreamFactory(settings)
            : Geolocator.getPositionStream(locationSettings: settings);
        _activeStreamDistanceFilter = distanceFilter;
        _activeStreamIntervalSec = intervalSec;
        late final StreamSubscription<Position> sub;
        sub = stream.listen(
          (pos) {
            unawaited(handlePosition(pos));
          },
          onError: (Object err) {
            lastError.value = err.toString();
            if (identical(_positionSub, sub)) {
              _positionSub = null;
              _activeStreamDistanceFilter = null;
              _activeStreamIntervalSec = null;
              status.value = GpsTrackingStatus.error;
            }
            unawaited(sub.cancel());
          },
          onDone: () {
            if (identical(_positionSub, sub)) {
              _positionSub = null;
              _activeStreamDistanceFilter = null;
              _activeStreamIntervalSec = null;
            }
          },
        );
        _positionSub = sub;
      }
    }

    _flushTimer ??= Timer.periodic(
      const Duration(seconds: 20),
      (_) => unawaited(flushQueue()),
    );

    final hbSeconds = config.value.stationaryHeartbeatSeconds.clamp(30, 3600);
    if (_heartbeatTimer == null || _activeHeartbeatSeconds != hbSeconds) {
      _heartbeatTimer?.cancel();
      _activeHeartbeatSeconds = hbSeconds;
      _heartbeatTimer = Timer.periodic(
        Duration(seconds: hbSeconds),
        (_) => unawaited(sendStationaryHeartbeat()),
      );
    }
  }

  Future<void> _stopCollection() async {
    await _positionSub?.cancel();
    _positionSub = null;
    _activeStreamDistanceFilter = null;
    _activeStreamIntervalSec = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _activeHeartbeatSeconds = null;
  }

  LocationSettings _buildLocationSettings() {
    final distanceFilter =
        (config.value.minDistanceMeters ~/ 3).clamp(5, 50);
    final intervalSec = config.value.movingIntervalSeconds.clamp(5, 300);

    if (!kIsWeb && Platform.isAndroid) {
      /*
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilter,
        intervalDuration: Duration(seconds: intervalSec),
      );
      */
      // Gene - Dec, 19, 2026: restore ongoing Android foreground notification for on-duty GPS tracking
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: distanceFilter,
        intervalDuration: Duration(seconds: intervalSec),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'SwitchFiber Field Tracking Active',
          notificationText:
              'Live GPS location is active while you are on duty.',
          notificationChannelName: 'Field GPS Tracking',
          setOngoing: true,
        ),
      );
    }

    if (!kIsWeb && Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.otherNavigation,
        distanceFilter: distanceFilter,
        pauseLocationUpdatesAutomatically: false,
        showBackgroundLocationIndicator: true,
        allowBackgroundLocationUpdates: true,
      );
    }

    return LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilter,
    );
  }

  Future<_LocationAccessState> _checkLocationAccess({
    bool requestIfDenied = true,
  }) async {
    if (_locationServiceEnabledChecker != null) {
      final enabled = await _locationServiceEnabledChecker();
      if (!enabled) return _LocationAccessState.serviceDisabled;
    }
    if (_permissionChecker != null) {
      return (await _permissionChecker())
          ? _LocationAccessState.granted
          : _LocationAccessState.denied;
    }
    if (!_enablePlatformTracking) {
      return _hasPermission
          ? _LocationAccessState.granted
          : _LocationAccessState.denied;
    }
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return _LocationAccessState.serviceDisabled;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied && requestIfDenied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.whileInUse ||
          perm == LocationPermission.always) {
        return _LocationAccessState.granted;
      }
      if (perm == LocationPermission.deniedForever) {
        return _LocationAccessState.deniedForever;
      }
      return _LocationAccessState.denied;
    } catch (_) {
      return _LocationAccessState.denied;
    }
  }

  Future<bool> _checkPermission() async =>
      (await _checkLocationAccess()) == _LocationAccessState.granted;

  Future<Position?> _acquireCurrentOrLastPosition() async {
    if (_currentPositionGetter != null) {
      return _currentPositionGetter();
    }
    if (!_enablePlatformTracking) return _lastAcceptedPosition;
    try {
      final permitted = await _checkPermission();
      if (!permitted) return null;
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 5),
        ),
      );
    } catch (_) {
      try {
        return await Geolocator.getLastKnownPosition();
      } catch (_) {
        return _lastAcceptedPosition;
      }
    }
  }

  bool _passesNoiseGate(Position pos) {
    if (!pos.latitude.isFinite || !pos.longitude.isFinite) return false;
    if (pos.latitude < -90 || pos.latitude > 90) return false;
    if (pos.longitude < -180 || pos.longitude > 180) return false;
    if (pos.latitude.abs() < 0.0001 && pos.longitude.abs() < 0.0001) {
      return false;
    }
    if (pos.accuracy.isFinite &&
        pos.accuracy > config.value.maxAccuracyMeters.toDouble()) {
      return false;
    }
    return true;
  }

  int? _accuracyMetersOf(Position pos) {
    if (!pos.accuracy.isFinite || pos.accuracy < 0) return null;
    return pos.accuracy.round().clamp(0, 5000);
  }

  double _speedKmhOf(Position pos) {
    if (!pos.speed.isFinite || pos.speed < 0) return 0.0;
    final kmh = (pos.speed * 3.6).clamp(0.0, 350.0).toDouble();
    return double.parse(kmh.toStringAsFixed(1));
  }

  int? _headingDegOf(Position pos) {
    if (!pos.heading.isFinite || pos.heading < 0) return null;
    var deg = pos.heading.round() % 360;
    if (deg < 0) deg += 360;
    return deg;
  }

  int _headingDeltaDeg(Position? prevPos, int? currentHeading) {
    if (prevPos == null || currentHeading == null) return 0;
    final prevHeading = _headingDegOf(prevPos);
    if (prevHeading == null) return 0;
    final diff = (currentHeading - prevHeading).abs() % 360;
    return diff > 180 ? 360 - diff : diff;
  }

  Future<int> _refreshPendingCount() async {
    try {
      final scope = accountScope;
      final count = scope.isEmpty ? 0 : await _store.countPending(accountScope: scope);
      if (!_disposed) {
        pendingCount.value = count;
      }
      return count;
    } catch (_) {
      return pendingCount.value;
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _stopCollection();
    await _store.close();
  }
}
