// Gene - Dec, 11, 2026: detect staging vs production API and PowerSync endpoints for the app banner
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:signals_flutter/signals_flutter.dart';

import '../constants/app_constants.dart';
import '../storage/secure_storage_service.dart';

/// Snapshot of whether the app is pointing at production or staging servers.
class AppEnvironmentStatus {
  final bool apiIsStaging;
  final bool powerSyncIsStaging;
  final bool forcedNonProduction;
  final String apiUrl;
  final String powerSyncEndpoint;
  final String powerSyncGatewayUrl;
  final String appEnv;
  final String productionPowerSyncHosts;

  const AppEnvironmentStatus({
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
        !AppEnvironment.isProductionPowerSyncUrl(
          cleanEndpoint,
          extraProductionHosts: extraHosts,
        )) {
      return cleanEndpoint;
    }
    final cleanGateway = powerSyncGatewayUrl.trim();
    if (cleanGateway.isNotEmpty &&
        !AppEnvironment.isProductionPowerSyncUrl(
          cleanGateway,
          extraProductionHosts: extraHosts,
        )) {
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

/// Classifies configured endpoints and exposes a reactive [status] signal.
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

  String _apiUrl = AppConstants.defaultBaseUrl;
  String _storedPowerSyncEndpoint = '';
  String _storedPowerSyncGatewayUrl = '';
  AppEnvironmentStatus? _testingOverride;

  late final Signal<AppEnvironmentStatus> status =
      signal<AppEnvironmentStatus>(_compute());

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
    for (final sub in _nonProdSubstrings) {
      if (prefix.contains(sub)) return false;
    }
    final tokens = prefix.split(RegExp(r'[._-]+'));
    for (final token in tokens) {
      if (token.isEmpty) continue;
      final base = token.replaceFirst(RegExp(r'\d+$'), '');
      if (_nonProdTokens.contains(base)) {
        return false;
      }
    }
    return true;
  }

  static bool isForcedNonProductionEnv(String rawEnv) {
    final norm = rawEnv.trim().toLowerCase();
    return norm.isNotEmpty && norm != 'prod' && norm != 'production';
  }

  static AppEnvironmentStatus evaluate({
    required String apiUrl,
    String powerSyncEndpoint = '',
    String powerSyncGatewayUrl = '',
    String appEnv = '',
    String productionPowerSyncHosts = '',
  }) {
    final cleanApi = apiUrl.trim();
    final cleanEndpoint = powerSyncEndpoint.trim();
    final cleanGateway = powerSyncGatewayUrl.trim();
    final extraHosts = parseProductionHosts(productionPowerSyncHosts);

    final apiIsStaging = !isProductionApiUrl(cleanApi);
    final endpointIsStaging = cleanEndpoint.isNotEmpty &&
        !isProductionPowerSyncUrl(
          cleanEndpoint,
          extraProductionHosts: extraHosts,
        );
    final gatewayIsStaging = cleanGateway.isNotEmpty &&
        !isProductionPowerSyncUrl(
          cleanGateway,
          extraProductionHosts: extraHosts,
        );
    final powerSyncIsStaging = endpointIsStaging || gatewayIsStaging;
    final forcedNonProduction = isForcedNonProductionEnv(appEnv);

    return AppEnvironmentStatus(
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

  AppEnvironmentStatus _compute() {
    final compiledEndpoint = AppConstants.defaultPowerSyncEndpoint.trim();
    final effectiveEndpoint = compiledEndpoint.isNotEmpty
        ? compiledEndpoint
        : _storedPowerSyncEndpoint.trim();
    final storedGateway = _storedPowerSyncGatewayUrl.trim();
    final effectiveGateway = storedGateway.isNotEmpty
        ? storedGateway
        : AppConstants.defaultPowerSyncGatewayUrl.trim();
    return evaluate(
      apiUrl: _apiUrl,
      powerSyncEndpoint: effectiveEndpoint,
      powerSyncGatewayUrl: effectiveGateway,
      appEnv: AppConstants.appEnv,
      productionPowerSyncHosts: AppConstants.productionPowerSyncHosts,
    );
  }

  void _recompute() {
    if (_testingOverride != null) return;
    final next = _compute();
    if (next != status.value) {
      status.value = next;
    }
  }

  void setApiUrl(String url) {
    final clean = url.trim();
    _apiUrl = clean.isNotEmpty ? clean : AppConstants.defaultBaseUrl;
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
    final store = storage ?? SecureStorageService.instance;
    try {
      final baseUrl = await store.getBaseUrl();
      _apiUrl =
          baseUrl.trim().isNotEmpty ? baseUrl.trim() : AppConstants.defaultBaseUrl;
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
  void setStatusForTesting(AppEnvironmentStatus override) {
    _testingOverride = override;
    status.value = override;
  }

  @visibleForTesting
  void resetForTesting() {
    _testingOverride = null;
    _apiUrl = AppConstants.defaultBaseUrl;
    _storedPowerSyncEndpoint = '';
    _storedPowerSyncGatewayUrl = '';
    status.value = _compute();
  }
}
