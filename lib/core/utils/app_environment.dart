// Gene - Dec, 11, 2026: detect staging vs production API and PowerSync endpoints and manage Staging/Live switching
import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:signals_flutter/signals_flutter.dart';

import '../../features/catalogs/services/catalog_service.dart';
import '../../features/gps_tracking/services/gps_tracking_service.dart';
import '../constants/app_constants.dart';
import '../database/daos/app_preferences_dao.dart';
import '../database/daos/lookups_dao.dart';
import '../network/api_client.dart';
import '../storage/secure_storage_service.dart';
import '../sync/powersync_service.dart';

// Gene - Dec, 11, 2026: selectable environment preset persisted locally (defaults to staging)
enum AppEnvironmentMode {
  staging('staging', 'Staging'),
  live('live', 'Live');

  final String storageValue;
  final String label;

  const AppEnvironmentMode(this.storageValue, this.label);

  static AppEnvironmentMode parse(String? raw) {
    final norm = raw?.trim().toLowerCase();
    if (norm == 'live' || norm == 'prod' || norm == 'production') {
      return AppEnvironmentMode.live;
    }
    return AppEnvironmentMode.staging;
  }
}

/// Snapshot of whether the app is pointing at production or staging servers.
class AppEnvironmentStatus {
  final AppEnvironmentMode mode;
  final bool apiIsStaging;
  final bool powerSyncIsStaging;
  final bool forcedNonProduction;
  final String apiUrl;
  final String powerSyncEndpoint;
  final String powerSyncGatewayUrl;
  final String appEnv;
  final String productionPowerSyncHosts;

  const AppEnvironmentStatus({
    this.mode = AppEnvironmentMode.live,
    required this.apiIsStaging,
    required this.powerSyncIsStaging,
    required this.forcedNonProduction,
    required this.apiUrl,
    required this.powerSyncEndpoint,
    required this.powerSyncGatewayUrl,
    required this.appEnv,
    this.productionPowerSyncHosts = '',
  });

  bool get isNonProduction =>
      apiIsStaging || powerSyncIsStaging || forcedNonProduction;

  bool get isProduction => !isNonProduction;

  String get bannerTitle {
    if (apiIsStaging && powerSyncIsStaging) {
      return 'STAGING · API & POWERSYNC';
    }
    if (apiIsStaging) {
      return 'STAGING · API SERVER';
    }
    if (powerSyncIsStaging) {
      return 'STAGING · POWERSYNC';
    }
    if (forcedNonProduction) {
      return 'STAGING ENVIRONMENT';
    }
    return '';
  }

  String get settingsNoticeText {
    if (apiIsStaging && powerSyncIsStaging) {
      return 'Connected to non-production API and PowerSync servers.';
    }
    if (apiIsStaging) {
      return 'Connected to a non-production API server.';
    }
    if (powerSyncIsStaging) {
      return 'Connected to a non-production PowerSync server.';
    }
    if (forcedNonProduction) {
      return 'Running in staging mode via APP_ENV.';
    }
    return '';
  }

  String get semanticsLabel => isNonProduction
      ? 'Staging environment: $bannerTitle'
      : 'Production environment';

