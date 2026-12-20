import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
// Gene - Dec, 19, 2026: replace geolocator with tracelet for background technician tracking
// import 'package:geolocator/geolocator.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:tracelet/tracelet.dart' as tl;

import '../../../core/constants/app_constants.dart';
import '../../../core/database/models/work_clock_session.dart';
import '../../../core/network/api_client.dart';
import '../../../core/services/location_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/utils/app_environment.dart';
import '../../auth/services/auth_service.dart';
import '../models/gps_models.dart';
import '../storage/gps_queue_store.dart';
// Gene - Dec, 19, 2026: request Android 13+ notification permission before starting FGS tracking
import 'android_notification_permission_service.dart';
import 'device_battery_service.dart';
import 'gps_api_client.dart';

/// Stream sampling settings passed to test stream factories.
class GpsStreamSettings {
  final int distanceFilterMeters;
  final int intervalSeconds;

  const GpsStreamSettings({
    required this.distanceFilterMeters,
    required this.intervalSeconds,
  });
}

// Gene - Dec, 19, 2026: app-owned circular geofence transition snapshot
class GpsGeofenceTransition {
  final String identifier;
  final String action;
  final double latitude;
  final double longitude;
  final DateTime occurredAtUtc;
  final Map<String, Object?> extras;

  const GpsGeofenceTransition({
    required this.identifier,
    required this.action,
    required this.latitude,
    required this.longitude,
    required this.occurredAtUtc,
    this.extras = const <String, Object?>{},
  });
}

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
  // Gene - Dec, 19, 2026: decouple stream/position hooks from geolocator types
  /*
  final Stream<Position> Function(LocationSettings settings)?
      _positionStreamFactory;
  final Future<Position?> Function()? _currentPositionGetter;
  */
  final Stream<GeoPosition> Function(GpsStreamSettings settings)?
      _positionStreamFactory;
  final Future<GeoPosition?> Function()? _currentPositionGetter;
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
  // Gene - Dec, 19, 2026: surface aggressive OEM battery warning and latest circular geofence transition
  final oemBatteryWarning = signal<String?>(null);
  final lastGeofenceEvent = signal<GpsGeofenceTransition?>(null);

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
  bool _traceletReady = false;
  // Gene - Dec, 20, 2026: single-flight ready guard so getProviderState runs after Tracelet.ready
  Future<void>? _traceletReadyFuture;
  bool _traceletRunning = false;
  bool _attemptedBackgroundEscalation = false;

  // Adaptive sampling state
  StreamSubscription<GeoPosition>? _positionSub;
  StreamSubscription<tl.Location>? _traceletLocationSub;
  StreamSubscription<tl.HeartbeatEvent>? _traceletHeartbeatSub;
  StreamSubscription<tl.ProviderChangeEvent>? _traceletProviderSub;
  StreamSubscription<tl.Location>? _traceletMotionSub;
  StreamSubscription<tl.GeofenceEvent>? _traceletGeofenceSub;
  int? _activeStreamDistanceFilter;
  int? _activeStreamIntervalSec;
  int? _activeStreamHeartbeatSec;
  int? _activeStreamMaxAccuracy;
  Timer? _flushTimer;
  Timer? _heartbeatTimer;
  int? _activeHeartbeatSeconds;
  GeoPosition? _lastAcceptedPosition;
  GeoPosition? _lastRecordedPosition;
  DateTime? _lastRecordedAtUtc;

  GpsTrackingService._internal({
    GpsQueueStore? store,
    GpsApiClient? apiClient,
    DeviceBatteryService? batteryService,
    SecureStorageService? storage,
    AndroidNotificationPermissionService? notificationPermissionService,
    Stream<GeoPosition> Function(GpsStreamSettings settings)?
        positionStreamFactory,
    Future<GeoPosition?> Function()? currentPositionGetter,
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
    Stream<GeoPosition> Function(GpsStreamSettings settings)?
        positionStreamFactory,
    Future<GeoPosition?> Function()? currentPositionGetter,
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
    // Gene - Dec, 20, 2026: let LocationService initialize Tracelet before querying provider state
    if (!_isNoopTestSingleton && _enablePlatformTracking) {
      LocationService.instance.ensureReady = ensureTraceletReady;
    }
    _initialized = true;
  }

  Future<void> ensureTraceletReady() {
    if (_disposed || _isNoopTestSingleton || !_enablePlatformTracking) {
      return Future<void>.value();
    }
    if (_traceletReady) return Future<void>.value();
    final existing = _traceletReadyFuture;
    if (existing != null) return existing;
    final future = () async {
      try {
        _attachTraceletListeners();
        final cfg = config.value;
        final distanceFilter = (cfg.minDistanceMeters ~/ 3).clamp(5, 50);
        final intervalSec = cfg.movingIntervalSeconds.clamp(5, 300);
        final hbSeconds = cfg.stationaryHeartbeatSeconds.clamp(30, 3600);
        final maxAccuracy = cfg.maxAccuracyMeters;
        await tl.Tracelet.ready(_buildTraceletConfig());
        _traceletReady = true;
        _activeStreamDistanceFilter = distanceFilter;
        _activeStreamIntervalSec = intervalSec;
        _activeStreamHeartbeatSec = hbSeconds;
        _activeStreamMaxAccuracy = maxAccuracy;
      } finally {
        _traceletReadyFuture = null;
      }
    }();
    _traceletReadyFuture = future;
    return future;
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
      await _requestAndroidNotificationPermission();
    }
    await _syncPipelineState();
  }

  Future<void> _requestAndroidNotificationPermission() async {
    if (_positionStreamFactory == null && _enablePlatformTracking) {
      try {
        await tl.Tracelet.requestNotificationAuthorization();
        return;
      } catch (_) {}
    }
    await _notificationPermissionService.requestPermission();
  }

  // Gene - Dec, 19, 2026: track foreground lifecycle so Android 14+ never starts a location FGS in background
  void setAppForeground(bool isForeground) {
    _isAppForeground = isForeground;
  }

  /*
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
  */
  // Gene - Dec, 19, 2026: open OS location and app settings through tracelet
  Future<bool> openLocationSettings() async {
    try {
      return await tl.Tracelet.openLocationSettings();
    } catch (_) {
      return false;
    }
  }

  Future<bool> openAppSettings() async {
    try {
      return await tl.Tracelet.openAppSettings();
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
      try {
        await _storage.delete(AppConstants.keyGpsContextSnapshot);
      } catch (_) {}
      status.value = GpsTrackingStatus.pausedOffDuty;
      return;
    }

    if (scopeChanged) {
      await refreshConfig();
    }
    await _persistContextSnapshot();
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
      await _persistContextSnapshot();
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
    await _persistContextSnapshot();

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
    unawaited(refreshOemBatteryHealth());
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
    try {
      await _storage.delete(AppConstants.keyGpsContextSnapshot);
    } catch (_) {}
    _actorEmail = '';
    _actorId = 0;
    _teamId = null;
    _activeClock = null;
    _attemptedBackgroundEscalation = false;
    _lastAcceptedPosition = null;
    _lastRecordedPosition = null;
    _lastRecordedAtUtc = null;
    oemBatteryWarning.value = null;
    lastGeofenceEvent.value = null;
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
  Future<bool> handlePosition(GeoPosition pos) async {
    if (_disposed || !_shouldCollect || _isNoopTestSingleton) return false;
    await initialize();

    if (!_passesNoiseGate(pos)) {
      return false;
    }

    _lastAcceptedPosition = pos;
    LocationService.instance.recordExternalPosition(pos);
    final now = _clock().toUtc();
    final cfg = config.value;
    final speedKmh = _speedKmhOf(pos);
    final headingDeg = _headingDegOf(pos);

    final prevPos = _lastRecordedPosition;
    final prevAt = _lastRecordedAtUtc;
    final elapsedSec =
        prevAt == null ? cfg.movingIntervalSeconds : now.difference(prevAt).inSeconds;
    // Gene - Dec, 19, 2026: compute distance with tracelet GeoUtils.haversine instead of geolocator
    /*
    final distMeters = prevPos == null
        ? cfg.minDistanceMeters.toDouble()
        : Geolocator.distanceBetween(
            prevPos.latitude,
            prevPos.longitude,
            pos.latitude,
            pos.longitude,
          );
    */
    final distMeters = prevPos == null
        ? cfg.minDistanceMeters.toDouble()
        : tl.GeoUtils.haversine(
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

  // Gene - Dec, 19, 2026: save lightweight team and clock metadata for headless tracelet events
  Future<void> _persistContextSnapshot() async {
    if (_isNoopTestSingleton || !_hasActor) return;
    final clock = _activeClock;
    final snapshot = <String, Object?>{
      if (_teamId != null && _teamId! > 0) 'teamId': _teamId,
      if (clock?.serverId != null && clock!.serverId! > 0)
        'workClockSessionId': clock.serverId,
      if (clock?.entityType != null) 'entityType': clock!.entityType,
      if (clock?.entityId != null && clock!.entityId > 0)
        'entityId': clock.entityId,
      'maxAccuracyMeters': config.value.maxAccuracyMeters,
      'hasActiveClock': clock != null,
    };
    try {
      await _storage.write(
        AppConstants.keyGpsContextSnapshot,
        jsonEncode(snapshot),
      );
    } catch (_) {}
  }

  // Gene - Dec, 19, 2026: handle tracelet headless location and heartbeat events when UI isolate is absent
  static Future<bool> handleHeadlessEvent(
    tl.HeadlessEvent event, {
    SecureStorageService? storage,
    GpsQueueStore? store,
    GpsApiClient? apiClient,
    Future<void> Function()? stopNativeTracker,
    bool restoreApiEnvironment = true,
  }) async {
    final sec = storage ?? SecureStorageService.instance;
    final email =
        (await sec.read(AppConstants.keyLastSyncedUserEmail))?.trim().toLowerCase() ??
            '';
    final rawUid =
        (await sec.read(AppConstants.keyPowerSyncNumericUserId))?.trim() ?? '';
    final actorId = int.tryParse(rawUid) ?? 0;
    final hasActor = email.isNotEmpty || actorId > 0;

    final onDutyRaw = (await sec.read(AppConstants.keyGpsTrackingOnDuty))?.trim();
    final onDuty = onDutyRaw != 'false' && onDutyRaw != '0';

    int? teamId;
    int? workClockSessionId;
    String? entityType;
    int? entityId;
    var maxAccuracyMeters = GpsTrackingConfig.defaults.maxAccuracyMeters;
    var hasActiveClock = false;
    try {
      final rawSnapshot = await sec.read(AppConstants.keyGpsContextSnapshot);
      if (rawSnapshot != null && rawSnapshot.trim().isNotEmpty) {
        final decoded = jsonDecode(rawSnapshot);
        if (decoded is Map) {
          final rawTeam = decoded['teamId'];
          final parsedTeam = rawTeam is num
              ? rawTeam.toInt()
              : int.tryParse('${rawTeam ?? ''}');
          if (parsedTeam != null && parsedTeam > 0) teamId = parsedTeam;

          final rawClockId = decoded['workClockSessionId'];
          final parsedClockId = rawClockId is num
              ? rawClockId.toInt()
              : int.tryParse('${rawClockId ?? ''}');
          if (parsedClockId != null && parsedClockId > 0) {
            workClockSessionId = parsedClockId;
          }

          final rawEntityType = decoded['entityType']?.toString().trim();
          if (rawEntityType != null && rawEntityType.isNotEmpty) {
            entityType = rawEntityType;
          }

          final rawEntityId = decoded['entityId'];
          final parsedEntityId = rawEntityId is num
              ? rawEntityId.toInt()
              : int.tryParse('${rawEntityId ?? ''}');
          if (parsedEntityId != null && parsedEntityId > 0) {
            entityId = parsedEntityId;
          }

          final rawMaxAcc = decoded['maxAccuracyMeters'];
          final parsedMaxAcc = rawMaxAcc is num
              ? rawMaxAcc.toInt()
              : int.tryParse('${rawMaxAcc ?? ''}');
          if (parsedMaxAcc != null && parsedMaxAcc >= 10) {
            maxAccuracyMeters = parsedMaxAcc.clamp(10, 5000);
          }

          hasActiveClock = decoded['hasActiveClock'] == true;
        }
      }
    } catch (_) {}

    final shouldTrack = onDuty || hasActiveClock;
    if (!hasActor || !shouldTrack) {
      if (stopNativeTracker != null) {
        await stopNativeTracker();
      } else {
        try {
          await tl.Tracelet.stop();
        } catch (_) {}
      }
      return false;
    }

    // Gene - Dec, 19, 2026: handle location, heartbeat, and circular geofence headless events
    if (event.name != 'location' &&
        event.name != 'heartbeat' &&
        event.name != 'geofence') {
      return false;
    }

    tl.Location loc;
    tl.GeofenceAction? geofenceAction;
    try {
      if (event.name == 'geofence') {
        final geoEvent = tl.GeofenceEvent.fromMap(event.event);
        geofenceAction = geoEvent.action;
        loc = geoEvent.location;
        final extraType = geoEvent.extras['entityType']?.toString().trim();
        if (extraType != null && extraType.isNotEmpty) {
          entityType = extraType;
        }
        final rawExtraId = geoEvent.extras['entityId'];
        final parsedExtraId = rawExtraId is num
            ? rawExtraId.toInt()
            : int.tryParse('${rawExtraId ?? ''}');
        if (parsedExtraId != null && parsedExtraId > 0) {
          entityId = parsedExtraId;
        }
      } else if (event.name == 'heartbeat' && event.event['location'] is Map) {
        loc = tl.HeartbeatEvent.fromMap(event.event).location;
      } else {
        loc = tl.Location.fromMap(event.event);
      }
    } catch (_) {
      return false;
    }

    final pos = GeoPosition.fromTraceletLocation(loc);
    if (!_passesNoiseGatePos(pos, maxAccuracyMeters: maxAccuracyMeters)) {
      return false;
    }

    final rawMode = await sec.read(AppConstants.keyAppEnvironmentMode);
    final envMode = AppEnvironmentMode.parse(rawMode);
    final identity = email.isNotEmpty ? email : 'id:$actorId';
    final scope = '${envMode.storageValue}:$identity';

    final speedKmh = _speedKmhOfPos(pos);
    final isMoving = geofenceAction != null
        ? geofenceAction == tl.GeofenceAction.exit
        : (loc.isMoving || speedKmh >= 3.0);
    final activityState = geofenceAction != null
        ? (geofenceAction == tl.GeofenceAction.exit
            ? GpsActivityState.moving
            : GpsActivityState.onSite)
        : (isMoving
            ? GpsActivityState.moving
            : (hasActiveClock ? GpsActivityState.onSite : GpsActivityState.idle));
    final batteryPct = loc.battery.level >= 0
        ? (loc.battery.level * 100).round().clamp(0, 100)
        : null;
    final now = DateTime.now().toUtc();

    final ping = GpsPingRecord(
      accountScope: scope,
      recordedAtUtc: pos.timestamp,
      latitude: pos.latitude,
      longitude: pos.longitude,
      accuracyMeters: _accuracyMetersOfPos(pos),
      speedKmh: speedKmh,
      headingDeg: _headingDegOfPos(pos),
      batteryPct: batteryPct,
      isMoving: isMoving,
      isMocked: pos.isMocked,
      isCharging: loc.battery.isCharging,
      activityState: activityState,
      teamId: teamId,
      workClockSessionId: workClockSessionId,
      entityType: entityType,
      entityId: entityId,
      createdAtUtc: now,
    );

    final queue = store ?? GpsQueueStore();
    final ownsStore = store == null;
    try {
      await queue.initialize();
      await queue.enqueue(ping);

      if (restoreApiEnvironment) {
        try {
          await AppEnvironment.instance.restoreMode(storage: sec);
          await AppEnvironment.instance.refreshFromStorage(storage: sec);
          ApiClient.instance.setBaseUrl(
            AppEnvironment.instance.activeApiUrl,
            notifyEnvironment: false,
          );
          final authService = AuthService(storage: sec);
          ApiClient.instance.onRefreshToken = ({bool force = false}) async {
            final refreshed = await authService.refreshSessionIfExpiringSoon(
              force: force,
            );
            return refreshed != null &&
                refreshed.sessionToken.trim().isNotEmpty;
          };
        } catch (_) {}
      }

      await flushPendingInBackground(
        storage: sec,
        store: queue,
        apiClient: apiClient,
      );
      return true;
    } catch (_) {
      return false;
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
    final cfg = config.value;
    final distanceFilter = (cfg.minDistanceMeters ~/ 3).clamp(5, 50);
    final intervalSec = cfg.movingIntervalSeconds.clamp(5, 300);
    final hbSeconds = cfg.stationaryHeartbeatSeconds.clamp(30, 3600);
    final maxAccuracy = cfg.maxAccuracyMeters;

    final settingsChanged = _activeStreamDistanceFilter != distanceFilter ||
        _activeStreamIntervalSec != intervalSec ||
        _activeStreamHeartbeatSec != hbSeconds ||
        _activeStreamMaxAccuracy != maxAccuracy;

    if (_positionStreamFactory != null) {
      if (_positionSub != null && settingsChanged) {
        await _positionSub?.cancel();
        _positionSub = null;
        _activeStreamDistanceFilter = null;
        _activeStreamIntervalSec = null;
        _activeStreamHeartbeatSec = null;
        _activeStreamMaxAccuracy = null;
      }
      if (_positionSub == null) {
        final settings = GpsStreamSettings(
          distanceFilterMeters: distanceFilter,
          intervalSeconds: intervalSec,
        );
        final stream = _positionStreamFactory(settings);
        _activeStreamDistanceFilter = distanceFilter;
        _activeStreamIntervalSec = intervalSec;
        _activeStreamHeartbeatSec = hbSeconds;
        _activeStreamMaxAccuracy = maxAccuracy;
        late final StreamSubscription<GeoPosition> sub;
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
              _activeStreamHeartbeatSec = null;
              _activeStreamMaxAccuracy = null;
              status.value = GpsTrackingStatus.error;
            }
            unawaited(sub.cancel());
          },
          onDone: () {
            if (identical(_positionSub, sub)) {
              _positionSub = null;
              _activeStreamDistanceFilter = null;
              _activeStreamIntervalSec = null;
              _activeStreamHeartbeatSec = null;
              _activeStreamMaxAccuracy = null;
            }
          },
        );
        _positionSub = sub;
      }
    } else if (_enablePlatformTracking) {
      // Gene - Dec, 19, 2026: skip cold-starting a new Android location FGS while backgrounded
      final needsForegroundStart =
          !kIsWeb && Platform.isAndroid && !_traceletRunning;
      if (!needsForegroundStart || _isAppForeground) {
        if (needsForegroundStart) {
          await _requestAndroidNotificationPermission();
          if (_disposed || !_shouldCollect || !_isAppForeground) return;
        }
        try {
          /*
          _attachTraceletListeners();
          final traceletCfg = _buildTraceletConfig();
          if (!_traceletReady) {
            await tl.Tracelet.ready(traceletCfg);
            _traceletReady = true;
            _activeStreamDistanceFilter = distanceFilter;
            _activeStreamIntervalSec = intervalSec;
            _activeStreamHeartbeatSec = hbSeconds;
            _activeStreamMaxAccuracy = maxAccuracy;
          } else if (settingsChanged) {
          */
          // Gene - Dec, 20, 2026: reuse shared ensureTraceletReady guard before start/setConfig
          _attachTraceletListeners();
          final traceletCfg = _buildTraceletConfig();
          if (!_traceletReady) {
            await ensureTraceletReady();
          } else if (settingsChanged) {
            await tl.Tracelet.setConfig(traceletCfg);
            _activeStreamDistanceFilter = distanceFilter;
            _activeStreamIntervalSec = intervalSec;
            _activeStreamHeartbeatSec = hbSeconds;
            _activeStreamMaxAccuracy = maxAccuracy;
          }
          if (!_traceletRunning) {
            await tl.Tracelet.start();
            _traceletRunning = true;
          }
          unawaited(refreshOemBatteryHealth());
        } catch (err) {
          lastError.value = err.toString();
          status.value = GpsTrackingStatus.error;
          return;
        }
      }
    }

    _flushTimer ??= Timer.periodic(
      const Duration(seconds: 20),
      (_) => unawaited(flushQueue()),
    );

    if (_heartbeatTimer == null || _activeHeartbeatSeconds != hbSeconds) {
      _heartbeatTimer?.cancel();
      _activeHeartbeatSeconds = hbSeconds;
      _heartbeatTimer = Timer.periodic(
        Duration(seconds: hbSeconds),
        (_) => unawaited(sendStationaryHeartbeat()),
      );
    }
  }

  void _attachTraceletListeners() {
    _traceletLocationSub ??= tl.Tracelet.onLocation((loc) {
      unawaited(handlePosition(GeoPosition.fromTraceletLocation(loc)));
    });
    _traceletHeartbeatSub ??= tl.Tracelet.onHeartbeat((event) {
      final pos = GeoPosition.fromTraceletLocation(event.location);
      if (_passesNoiseGate(pos)) {
        _lastAcceptedPosition = pos;
        LocationService.instance.recordExternalPosition(pos);
      }
      unawaited(sendStationaryHeartbeat());
    });
    _traceletProviderSub ??= tl.Tracelet.onProviderChange((event) {
      if (!event.enabled) {
        status.value = GpsTrackingStatus.locationDisabled;
      } else if (_shouldCollect) {
        unawaited(_syncPipelineState());
      }
    });
    // Gene - Dec, 19, 2026: track motion and circular geofence enter/exit/dwell events
    _traceletMotionSub ??= tl.Tracelet.onMotionChange((loc) {
      lastActivityState.value = loc.isMoving
          ? GpsActivityState.moving
          : (_activeClock != null
              ? GpsActivityState.onSite
              : GpsActivityState.idle);
      unawaited(handlePosition(GeoPosition.fromTraceletLocation(loc)));
    });
    _traceletGeofenceSub ??= tl.Tracelet.onGeofence((event) {
      final c = event.location.coords;
      lastGeofenceEvent.value = GpsGeofenceTransition(
        identifier: event.identifier,
        action: event.action.name,
        latitude: c.latitude,
        longitude: c.longitude,
        occurredAtUtc:
            DateTime.tryParse(event.location.timestamp)?.toUtc() ??
                _clock().toUtc(),
        extras: event.extras,
      );
      unawaited(handlePosition(GeoPosition.fromTraceletLocation(event.location)));
    });
  }

  /// Registers a circular geofence around a job site, warehouse, or LCP/NAP.
  Future<bool> addCircularGeofence({
    required String identifier,
    required double latitude,
    required double longitude,
    double radiusMeters = 150.0,
    bool notifyOnEntry = true,
    bool notifyOnExit = true,
    bool notifyOnDwell = true,
    int loiteringDelayMs = 60000,
    Map<String, Object?> extras = const <String, Object?>{},
  }) async {
    if (_disposed || _isNoopTestSingleton || !_enablePlatformTracking) {
      return false;
    }
    try {
      return await tl.Tracelet.addGeofence(
        tl.Geofence(
          identifier: identifier,
          latitude: latitude,
          longitude: longitude,
          radius: radiusMeters,
          notifyOnEntry: notifyOnEntry,
          notifyOnExit: notifyOnExit,
          notifyOnDwell: notifyOnDwell,
          loiteringDelay: loiteringDelayMs,
          extras: extras,
        ),
      );
    } catch (_) {
      return false;
    }
  }

  /// Removes a single circular geofence by identifier.
  Future<bool> removeCircularGeofence(String identifier) async {
    if (_disposed || _isNoopTestSingleton || !_enablePlatformTracking) {
      return false;
    }
    try {
      return await tl.Tracelet.removeGeofence(identifier);
    } catch (_) {
      return false;
    }
  }

  /// Removes all registered circular geofences.
  Future<bool> clearCircularGeofences() async {
    if (_disposed || _isNoopTestSingleton || !_enablePlatformTracking) {
      return false;
    }
    try {
      return await tl.Tracelet.removeGeofences();
    } catch (_) {
      return false;
    }
  }

  // Gene - Dec, 19, 2026: check OEM battery killer health on Android so Settings can guide whitelisting
  Future<void> refreshOemBatteryHealth({
    Future<Map<String, Object?>> Function()? settingsHealthLoader,
    Future<bool> Function()? batteryOptExemptLoader,
  }) async {
    if (_disposed) return;
    if (settingsHealthLoader == null &&
        (_isNoopTestSingleton || kIsWeb || !Platform.isAndroid)) {
      return;
    }
    try {
      final health =
          await (settingsHealthLoader ?? tl.Tracelet.getSettingsHealth)();
      final exempt = await (batteryOptExemptLoader ??
          tl.Tracelet.isIgnoringBatteryOptimizations)();
      final isAggressive = health['isAggressiveOem'] == true;
      final manufacturer = (health['manufacturer'] ?? '').toString().trim();
      if (isAggressive && !exempt) {
        final label = manufacturer.isNotEmpty ? manufacturer : 'Device';
        oemBatteryWarning.value =
            '$label battery saver may stop background GPS · Tap to whitelist';
      } else {
        oemBatteryWarning.value = null;
      }
    } catch (_) {}
  }

  /// Opens the OEM power-manager screen, falling back to Android battery settings.
  Future<bool> openOemPowerManager() async {
    try {
      final opened = await tl.Tracelet.showPowerManager();
      if (opened) return true;
      return await tl.Tracelet.openBatterySettings();
    } catch (_) {
      return false;
    }
  }

  Future<void> _stopCollection() async {
    await _positionSub?.cancel();
    _positionSub = null;
    await _traceletLocationSub?.cancel();
    _traceletLocationSub = null;
    await _traceletHeartbeatSub?.cancel();
    _traceletHeartbeatSub = null;
    await _traceletProviderSub?.cancel();
    _traceletProviderSub = null;
    await _traceletMotionSub?.cancel();
    _traceletMotionSub = null;
    await _traceletGeofenceSub?.cancel();
    _traceletGeofenceSub = null;
    _activeStreamDistanceFilter = null;
    _activeStreamIntervalSec = null;
    _activeStreamHeartbeatSec = null;
    _activeStreamMaxAccuracy = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _activeHeartbeatSeconds = null;
    if (_traceletRunning || _traceletReady) {
      try {
        await tl.Tracelet.stop();
      } catch (_) {}
      _traceletRunning = false;
    }
  }

  /*
  LocationSettings _buildLocationSettings() {
    final distanceFilter =
        (config.value.minDistanceMeters ~/ 3).clamp(5, 50);
    final intervalSec = config.value.movingIntervalSeconds.clamp(5, 300);

    if (!kIsWeb && Platform.isAndroid) {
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
  */
  // Gene - Dec, 19, 2026: configure tracelet with server policy, Android FGS notification, and iOS background session
  /*
  tl.Config _buildTraceletConfig() {
    final cfg = config.value;
    final distanceFilter = (cfg.minDistanceMeters ~/ 3).clamp(5, 50);
    final intervalSec = cfg.movingIntervalSeconds.clamp(5, 300);
    final hbSec = cfg.stationaryHeartbeatSeconds.clamp(30, 3600);
    return tl.Config(
      geo: tl.GeoConfig(
        desiredAccuracy: tl.DesiredAccuracy.high,
        distanceFilter: distanceFilter.toDouble(),
        locationTimeout: 15,
        filter: tl.LocationFilter(
          trackingAccuracyThreshold: cfg.maxAccuracyMeters,
          useKalmanFilter: true,
        ),
      ),
      app: tl.AppConfig(
        stopOnTerminate: false,
        startOnBoot: true,
        heartbeatInterval: hbSec,
      ),
      android: tl.AndroidConfig(
        locationUpdateInterval: intervalSec * 1000,
        fastestLocationUpdateInterval: (intervalSec ~/ 2).clamp(5, 150) * 1000,
        releaseWakelockWhenStationary: true,
        foregroundService: const tl.ForegroundServiceConfig(
          enabled: true,
          channelId: 'switchfiber_gps_tracking',
          channelName: 'Field GPS Tracking',
          notificationTitle: 'SwitchFiber Field Tracking Active',
          notificationText:
              'Live GPS location is active while you are on duty.',
          notificationOngoing: true,
          notificationOnlyAlertOnce: true,
        ),
      ),
      ios: const tl.IosConfig(
        activityType: tl.LocationActivityType.otherNavigation,
        pausesLocationUpdatesAutomatically: false,
        showsBackgroundLocationIndicator: true,
        locationAuthorizationRequest: tl.LocationAuthorizationRequest.always,
        preventSuspend: false,
        useBackgroundActivitySession: true,
      ),
      http: const tl.HttpConfig(autoSync: false),
      persistence: const tl.PersistenceConfig(persistMode: tl.PersistMode.none),
      logger: const tl.LoggerConfig(debug: false, logLevel: tl.LogLevel.off),
    );
  }
  */
  // Gene - Dec, 19, 2026: base config on balanced() profile with field-shift tuning and minimal permissions
  tl.Config _buildTraceletConfig() {
    final cfg = config.value;
    final distanceFilter = (cfg.minDistanceMeters ~/ 3).clamp(5, 50);
    final intervalSec = cfg.movingIntervalSeconds.clamp(5, 300);
    final hbSec = cfg.stationaryHeartbeatSeconds.clamp(30, 3600);
    final base = tl.Config.balanced();
    return base.copyWith(
      geo: base.geo.copyWith(
        // Street-level dispatch accuracy while respecting a ~2%/hr shift battery target.
        desiredAccuracy: tl.DesiredAccuracy.high,
        distanceFilter: distanceFilter.toDouble(),
        stationaryRadius: 50.0,
        locationTimeout: 15,
        batteryBudgetPerHour: 2.0,
        resolveAddress: false,
        filter: tl.LocationFilter(
          trackingAccuracyThreshold: cfg.maxAccuracyMeters,
          // Cap implied jumps around ~162 km/h for urban/suburban vans and motorcycles.
          maxImpliedSpeed: 45,
          // Flag mock GPS in payloads (isMocked) for audit rather than dropping fixes.
          rejectMockLocations: false,
          mockDetectionLevel: tl.MockDetectionLevel.basic.index,
          useKalmanFilter: true,
        ),
      ),
      app: tl.AppConfig(
        // Keep tracking after swipe-away and reboot while technician stays On Duty.
        stopOnTerminate: false,
        startOnBoot: true,
        heartbeatInterval: hbSec,
      ),
      // Disable OS activity recognition so ACTIVITY_RECOGNITION and NSMotion stay unused.
      motion: const tl.MotionConfig(
        disableMotionActivityUpdates: true,
        stopTimeout: 5,
      ),
      // Circular site/warehouse/NAP geofences using balanced power checks.
      geofence: const tl.GeofenceConfig(
        geofenceInitialTriggerEntry: true,
        geofenceProximityRadius: 1000,
        geofenceModeHighAccuracy: false,
      ),
      android: tl.AndroidConfig(
        locationUpdateInterval: intervalSec * 1000,
        fastestLocationUpdateInterval: (intervalSec ~/ 2).clamp(5, 150) * 1000,
        releaseWakelockWhenStationary: true,
        foregroundService: const tl.ForegroundServiceConfig(
          enabled: true,
          channelId: 'switchfiber_gps_tracking',
          channelName: 'Field GPS Tracking',
          notificationTitle: 'SF Tech Tracking Active',
          notificationText:
              'Live GPS location is active while you are on duty.',
          notificationOngoing: true,
          notificationOnlyAlertOnce: true,
          showNotificationOnPauseOnly: false,
        ),
      ),
      ios: const tl.IosConfig(
        activityType: tl.LocationActivityType.otherNavigation,
        pausesLocationUpdatesAutomatically: false,
        // Use the blue status indicator / Dynamic Island instead of a Live Activity widget.
        showsBackgroundLocationIndicator: true,
        locationAuthorizationRequest: tl.LocationAuthorizationRequest.always,
        preventSuspend: false,
        useBackgroundActivitySession: true,
      ),
      // Sync stays on SwitchReadApi via GpsQueueStore + GpsApiClient.
      http: const tl.HttpConfig(autoSync: false),
      persistence: const tl.PersistenceConfig(persistMode: tl.PersistMode.none),
      logger: tl.LoggerConfig(
        debug: kDebugMode,
        logLevel: kDebugMode ? tl.LogLevel.info : tl.LogLevel.off,
      ),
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
    /*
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
    */
    // Gene - Dec, 19, 2026: check GPS provider and escalate whenInUse to always once per session via tracelet
    try {
      // Gene - Dec, 20, 2026: call Tracelet.ready before getProviderState so Android doesn't report Location Off
      await ensureTraceletReady();
      final provider = await tl.Tracelet.getProviderState();
      if (!provider.enabled) return _LocationAccessState.serviceDisabled;
      var auth = await tl.Tracelet.getLocationAuthorization();
      if ((auth == tl.AuthorizationStatus.notDetermined ||
              auth == tl.AuthorizationStatus.denied) &&
          requestIfDenied) {
        auth = await tl.Tracelet.requestLocationAuthorization();
      }
      if (auth == tl.AuthorizationStatus.whenInUse &&
          requestIfDenied &&
          !_attemptedBackgroundEscalation &&
          _isAppForeground) {
        _attemptedBackgroundEscalation = true;
        auth = await tl.Tracelet.requestLocationAuthorization();
      }
      if (auth == tl.AuthorizationStatus.always ||
          auth == tl.AuthorizationStatus.whenInUse) {
        return _LocationAccessState.granted;
      }
      if (auth == tl.AuthorizationStatus.deniedForever) {
        return _LocationAccessState.deniedForever;
      }
      return _LocationAccessState.denied;
    } catch (_) {
      return _LocationAccessState.denied;
    }
  }

  Future<bool> _checkPermission() async =>
      (await _checkLocationAccess()) == _LocationAccessState.granted;

  Future<GeoPosition?> _acquireCurrentOrLastPosition() async {
    if (_currentPositionGetter != null) {
      return _currentPositionGetter();
    }
    if (!_enablePlatformTracking) return _lastAcceptedPosition;
    /*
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
    */
    try {
      final permitted = await _checkPermission();
      if (!permitted) return null;
      final loc = await tl.Tracelet.getCurrentPosition(
        desiredAccuracy: tl.DesiredAccuracy.high,
        timeout: 5,
        persist: false,
      );
      return GeoPosition.fromTraceletLocation(loc);
    } catch (_) {
      try {
        final loc = await tl.Tracelet.getLastKnownLocation(persist: false);
        return loc != null
            ? GeoPosition.fromTraceletLocation(loc)
            : _lastAcceptedPosition;
      } catch (_) {
        return _lastAcceptedPosition;
      }
    }
  }

  static bool _passesNoiseGatePos(
    GeoPosition pos, {
    required int maxAccuracyMeters,
  }) {
    if (!pos.latitude.isFinite || !pos.longitude.isFinite) return false;
    if (pos.latitude < -90 || pos.latitude > 90) return false;
    if (pos.longitude < -180 || pos.longitude > 180) return false;
    if (pos.latitude.abs() < 0.0001 && pos.longitude.abs() < 0.0001) {
      return false;
    }
    if (pos.accuracy.isFinite && pos.accuracy > maxAccuracyMeters.toDouble()) {
      return false;
    }
    return true;
  }

  static int? _accuracyMetersOfPos(GeoPosition pos) {
    if (!pos.accuracy.isFinite || pos.accuracy < 0) return null;
    return pos.accuracy.round().clamp(0, 5000);
  }

  static double _speedKmhOfPos(GeoPosition pos) {
    if (!pos.speed.isFinite || pos.speed < 0) return 0.0;
    final kmh = (pos.speed * 3.6).clamp(0.0, 350.0).toDouble();
    return double.parse(kmh.toStringAsFixed(1));
  }

  static int? _headingDegOfPos(GeoPosition pos) {
    if (!pos.heading.isFinite || pos.heading < 0) return null;
    var deg = pos.heading.round() % 360;
    if (deg < 0) deg += 360;
    return deg;
  }

  bool _passesNoiseGate(GeoPosition pos) =>
      _passesNoiseGatePos(pos, maxAccuracyMeters: config.value.maxAccuracyMeters);

  int? _accuracyMetersOf(GeoPosition pos) => _accuracyMetersOfPos(pos);

  double _speedKmhOf(GeoPosition pos) => _speedKmhOfPos(pos);

  int? _headingDegOf(GeoPosition pos) => _headingDegOfPos(pos);

  int _headingDeltaDeg(GeoPosition? prevPos, int? currentHeading) {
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

// Gene - Dec, 19, 2026: top-level entry point invoked by tracelet when backgrounded or terminated
@pragma('vm:entry-point')
Future<void> traceletHeadlessTask(tl.HeadlessEvent event) async {
  WidgetsFlutterBinding.ensureInitialized();
  await GpsTrackingService.handleHeadlessEvent(event);
}
