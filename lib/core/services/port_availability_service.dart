// Gene - Dec, 13, 2026: Online-first + SQLite offline fallback service for LCP-NAP-PORT occupancy checks.
import '../../features/auth/services/auth_service.dart';
import '../../features/lcp_nap/services/nap_port_occupancy.dart';
import '../constants/app_constants.dart';
import '../database/app_database.dart';
import '../database/sql_values.dart';
import '../network/network_connectivity_service.dart';
import '../storage/secure_storage_service.dart';
import '../sync/lookups_sync_service.dart';
import '../sync/powersync_gateway_client.dart';

String? _cleanText(dynamic raw) {
  final s = raw?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

class PortStatusItem {
  final String port;
  final String lcpNapPort;
  final bool isUsed;
  final bool isAvailable;
  final bool disabled;
  final String? billingStatus;
  final String? billingStatusCode;

  const PortStatusItem({
    required this.port,
    required this.lcpNapPort,
    required this.isUsed,
    required this.isAvailable,
    required this.disabled,
    this.billingStatus,
    this.billingStatusCode,
  });

  factory PortStatusItem.fromJson(
    Map<String, dynamic> json, {
    String fallbackLcpNap = '',
  }) {
    final port = (json['port'] ?? '').toString().trim();
    final rawCombo =
        (json['lcpNapPort'] ?? json['lcp_nap_port'] ?? '').toString().trim();
    final combo = rawCombo.isNotEmpty
        ? rawCombo
        : (fallbackLcpNap.isNotEmpty ? '$fallbackLcpNap $port'.trim() : port);
    final used = json['isUsed'] == true ||
        json['is_used'] == true ||
        json['disabled'] == true;
    final availableRaw = json['isAvailable'] ?? json['is_available'];
    final available = availableRaw is bool ? availableRaw && !used : !used;
    final isDisabled = json['disabled'] == true || used || !available;
    return PortStatusItem(
      port: port,
      lcpNapPort: combo,
      isUsed: used,
      isAvailable: !isDisabled,
      disabled: isDisabled,
      billingStatus: _cleanText(json['billingStatus'] ?? json['billing_status']),
      billingStatusCode: _cleanText(
        json['billingStatusCode'] ?? json['billing_status_code'],
      ),
    );
  }
}

class BoxPortAvailability {
  final String lcp;
  final String nap;
  final String lcpNap;
  final int boxPortTotal;
  final int portTotal;
  final int usedCount;
  final int availableCount;
  final bool isFull;
  final List<PortStatusItem> ports;
  final bool fromLiveGateway;

  const BoxPortAvailability({
    required this.lcp,
    required this.nap,
    required this.lcpNap,
    required this.boxPortTotal,
    required this.portTotal,
    required this.usedCount,
    required this.availableCount,
    required this.isFull,
    required this.ports,
    this.fromLiveGateway = false,
  });

  factory BoxPortAvailability.fromJson(
    Map<String, dynamic> json, {
    bool fromLiveGateway = true,
  }) {
    final lcp = (json['lcp'] ?? '').toString().trim();
    final nap = (json['nap'] ?? '').toString().trim();
    final rawLcpNap =
        (json['lcpNap'] ?? json['lcp_nap'] ?? '').toString().trim();
    final lcpNap = rawLcpNap.isNotEmpty ? rawLcpNap : '$lcp $nap'.trim();
    final rawPorts = json['ports'];
    final parsedPorts = <PortStatusItem>[
      if (rawPorts is List)
        for (final entry in rawPorts)
          if (entry is Map)
            PortStatusItem.fromJson(
              Map<String, dynamic>.from(entry),
              fallbackLcpNap: lcpNap,
            ),
    ];

    final portTotal = rowIntOrNull(json['portTotal'] ?? json['port_total']) ??
        parsedPorts.length;
    final boxPortTotal =
        rowIntOrNull(json['boxPortTotal'] ?? json['box_port_total']) ??
            portTotal;
    final used = rowIntOrNull(json['usedCount'] ?? json['used_count']) ??
        parsedPorts.where((p) => p.disabled).length;
    final available =
        rowIntOrNull(json['availableCount'] ?? json['available_count']) ??
            (parsedPorts.isNotEmpty
                ? parsedPorts.where((p) => !p.disabled).length
                : (portTotal - used).clamp(0, portTotal));
    final full = json['isFull'] is bool
        ? json['isFull'] as bool
        : (available <= 0);

    return BoxPortAvailability(
      lcp: lcp,
      nap: nap,
      lcpNap: lcpNap,
      boxPortTotal: boxPortTotal,
      portTotal: portTotal,
      usedCount: used,
      availableCount: available,
      isFull: full,
      ports: parsedPorts,
      fromLiveGateway: fromLiveGateway,
    );
  }

  Set<String> get disabledPortNames => {
        for (final p in ports)
          if (p.disabled) p.port,
      };

  PortStatusItem? findPort(String? port) {
    final target = port?.trim() ?? '';
    if (target.isEmpty) return null;
    for (final p in ports) {
      if (PortAvailabilityService.samePort(p.port, target)) return p;
    }
    return null;
  }

  bool isPortDisabled(String? port) => findPort(port)?.disabled ?? false;
}

class PortCheckResult {
  final String lcp;
  final String nap;
  final String port;
  final String lcpNap;
  final String lcpNapPort;
  final bool isUsed;
  final bool isAvailable;
  final bool disabled;
  final String? billingStatus;
  final String? billingStatusCode;
  final bool fromLiveGateway;

  const PortCheckResult({
    required this.lcp,
    required this.nap,
    required this.port,
    required this.lcpNap,
    required this.lcpNapPort,
    required this.isUsed,
    required this.isAvailable,
    required this.disabled,
    this.billingStatus,
    this.billingStatusCode,
    this.fromLiveGateway = false,
  });

  factory PortCheckResult.fromJson(
    Map<String, dynamic> json, {
    bool fromLiveGateway = true,
  }) {
    final lcp = (json['lcp'] ?? '').toString().trim();
    final nap = (json['nap'] ?? '').toString().trim();
    final port = (json['port'] ?? '').toString().trim();
    final rawLcpNap =
        (json['lcpNap'] ?? json['lcp_nap'] ?? '').toString().trim();
    final lcpNap = rawLcpNap.isNotEmpty ? rawLcpNap : '$lcp $nap'.trim();
    final rawCombo =
        (json['lcpNapPort'] ?? json['lcp_nap_port'] ?? '').toString().trim();
    final combo = rawCombo.isNotEmpty ? rawCombo : '$lcpNap $port'.trim();
    final used = json['isUsed'] == true ||
        json['is_used'] == true ||
        json['disabled'] == true;
    final availableRaw = json['isAvailable'] ?? json['is_available'];
    final available = availableRaw is bool ? availableRaw && !used : !used;
    final isDisabled = json['disabled'] == true || used || !available;

    return PortCheckResult(
      lcp: lcp,
      nap: nap,
      port: port,
      lcpNap: lcpNap,
      lcpNapPort: combo,
      isUsed: used,
      isAvailable: !isDisabled,
      disabled: isDisabled,
      billingStatus: _cleanText(json['billingStatus'] ?? json['billing_status']),
      billingStatusCode: _cleanText(
        json['billingStatusCode'] ?? json['billing_status_code'],
      ),
      fromLiveGateway: fromLiveGateway,
    );
  }
}

class PortAvailabilityService {
  static final PortAvailabilityService instance =
      PortAvailabilityService._internal();

  AppDatabase? _database;
  PowerSyncGatewayClient _gateway;
  LookupsSyncService? _lookupsSyncService;
  SecureStorageService _storage;
  AuthService? _authService;
  final Duration _liveTimeout;
  final bool Function() _isOnline;

  PortAvailabilityService._internal()
      : _gateway = PowerSyncGatewayClient(),
        _storage = SecureStorageService.instance,
        _liveTimeout = const Duration(seconds: 4),
        _isOnline = _defaultIsOnline;

  PortAvailabilityService.custom({
    AppDatabase? database,
    PowerSyncGatewayClient? gatewayClient,
    LookupsSyncService? lookupsSyncService,
    SecureStorageService? storage,
    AuthService? authService,
    Duration liveTimeout = const Duration(seconds: 4),
    bool Function()? isOnline,
  })  : _database = database,
        _gateway = gatewayClient ?? PowerSyncGatewayClient(),
        _lookupsSyncService = lookupsSyncService,
        _storage = storage ?? SecureStorageService.instance,
        _authService = authService,
        _liveTimeout = liveTimeout,
        _isOnline = isOnline ?? _defaultIsOnline;

  void attach({
    AppDatabase? database,
    LookupsSyncService? lookupsSyncService,
    PowerSyncGatewayClient? gatewayClient,
    SecureStorageService? storage,
    AuthService? authService,
  }) {
    if (database != null) _database = database;
    if (lookupsSyncService != null) _lookupsSyncService = lookupsSyncService;
    if (gatewayClient != null) _gateway = gatewayClient;
    if (storage != null) _storage = storage;
    if (authService != null) _authService = authService;
  }

  static bool _defaultIsOnline() {
    final conn = NetworkConnectivityService.instance;
    if (!conn.isInitialized) return true;
    return conn.isConnected;
  }

  static bool samePort(String? a, String? b) {
    final cleanA = a?.trim() ?? '';
    final cleanB = b?.trim() ?? '';
    if (cleanA.isEmpty || cleanB.isEmpty) return false;
    final numA = parsePortNumber(cleanA);
    final numB = parsePortNumber(cleanB);
    if (numA != null && numB != null) return numA == numB;
    return cleanA.toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '') ==
        cleanB.toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '');
  }

  /// Generates normalized case-insensitive label variants so "LCP 1", "LCP 01", and "LCP 001" match reliably.
  static Set<String> labelVariants(String raw, String prefix) {
    final clean = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) return const {};
    final variants = <String>{clean};
    final p = prefix.toLowerCase();
    final match = RegExp('^$p[\\s\\-_]*0*(\\d+)\$').firstMatch(clean);
    if (match != null) {
      final n = int.tryParse(match.group(1)!);
      if (n != null && n > 0) {
        final s2 = n.toString().padLeft(2, '0');
        final s3 = n.toString().padLeft(3, '0');
        variants.add('$p $n');
        variants.add('$p $s2');
        variants.add('$p $s3');
        variants.add('$p-$n');
        variants.add('$p-$s3');
      }
    }
    return variants;
  }

  Future<String?> _readBearerToken() async {
    final gw =
        (await _storage.read(AppConstants.keyPowerSyncGatewayToken))?.trim() ??
            '';
    if (gw.isNotEmpty) return gw;
    final jwt = (await _storage.getToken())?.trim() ?? '';
    return jwt.isNotEmpty ? jwt : null;
  }

  Future<bool> refreshUsedPorts({bool ignoreEtag = false}) async {
    final syncSvc = _lookupsSyncService;
    if (syncSvc == null) return false;
    return syncSvc.refreshUsedPorts(ignoreEtag: ignoreEtag);
  }

  Future<BoxPortAvailability?> getPortsForBox({
    required String lcp,
    required String nap,
  }) async {
    final cleanLcp = lcp.trim();
    final cleanNap = nap.trim();
    if (cleanLcp.isEmpty || cleanNap.isEmpty) return null;

    if (_isOnline() && _gateway.hasBaseUrl) {
      final token = await _readBearerToken();
      if (token != null) {
        try {
          final json = await _fetchBoxWithRetry(
            bearerToken: token,
            lcp: cleanLcp,
            nap: cleanNap,
          );
          if (json != null) {
            return BoxPortAvailability.fromJson(json, fromLiveGateway: true);
          }
        } catch (_) {
          // Timeout, 503, or offline transitions cleanly to SQLite fallback below.
        }
      }
    }

    return _getPortsForBoxOffline(lcp: cleanLcp, nap: cleanNap);
  }

  Future<PortCheckResult?> checkPortAvailable({
    required String lcp,
    required String nap,
    required String port,
  }) async {
    final cleanLcp = lcp.trim();
    final cleanNap = nap.trim();
    final cleanPort = port.trim();
    if (cleanLcp.isEmpty || cleanNap.isEmpty || cleanPort.isEmpty) return null;

    if (_isOnline() && _gateway.hasBaseUrl) {
      final token = await _readBearerToken();
      if (token != null) {
        try {
          final json = await _checkPortWithRetry(
            bearerToken: token,
            lcp: cleanLcp,
            nap: cleanNap,
            port: cleanPort,
          );
          if (json != null) {
            return PortCheckResult.fromJson(json, fromLiveGateway: true);
          }
        } catch (_) {
          // Timeout, 503, or offline falls back to local SQLite used_ports.
        }
      }
    }

    return _checkPortOffline(lcp: cleanLcp, nap: cleanNap, port: cleanPort);
  }

  Future<Map<String, dynamic>?> _fetchBoxWithRetry({
    required String bearerToken,
    required String lcp,
    required String nap,
  }) async {
    try {
      return await _gateway.fetchPortAvailability(
        bearerToken: bearerToken,
        lcp: lcp,
        nap: nap,
        timeout: _liveTimeout,
      );
    } on PowerSyncUploadException catch (e) {
      if (!e.isUnauthorized || _authService == null) rethrow;
      final refreshed = await _authService!.refreshGatewaySession();
      final nextToken = refreshed?.sessionToken.trim() ?? '';
      if (nextToken.isEmpty) rethrow;
      return _gateway.fetchPortAvailability(
        bearerToken: nextToken,
        lcp: lcp,
        nap: nap,
        timeout: _liveTimeout,
      );
    }
  }

  Future<Map<String, dynamic>?> _checkPortWithRetry({
    required String bearerToken,
    required String lcp,
    required String nap,
    required String port,
  }) async {
    try {
      return await _gateway.checkPortAvailability(
        bearerToken: bearerToken,
        lcp: lcp,
        nap: nap,
        port: port,
        timeout: _liveTimeout,
      );
    } on PowerSyncUploadException catch (e) {
      if (!e.isUnauthorized || _authService == null) rethrow;
      final refreshed = await _authService!.refreshGatewaySession();
      final nextToken = refreshed?.sessionToken.trim() ?? '';
      if (nextToken.isEmpty) rethrow;
      return _gateway.checkPortAvailability(
        bearerToken: nextToken,
        lcp: lcp,
        nap: nap,
        port: port,
        timeout: _liveTimeout,
      );
    }
  }

  Future<List<Map<String, Object?>>> _queryUsedRows(
    AppDatabase db,
    String lcp,
    String nap,
  ) {
    final lcpVars = labelVariants(lcp, 'lcp').toList();
    final napVars = labelVariants(nap, 'nap').toList();
    final comboVars = <String>[
      for (final l in lcpVars)
        for (final n in napVars) '$l $n',
    ];
    final lcpPlaceholders = List.filled(lcpVars.length, '?').join(', ');
    final napPlaceholders = List.filled(napVars.length, '?').join(', ');
    final comboPlaceholders = List.filled(comboVars.length, '?').join(', ');

    final sql = 'SELECT lcp, nap, port, lcp_nap, lcp_nap_port, billing_status, billing_status_code '
        'FROM used_ports '
        'WHERE (LOWER(TRIM(COALESCE(lcp, \'\'))) IN ($lcpPlaceholders) '
        'AND LOWER(TRIM(COALESCE(nap, \'\'))) IN ($napPlaceholders)) '
        'OR LOWER(TRIM(COALESCE(lcp_nap, \'\'))) IN ($comboPlaceholders)';

    return db.getAll(sql, [...lcpVars, ...napVars, ...comboVars]);
  }

  Future<int> _queryBoxPortTotal(
    AppDatabase db,
    String lcp,
    String nap,
  ) async {
    final lcpVars = labelVariants(lcp, 'lcp').toList();
    final napVars = labelVariants(nap, 'nap').toList();
    final comboVars = <String>[
      for (final l in lcpVars)
        for (final n in napVars) '$l $n',
    ];
    final lcpPlaceholders = List.filled(lcpVars.length, '?').join(', ');
    final napPlaceholders = List.filled(napVars.length, '?').join(', ');
    final comboPlaceholders = List.filled(comboVars.length, '?').join(', ');

    final sql = 'SELECT port_total FROM lcp_nap_locations '
        'WHERE (LOWER(TRIM(COALESCE(lcp, \'\'))) IN ($lcpPlaceholders) '
        'AND LOWER(TRIM(COALESCE(nap, \'\'))) IN ($napPlaceholders)) '
        'OR LOWER(TRIM(COALESCE(lcp_nap, \'\'))) IN ($comboPlaceholders) '
        'ORDER BY CAST(id AS INTEGER) ASC LIMIT 1';

    final row = await db.getOptional(sql, [...lcpVars, ...napVars, ...comboVars]);
    final rawTotal = row == null ? null : rowIntOrNull(row['port_total']);
    if (rawTotal == null || rawTotal <= 0 || rawTotal > 16) return 16;
    return rawTotal;
  }

  Future<Map<int, String>> _queryCatalogPortNames(AppDatabase db) async {
    final rows = await db.getAll('SELECT name FROM ports ORDER BY name ASC');
    final map = <int, String>{};
    for (final row in rows) {
      final name = rowText(row['name'])?.trim() ?? '';
      final num = parsePortNumber(name);
      if (num != null && name.isNotEmpty) {
        map.putIfAbsent(num, () => name);
      }
    }
    return map;
  }

  Future<BoxPortAvailability?> _getPortsForBoxOffline({
    required String lcp,
    required String nap,
  }) async {
    final db = _database;
    if (db == null) return null;

    final usedRows = await _queryUsedRows(db, lcp, nap);
    final boxTotal = await _queryBoxPortTotal(db, lcp, nap);
    final catalogNames = await _queryCatalogPortNames(db);

    final usedByNum = <int, Map<String, Object?>>{};
    final extraUsed = <Map<String, Object?>>[];
    var maxUsedNum = 0;

    for (final row in usedRows) {
      final rawPort = rowText(row['port'])?.trim() ??
          rowText(row['lcp_nap_port'])?.trim() ??
          '';
      final n = parsePortNumber(rawPort);
      if (n != null && n > 0) {
        if (n > maxUsedNum) maxUsedNum = n;
        usedByNum.putIfAbsent(n, () => row);
      } else if (rawPort.isNotEmpty) {
        extraUsed.add(row);
      }
    }

    final effectiveTotal =
        (boxTotal <= 8 && maxUsedNum > 8) ? 16 : boxTotal;
    final combinedLcpNap = '$lcp $nap'.trim();
    final items = <PortStatusItem>[];

    for (var n = 1; n <= effectiveTotal; n++) {
      final usedRow = usedByNum.remove(n);
      final portLabel = catalogNames[n] ??
          (usedRow != null ? rowText(usedRow['port'])?.trim() : null) ??
          'PORT ${n.toString().padLeft(3, '0')}';
      final isUsed = usedRow != null;
      final combo = (usedRow != null
              ? rowText(usedRow['lcp_nap_port'])?.trim()
              : null) ??
          '$combinedLcpNap $portLabel'.trim();
      items.add(
        PortStatusItem(
          port: portLabel,
          lcpNapPort: combo,
          isUsed: isUsed,
          isAvailable: !isUsed,
          disabled: isUsed,
          billingStatus: usedRow == null
              ? null
              : _cleanText(usedRow['billing_status']),
          billingStatusCode: usedRow == null
              ? null
              : _cleanText(usedRow['billing_status_code']),
        ),
      );
    }

    // Keep any extra or out-of-range occupied rows visible and disabled too.
    final remainingEntries = usedByNum.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    for (final entry in remainingEntries) {
      final row = entry.value;
      final portLabel = rowText(row['port'])?.trim() ??
          'PORT ${entry.key.toString().padLeft(3, '0')}';
      final combo =
          rowText(row['lcp_nap_port'])?.trim() ?? '$combinedLcpNap $portLabel'.trim();
      items.add(
        PortStatusItem(
          port: portLabel,
          lcpNapPort: combo,
          isUsed: true,
          isAvailable: false,
          disabled: true,
          billingStatus: _cleanText(row['billing_status']),
          billingStatusCode: _cleanText(row['billing_status_code']),
        ),
      );
    }
    for (final row in extraUsed) {
      final portLabel = rowText(row['port'])?.trim() ?? '';
      if (portLabel.isEmpty) continue;
      final combo =
          rowText(row['lcp_nap_port'])?.trim() ?? '$combinedLcpNap $portLabel'.trim();
      items.add(
        PortStatusItem(
          port: portLabel,
          lcpNapPort: combo,
          isUsed: true,
          isAvailable: false,
          disabled: true,
          billingStatus: _cleanText(row['billing_status']),
          billingStatusCode: _cleanText(row['billing_status_code']),
        ),
      );
    }

    final usedCount = items.where((p) => p.disabled).length;
    final availableCount = items.where((p) => !p.disabled).length;
    return BoxPortAvailability(
      lcp: lcp,
      nap: nap,
      lcpNap: combinedLcpNap,
      boxPortTotal: boxTotal,
      portTotal: items.length,
      usedCount: usedCount,
      availableCount: availableCount,
      isFull: availableCount == 0,
      ports: items,
      fromLiveGateway: false,
    );
  }

  Future<PortCheckResult?> _checkPortOffline({
    required String lcp,
    required String nap,
    required String port,
  }) async {
    final db = _database;
    if (db == null) return null;

    final usedRows = await _queryUsedRows(db, lcp, nap);
    Map<String, Object?>? matchedRow;
    for (final row in usedRows) {
      final rowPort = rowText(row['port'])?.trim() ?? '';
      final rowCombo = rowText(row['lcp_nap_port'])?.trim() ?? '';
      final trailingComboPort = RegExp(
        r'port\s*[-_]*\s*\d+\s*$',
        caseSensitive: false,
      ).firstMatch(rowCombo)?.group(0);
      final targetComboCompact = '$lcp $nap $port'
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[\s\-_]+'), '');
      final rowComboCompact =
          rowCombo.toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '');
      if (samePort(rowPort, port) ||
          (trailingComboPort != null && samePort(trailingComboPort, port)) ||
          (rowComboCompact.isNotEmpty &&
              rowComboCompact == targetComboCompact)) {
        matchedRow = row;
        break;
      }
    }

    final lcpNap = '$lcp $nap'.trim();
    final isUsed = matchedRow != null;
    return PortCheckResult(
      lcp: lcp,
      nap: nap,
      port: port,
      lcpNap: lcpNap,
      lcpNapPort: (matchedRow != null
              ? rowText(matchedRow['lcp_nap_port'])?.trim()
              : null) ??
          '$lcpNap $port'.trim(),
      isUsed: isUsed,
      isAvailable: !isUsed,
      disabled: isUsed,
      billingStatus: matchedRow == null
          ? null
          : _cleanText(matchedRow['billing_status']),
      billingStatusCode: matchedRow == null
          ? null
          : _cleanText(matchedRow['billing_status_code']),
      fromLiveGateway: false,
    );
  }
}