  /// Picks the non-production PowerSync URL first so masked diagnostics show
  /// the staging target rather than a production sibling endpoint.
  String get displayPowerSyncUrl {
    final extraHosts =
        AppEnvironment.parseProductionHosts(productionPowerSyncHosts);
    final cleanEndpoint = powerSyncEndpoint.trim();
    if (cleanEndpoint.isNotEmpty &&
        (mode == AppEnvironmentMode.staging ||
            !AppEnvironment.isProductionPowerSyncUrl(
              cleanEndpoint,
              extraProductionHosts: extraHosts,
            ))) {
      return cleanEndpoint;
    }
    final cleanGateway = powerSyncGatewayUrl.trim();
    if (cleanGateway.isNotEmpty &&
        (mode == AppEnvironmentMode.staging ||
            !AppEnvironment.isProductionPowerSyncUrl(
              cleanGateway,
              extraProductionHosts: extraHosts,
            ))) {
      return cleanGateway;
    }
    if (cleanEndpoint.isNotEmpty) return cleanEndpoint;
    return cleanGateway;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppEnvironmentStatus &&
          runtimeType == other.runtimeType &&
          mode == other.mode &&
          apiIsStaging == other.apiIsStaging &&
          powerSyncIsStaging == other.powerSyncIsStaging &&
          forcedNonProduction == other.forcedNonProduction &&
          apiUrl == other.apiUrl &&
          powerSyncEndpoint == other.powerSyncEndpoint &&
          powerSyncGatewayUrl == other.powerSyncGatewayUrl &&
          appEnv == other.appEnv &&
          productionPowerSyncHosts == other.productionPowerSyncHosts;

  @override
  int get hashCode => Object.hash(
        mode,
        apiIsStaging,
        powerSyncIsStaging,
        forcedNonProduction,
        apiUrl,
        powerSyncEndpoint,
        powerSyncGatewayUrl,
        appEnv,
        productionPowerSyncHosts,
      );
}

/// Classifies configured endpoints, persists the Staging/Live toggle, and
/// exposes reactive [mode] and [status] signals.
class AppEnvironment {
  AppEnvironment._();
  static final AppEnvironment instance = AppEnvironment._();

  static final RegExp _ipv4Pattern = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');

  static const Set<String> _nonProdTokens = <String>{
    'staging',
    'stage',
    'stg',
    'dev',
    'develop',
    'development',
    'test',
    'testing',
    'qa',
    'uat',
    'sandbox',
    'local',
    'localhost',
    'preprod',
    'beta',
    'demo',
  };

  static const List<String> _nonProdSubstrings = <String>[
    'staging',
    'sandbox',
    'preprod',
    'localhost',
  ];

  // Gene - Dec, 11, 2026: always default to staging on fresh install
  /*
  final Signal<AppEnvironmentMode> mode =
      signal<AppEnvironmentMode>(AppEnvironmentMode.staging);
  */
  // Gene - Dec, 19, 2026: let store builds override the default env with DEFAULT_APP_ENV=live
  static AppEnvironmentMode get compiledDefaultMode =>
      AppEnvironmentMode.parse(AppConstants.defaultAppEnvMode);

  final Signal<AppEnvironmentMode> mode =
      signal<AppEnvironmentMode>(compiledDefaultMode);

  String _liveApiUrl = AppConstants.defaultBaseUrl;
  String _livePowerSyncEndpoint = AppConstants.defaultPowerSyncEndpoint;
  String _livePowerSyncGatewayUrl = AppConstants.defaultPowerSyncGatewayUrl;
  String _stagingApiUrl = AppConstants.stagingBaseUrl;
  String _stagingPowerSyncEndpoint = AppConstants.stagingPowerSyncEndpoint;
  String _stagingPowerSyncGatewayUrl = AppConstants.stagingPowerSyncGatewayUrl;

  String? _customApiUrl;
  String _storedPowerSyncEndpoint = '';
  String _storedPowerSyncGatewayUrl = '';
  AppEnvironmentStatus? _testingOverride;

  AppPreferencesDao? _preferencesDao;
  LookupsDao? _lookupsDao;

  late final Signal<AppEnvironmentStatus> status =
      signal<AppEnvironmentStatus>(_compute());

  static String normalizeApiBaseUrl(String raw) {
    var clean = raw.trim();
    if (clean.isEmpty) return '';
    while (clean.endsWith('/')) {
      clean = clean.substring(0, clean.length - 1);
    }
    if (clean.isEmpty) return '';
    if (!clean.toLowerCase().endsWith('/api')) {
      clean = '$clean/api';
    }
    return clean;
  }

  static Uri? _parseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || RegExp(r'\s').hasMatch(trimmed)) {
      return null;
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
      return parsed;
    }
    if (!trimmed.contains('://')) {
      final withScheme = Uri.tryParse('https://$trimmed');
      if (withScheme != null && withScheme.host.isNotEmpty) {
        return withScheme;
      }
    }
    return null;
  }

  static String? _hostPortOf(String raw) {
    final uri = _parseUrl(raw);
    if (uri == null) return null;
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty) return null;
    return uri.hasPort ? '$host:${uri.port}' : host;
  }

  static String? _hostOf(String raw) {
    final uri = _parseUrl(raw);
    if (uri == null) return null;
    final host = uri.host.trim().toLowerCase();
    return host.isEmpty ? null : host;
  }

  static bool _hasNonProdHostMarkers(String host) {
    final clean = host.trim().toLowerCase();
    if (clean.isEmpty) return false;
    for (final sub in _nonProdSubstrings) {
      if (clean.contains(sub)) return true;
    }
    for (final token in clean.split(RegExp(r'[._-]+'))) {
      if (token.isEmpty) continue;
      final base = token.replaceFirst(RegExp(r'\d+$'), '');
      if (_nonProdTokens.contains(base)) {
        return true;
      }
    }
    return false;
  }

  static Set<String> parseProductionHosts(String raw) {
    final result = <String>{};
    for (final item in raw.split(',')) {
      var entry = item.trim().toLowerCase();
      if (entry.isEmpty) continue;
      if (entry.contains('://')) {
        final uri = Uri.tryParse(entry);
        if (uri != null && uri.host.isNotEmpty) {
          final host = uri.host.toLowerCase();
          result.add(uri.hasPort ? '$host:${uri.port}' : host);
        }
        continue;
      }
      final slashIdx = entry.indexOf('/');
      if (slashIdx >= 0) {
        entry = entry.substring(0, slashIdx).trim();
      }
      if (entry.isNotEmpty) {
        result.add(entry);
      }
    }
    return result;
  }

  static bool isProductionApiUrl(String rawUrl) {
    final uri = _parseUrl(rawUrl);
    if (uri == null) return false;
    return uri.scheme.toLowerCase() == 'https' &&
        uri.host.toLowerCase() == AppConstants.productionApiHost &&
        (!uri.hasPort || uri.port == 443);
  }

  static bool isProductionPowerSyncUrl(
    String rawUrl, {
    Set<String> extraProductionHosts = const <String>{},
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = _parseUrl(trimmed);
    if (uri == null) return false;

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty) return false;

    final hostPort = uri.hasPort ? '$host:${uri.port}' : host;
    if (extraProductionHosts.contains(host) ||
        extraProductionHosts.contains(hostPort)) {
      return true;
    }

    if (scheme != 'https' && scheme != 'wss') {
      return false;
    }
    if (_ipv4Pattern.hasMatch(host) ||
        host.contains(':') ||
        host == 'localhost' ||
        host.endsWith('.local') ||
        host.endsWith('.localhost') ||
        host.endsWith('.internal')) {
      return false;
    }

    const root = AppConstants.productionRootDomain;
    if (host == root) return true;
    if (!host.endsWith('.$root')) return false;

    final prefix = host.substring(0, host.length - root.length - 1);
    return !_hasNonProdHostMarkers(prefix);
  }

  static bool isForcedNonProductionEnv(String rawEnv) {
    final norm = rawEnv.trim().toLowerCase();
    return norm.isNotEmpty && norm != 'prod' && norm != 'production';
  }

  static AppEnvironmentStatus evaluate({
    AppEnvironmentMode? mode,
    required String apiUrl,
    String powerSyncEndpoint = '',
    String powerSyncGatewayUrl = '',
    String appEnv = '',
    String productionPowerSyncHosts = '',
    String productionApiUrl = '',
    String stagingApiUrl = '',
    String stagingPowerSyncEndpoint = '',
    String stagingPowerSyncGatewayUrl = '',
  }) {
    final cleanApi = apiUrl.trim();
    final cleanEndpoint = powerSyncEndpoint.trim();
    final cleanGateway = powerSyncGatewayUrl.trim();
    final extraHosts = parseProductionHosts(productionPowerSyncHosts);

    if (mode == AppEnvironmentMode.staging) {
      final hasPowerSync = cleanEndpoint.isNotEmpty || cleanGateway.isNotEmpty;
      return AppEnvironmentStatus(
        mode: AppEnvironmentMode.staging,
        apiIsStaging: true,
        powerSyncIsStaging: hasPowerSync,
        forcedNonProduction: isForcedNonProductionEnv(appEnv),
        apiUrl: cleanApi,
        powerSyncEndpoint: cleanEndpoint,
        powerSyncGatewayUrl: cleanGateway,
        appEnv: appEnv.trim(),
        productionPowerSyncHosts: productionPowerSyncHosts.trim(),
      );
    }

    bool apiIsStaging = !isProductionApiUrl(cleanApi);
    if (mode == AppEnvironmentMode.live && apiIsStaging) {
      final normApi = normalizeApiBaseUrl(cleanApi).toLowerCase();
      final normProdApi = normalizeApiBaseUrl(productionApiUrl).toLowerCase();
      final normStagingApi = normalizeApiBaseUrl(stagingApiUrl).toLowerCase();
      final apiHost = _hostOf(cleanApi) ?? '';
      if (normProdApi.isNotEmpty &&
          normApi == normProdApi &&
          normApi != normStagingApi &&
          !_hasNonProdHostMarkers(apiHost)) {
        apiIsStaging = false;
      }
    }

    final stagingHosts = mode == AppEnvironmentMode.live
        ? <String>{
            ...parseProductionHosts(stagingPowerSyncEndpoint),
            ...parseProductionHosts(stagingPowerSyncGatewayUrl),
          }
        : const <String>{};

    bool isStagingPsUrl(String url) {
      if (url.isEmpty) return false;
      final hp = _hostPortOf(url);
      final h = _hostOf(url);
      if (mode == AppEnvironmentMode.live &&
          ((hp != null && stagingHosts.contains(hp)) ||
              (h != null && stagingHosts.contains(h)))) {
        return true;
      }
      return !isProductionPowerSyncUrl(
        url,
        extraProductionHosts: extraHosts,
      );
    }

    final endpointIsStaging = isStagingPsUrl(cleanEndpoint);
    final gatewayIsStaging = isStagingPsUrl(cleanGateway);
    final powerSyncIsStaging = endpointIsStaging || gatewayIsStaging;
    final forcedNonProduction = isForcedNonProductionEnv(appEnv);

    return AppEnvironmentStatus(
      mode: mode ?? AppEnvironmentMode.live,
      apiIsStaging: apiIsStaging,
      powerSyncIsStaging: powerSyncIsStaging,
      forcedNonProduction: forcedNonProduction,
      apiUrl: cleanApi,
      powerSyncEndpoint: cleanEndpoint,
      powerSyncGatewayUrl: cleanGateway,
      appEnv: appEnv.trim(),
      productionPowerSyncHosts: productionPowerSyncHosts.trim(),
    );
  }

  String get activeApiUrl {
    final custom = _customApiUrl?.trim() ?? '';
    if (custom.isNotEmpty) {
      return normalizeApiBaseUrl(custom);
    }
    final raw = mode.value == AppEnvironmentMode.staging
        ? _stagingApiUrl
        : _liveApiUrl;
    final normalized = normalizeApiBaseUrl(raw);
    return normalized.isNotEmpty ? normalized : raw.trim();
  }

  String get activePowerSyncGatewayUrl {
    final storedGw = _storedPowerSyncGatewayUrl.trim();
    if (storedGw.isNotEmpty) return storedGw;
    return mode.value == AppEnvironmentMode.staging
        ? _stagingPowerSyncGatewayUrl.trim()
        : _livePowerSyncGatewayUrl.trim();
  }

  /*
  String get activePowerSyncEndpoint {
    final compiled = mode.value == AppEnvironmentMode.staging
        ? _stagingPowerSyncEndpoint.trim()
        : _livePowerSyncEndpoint.trim();
    if (compiled.isNotEmpty) return compiled;
    return _storedPowerSyncEndpoint.trim();
  }
  */
  // Gene - Dec, 13, 2026: prefer dynamic powersync.endpoint from login/refresh over compiled fallback
  String get activePowerSyncEndpoint {
    final stored = _storedPowerSyncEndpoint.trim();
    if (stored.isNotEmpty) return stored;
    return mode.value == AppEnvironmentMode.staging
        ? _stagingPowerSyncEndpoint.trim()
        : _livePowerSyncEndpoint.trim();
  }

  void attachDatabase({
    AppPreferencesDao? preferencesDao,
    LookupsDao? lookupsDao,
  }) {
    if (preferencesDao != null) _preferencesDao = preferencesDao;
    if (lookupsDao != null) _lookupsDao = lookupsDao;
  }

  String _effectiveLiveAllowedHosts() {
    final entries = <String>[
      if (AppConstants.productionPowerSyncHosts.trim().isNotEmpty)
        AppConstants.productionPowerSyncHosts.trim(),
    ];
    final stagingBlocked = <String>{
      ...parseProductionHosts(_stagingPowerSyncEndpoint),
      ...parseProductionHosts(_stagingPowerSyncGatewayUrl),
    };

    void addIfNotStaging(String url) {
      final hp = _hostPortOf(url);
      if (hp == null || stagingBlocked.contains(hp)) return;
      entries.add(hp);
    }

    addIfNotStaging(_livePowerSyncEndpoint);
    addIfNotStaging(_livePowerSyncGatewayUrl);

    // Allow dynamic powersync.endpoint returned by Live /api/Auth/login when
    // it shares the Live gateway's host and does not match Staging's ports.
    final storedEp = _storedPowerSyncEndpoint.trim();
    final storedHost = _hostOf(storedEp);
    final storedHostPort = _hostPortOf(storedEp);
    final liveGwHost = _hostOf(_livePowerSyncGatewayUrl);
    if (storedHost != null &&
        storedHostPort != null &&
        liveGwHost != null &&
        storedHost == liveGwHost &&
        !stagingBlocked.contains(storedHostPort) &&
        !_hasNonProdHostMarkers(storedHost)) {
      entries.add(storedHostPort);
    }

    return entries.join(',');
  }

  AppEnvironmentStatus _compute() {
    final currentMode = mode.value;
    final allowedPsHosts = currentMode == AppEnvironmentMode.live
        ? _effectiveLiveAllowedHosts()
        : AppConstants.productionPowerSyncHosts;
    return evaluate(
      mode: currentMode,
      apiUrl: activeApiUrl,
      powerSyncEndpoint: activePowerSyncEndpoint,
      powerSyncGatewayUrl: activePowerSyncGatewayUrl,
      appEnv: AppConstants.appEnv,
      productionPowerSyncHosts: allowedPsHosts,
      productionApiUrl: _liveApiUrl,
      stagingApiUrl: _stagingApiUrl,
      stagingPowerSyncEndpoint: _stagingPowerSyncEndpoint,
      stagingPowerSyncGatewayUrl: _stagingPowerSyncGatewayUrl,
    );
  }

  void _recompute() {
    if (_testingOverride != null) return;
    final next = _compute();
    if (next != status.value) {
      status.value = next;
    }
  }

  Future<AppEnvironmentMode> restoreMode({
    SecureStorageService? storage,
    AppPreferencesDao? preferencesDao,
  }) async {
    if (_testingOverride != null) return mode.value;
    final store = storage ?? SecureStorageService.instance;
    final dao = preferencesDao ?? _preferencesDao;

    AppEnvironmentMode? dbMode;
    try {
      dbMode = await dao?.readEnvironmentMode();
    } catch (_) {}

    AppEnvironmentMode? storageMode;
    try {
      final raw = await store.read(AppConstants.keyAppEnvironmentMode);
      if (raw != null && raw.trim().isNotEmpty) {
        storageMode = AppEnvironmentMode.parse(raw);
      }
    } catch (_) {}

    /*
    final resolved = dbMode ?? storageMode ?? AppEnvironmentMode.staging;
    */
    // Gene - Dec, 19, 2026: fall back to compiledDefaultMode on fresh install
    final resolved = dbMode ?? storageMode ?? compiledDefaultMode;
    mode.value = resolved;

    if (dao != null && dbMode != resolved) {
      try {
        await dao.writeEnvironmentMode(resolved);
      } catch (_) {}
    }
    if (storageMode != resolved) {
      try {
        await store.write(
          AppConstants.keyAppEnvironmentMode,
          resolved.storageValue,
        );
      } catch (_) {}
    }

    ApiClient.instance.setBaseUrl(activeApiUrl, notifyEnvironment: false);
    _recompute();
    return resolved;
  }

  Future<void> persistModeToLocalDb({AppPreferencesDao? preferencesDao}) async {
    final dao = preferencesDao ?? _preferencesDao;
    if (dao == null) return;
    try {
      await dao.writeEnvironmentMode(mode.value);
    } catch (_) {}
  }

  Future<void> switchMode(
    AppEnvironmentMode next, {
    SecureStorageService? storage,
    AppPreferencesDao? preferencesDao,
    LookupsDao? lookupsDao,
    bool disconnectPowerSync = true,
  }) async {
    final store = storage ?? SecureStorageService.instance;
    final dao = preferencesDao ?? _preferencesDao;
    final lookups = lookupsDao ?? _lookupsDao;

    _testingOverride = null;
    mode.value = next;
    _customApiUrl = null;
    _storedPowerSyncEndpoint = '';
    _storedPowerSyncGatewayUrl = '';
    ApiClient.instance.setBaseUrl(activeApiUrl, notifyEnvironment: false);
    _recompute();

    try {
      await dao?.writeEnvironmentMode(next);
    } catch (_) {}
    try {
      await store.write(AppConstants.keyAppEnvironmentMode, next.storageValue);
    } catch (_) {}

    for (final key in const [
      AppConstants.keyApiBaseUrl,
      AppConstants.keyPowerSyncGatewayUrlOverride,
      AppConstants.keyPowerSyncEndpoint,
      AppConstants.keyPowerSyncToken,
      AppConstants.keyPowerSyncTokenExpiresAt,
      AppConstants.keyPowerSyncGatewayToken,
      AppConstants.keyPowerSyncGatewayTokenExpiresAt,
      AppConstants.keyPowerSyncUserId,
      AppConstants.keyJwtToken,
      AppConstants.keyLegacySessionActive,
      AppConstants.keyLookupsEtag,
      AppConstants.keyUsedPortsEtag,
    ]) {
      try {
        await store.delete(key);
      } catch (_) {}
    }

    try {
      await lookups?.clearAll();
    } catch (_) {}
    CatalogService.instance.invalidateCache();

    if (disconnectPowerSync && PowerSyncService.instance.isInitialized) {
      try {
        await PowerSyncService.instance.disconnect();
      } catch (_) {}
    }

    unawaited(GpsTrackingService.instance.stopForEnvironmentSwitch());

    ApiClient.instance.setBaseUrl(activeApiUrl, notifyEnvironment: false);
    _recompute();
  }

  void setApiUrl(String url) {
    final clean = url.trim();
    _customApiUrl = clean.isNotEmpty ? clean : null;
    _recompute();
  }

  void setStoredPowerSyncEndpoint(String? endpoint) {
    _storedPowerSyncEndpoint = endpoint?.trim() ?? '';
    _recompute();
  }

  void setStoredPowerSyncGatewayUrl(String? url) {
    _storedPowerSyncGatewayUrl = url?.trim() ?? '';
    _recompute();
  }

  Future<void> refreshFromStorage({SecureStorageService? storage}) async {
    if (_testingOverride != null) return;
    final store = storage ?? SecureStorageService.instance;
    try {
      final rawMode = await store.read(AppConstants.keyAppEnvironmentMode);
      if (rawMode != null && rawMode.trim().isNotEmpty) {
        mode.value = AppEnvironmentMode.parse(rawMode);
      }
    } catch (_) {}
    try {
      final customUrl = await store.read(AppConstants.keyApiBaseUrl);
      final clean = customUrl?.trim() ?? '';
      _customApiUrl = clean.isNotEmpty ? clean : null;
    } catch (_) {}
    try {
      final endpoint = await store.read(AppConstants.keyPowerSyncEndpoint);
      _storedPowerSyncEndpoint = endpoint?.trim() ?? '';
    } catch (_) {}
    try {
      final gwOverride =
          await store.read(AppConstants.keyPowerSyncGatewayUrlOverride);
      _storedPowerSyncGatewayUrl = gwOverride?.trim() ?? '';
    } catch (_) {}
    _recompute();
  }

  @visibleForTesting
  void configurePresetsForTesting({
    String? liveApiUrl,
    String? livePowerSyncEndpoint,
    String? livePowerSyncGatewayUrl,
    String? stagingApiUrl,
    String? stagingPowerSyncEndpoint,
    String? stagingPowerSyncGatewayUrl,
  }) {
    if (liveApiUrl != null) _liveApiUrl = liveApiUrl;
    if (livePowerSyncEndpoint != null) {
      _livePowerSyncEndpoint = livePowerSyncEndpoint;
    }
    if (livePowerSyncGatewayUrl != null) {
      _livePowerSyncGatewayUrl = livePowerSyncGatewayUrl;
    }
    if (stagingApiUrl != null) _stagingApiUrl = stagingApiUrl;
    if (stagingPowerSyncEndpoint != null) {
      _stagingPowerSyncEndpoint = stagingPowerSyncEndpoint;
    }
    if (stagingPowerSyncGatewayUrl != null) {
      _stagingPowerSyncGatewayUrl = stagingPowerSyncGatewayUrl;
    }
    _recompute();
  }

  @visibleForTesting
  void setStatusForTesting(AppEnvironmentStatus override) {
    _testingOverride = override;
    mode.value = override.mode;
    status.value = override;
  }

  @visibleForTesting
  void resetForTesting() {
    _testingOverride = null;
    _preferencesDao = null;
    _lookupsDao = null;
    _liveApiUrl = AppConstants.defaultBaseUrl;
    _livePowerSyncEndpoint = AppConstants.defaultPowerSyncEndpoint;
    _livePowerSyncGatewayUrl = AppConstants.defaultPowerSyncGatewayUrl;
    _stagingApiUrl = AppConstants.stagingBaseUrl;
    _stagingPowerSyncEndpoint = AppConstants.stagingPowerSyncEndpoint;
    _stagingPowerSyncGatewayUrl = AppConstants.stagingPowerSyncGatewayUrl;
    /*
    mode.value = AppEnvironmentMode.staging;
    */
    mode.value = compiledDefaultMode;
    _customApiUrl = null;
    _storedPowerSyncEndpoint = '';
    _storedPowerSyncGatewayUrl = '';
    ApiClient.instance.setBaseUrl(
      AppConstants.defaultBaseUrl,
      notifyEnvironment: false,
    );
    status.value = _compute();
  }
}
