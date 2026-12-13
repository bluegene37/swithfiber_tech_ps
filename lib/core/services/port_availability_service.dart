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
        // Gene - Dec, 13, 2026: include two-digit dash variant so LCP-01 matches LCP 01
        variants.add('$p-$s2');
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

  /*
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
  */
  // Gene - Dec, 13, 2026: include ports claimed in synced/offline JO reports and SO relocations alongside used_ports
  Future<BoxPortAvailability?> getPortsForBox({
    required String lcp,
    required String nap,
    int? excludeJobOrderId,
    int? excludeServiceOrderId,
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
            final live = BoxPortAvailability.fromJson(
              json,
              fromLiveGateway: true,
            );
            return await _mergeLocalOrderPortsIntoBox(
              live,
              lcp: cleanLcp,
              nap: cleanNap,
              excludeJobOrderId: excludeJobOrderId,
              excludeServiceOrderId: excludeServiceOrderId,
            );
          }
        } catch (_) {
          // Timeout, 503, or offline falls back to local SQLite lookup tables.
        }
      }
    }

    return _getPortsForBoxOffline(
      lcp: cleanLcp,
      nap: cleanNap,
      excludeJobOrderId: excludeJobOrderId,
      excludeServiceOrderId: excludeServiceOrderId,
    );
  }

  Future<PortCheckResult?> checkPortAvailable({
    required String lcp,
    required String nap,
    required String port,
    int? excludeJobOrderId,
    int? excludeServiceOrderId,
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
            final live = PortCheckResult.fromJson(json, fromLiveGateway: true);
            if (!live.disabled && _database != null) {
              final localRows = await _queryLocalOrderUsedPorts(
                _database!,
                cleanLcp,
                cleanNap,
                excludeJobOrderId: excludeJobOrderId,
                excludeServiceOrderId: excludeServiceOrderId,
              );
              final matched = _findMatchingRowByPort(
                localRows,
                lcp: cleanLcp,
                nap: cleanNap,
                port: cleanPort,
              );
              if (matched != null) {
                return PortCheckResult(
                  lcp: live.lcp.isNotEmpty ? live.lcp : cleanLcp,
                  nap: live.nap.isNotEmpty ? live.nap : cleanNap,
                  port: live.port.isNotEmpty ? live.port : cleanPort,
                  lcpNap: live.lcpNap.isNotEmpty
                      ? live.lcpNap
                      : '$cleanLcp $cleanNap'.trim(),
                  lcpNapPort: rowText(matched['lcp_nap_port'])?.trim() ??
                      live.lcpNapPort,
                  isUsed: true,
                  isAvailable: false,
                  disabled: true,
                  billingStatus: _cleanText(matched['billing_status']),
                  billingStatusCode:
                      _cleanText(matched['billing_status_code']),
                  fromLiveGateway: true,
                );
              }
            }
            return live;
          }
        } catch (_) {
          // Timeout, 503, or offline falls back to local SQLite used_ports.
        }
      }
    }

    return _checkPortOffline(
      lcp: cleanLcp,
      nap: cleanNap,
      port: cleanPort,
      excludeJobOrderId: excludeJobOrderId,
      excludeServiceOrderId: excludeServiceOrderId,
    );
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

  static const Set<String> _inactiveJobStatuses = {
    'cancelled',
    'canceled',
    'failed',
    'rescheduled',
    'reschedule',
  };

  static const Set<String> _inactiveServiceStatuses = {
    'cancelled',
    'canceled',
    'failed',
  };

  static bool matchesLabelVariants(
    Iterable<String?> candidates,
    Set<String> targetVars,
    String prefix,
  ) {
    if (targetVars.isEmpty) return false;
    for (final raw in candidates) {
      final clean = raw?.trim() ?? '';
      if (clean.isEmpty || clean == '0') continue;
      final vars = labelVariants(clean, prefix);
      if (vars.any(targetVars.contains)) return true;
      final numericId = int.tryParse(clean);
      if (numericId != null && numericId > 0) {
        final paddedVars = labelVariants('$prefix $numericId', prefix);
        if (paddedVars.any(targetVars.contains)) return true;
      }
    }
    return false;
  }

  static String? _pickNonZeroPort(String? primary, String? fallback) {
    final first = primary?.trim() ?? '';
    if (first.isNotEmpty && first != '0') return first;
    final second = fallback?.trim() ?? '';
    if (second.isNotEmpty && second != '0') return second;
    return null;
  }

  // Gene - Dec, 13, 2026: read ports claimed by local job_orders reports and service_orders relocations
  Future<List<Map<String, Object?>>> _queryLocalOrderUsedPorts(
    AppDatabase db,
    String lcp,
    String nap, {
    int? excludeJobOrderId,
    int? excludeServiceOrderId,
  }) async {
    final lcpVars = labelVariants(lcp, 'lcp');
    final napVars = labelVariants(nap, 'nap');
    if (lcpVars.isEmpty || napVars.isEmpty) return const [];

    final results = <Map<String, Object?>>[];
    final combined = '$lcp $nap'.trim();

    try {
      final joRows = await db.getAll(
        "SELECT id, lcp, lcp_id, nap, nap_id, port, port_id, status, onsite_status "
        "FROM job_orders "
        "WHERE COALESCE(TRIM(port), '') != '' OR COALESCE(TRIM(port_id), '') != ''",
      );
      for (final row in joRows) {
        final id = rowInt(row['id']);
        if (excludeJobOrderId != null && id == excludeJobOrderId) continue;
        final status = (rowText(row['status']) ?? '').trim().toLowerCase();
        final onsite =
            (rowText(row['onsite_status']) ?? '').trim().toLowerCase();
        if (_inactiveJobStatuses.contains(status) ||
            _inactiveJobStatuses.contains(onsite)) {
          continue;
        }
        final lcpMatched = matchesLabelVariants(
          [rowText(row['lcp']), rowText(row['lcp_id'])],
          lcpVars,
          'lcp',
        );
        if (!lcpMatched) continue;
        final napMatched = matchesLabelVariants(
          [rowText(row['nap']), rowText(row['nap_id'])],
          napVars,
          'nap',
        );
        if (!napMatched) continue;
        final portVal = _pickNonZeroPort(
          rowText(row['port']),
          rowText(row['port_id']),
        );
        if (portVal == null) continue;
        results.add({
          'lcp': lcp,
          'nap': nap,
          'port': portVal,
          'lcp_nap': combined,
          'lcp_nap_port': '$combined $portVal'.trim(),
          'billing_status': 'Assigned in Job Order',
          'billing_status_code': 'JO_ASSIGNED',
        });
      }
    } catch (_) {}

    try {
      final soRows = await db.getAll(
        "SELECT id, new_lcp, new_nap, new_port, support_status, visit_status "
        "FROM service_orders "
        "WHERE COALESCE(TRIM(new_port), '') != ''",
      );
      for (final row in soRows) {
        final id = rowInt(row['id']);
        if (excludeServiceOrderId != null && id == excludeServiceOrderId) {
          continue;
        }
        final support =
            (rowText(row['support_status']) ?? '').trim().toLowerCase();
        final visit = (rowText(row['visit_status']) ?? '').trim().toLowerCase();
        if (_inactiveServiceStatuses.contains(support) ||
            _inactiveServiceStatuses.contains(visit)) {
          continue;
        }
        final lcpMatched = matchesLabelVariants(
          [rowText(row['new_lcp'])],
          lcpVars,
          'lcp',
        );
        if (!lcpMatched) continue;
        final napMatched = matchesLabelVariants(
          [rowText(row['new_nap'])],
          napVars,
          'nap',
        );
        if (!napMatched) continue;
        final portVal = _pickNonZeroPort(rowText(row['new_port']), null);
        if (portVal == null) continue;
        results.add({
          'lcp': lcp,
          'nap': nap,
          'port': portVal,
          'lcp_nap': combined,
          'lcp_nap_port': '$combined $portVal'.trim(),
          'billing_status': 'Assigned in Service Order',
          'billing_status_code': 'SO_ASSIGNED',
        });
      }
    } catch (_) {}

    return results;
  }

  Future<BoxPortAvailability> _mergeLocalOrderPortsIntoBox(
    BoxPortAvailability base, {
    required String lcp,
    required String nap,
    int? excludeJobOrderId,
    int? excludeServiceOrderId,
  }) async {
    final db = _database;
    if (db == null) return base;
    final localRows = await _queryLocalOrderUsedPorts(
      db,
      lcp,
      nap,
      excludeJobOrderId: excludeJobOrderId,
      excludeServiceOrderId: excludeServiceOrderId,
    );
    if (localRows.isEmpty) return base;

    final updatedPorts = List<PortStatusItem>.from(base.ports);
    final combinedLcpNap =
        base.lcpNap.isNotEmpty ? base.lcpNap : '$lcp $nap'.trim();
    for (final row in localRows) {
      final rawPort = rowText(row['port'])?.trim() ?? '';
      if (rawPort.isEmpty) continue;
      final localStatus = _cleanText(row['billing_status']);
      final localCode = _cleanText(row['billing_status_code']);
      final idx = updatedPorts.indexWhere((p) => samePort(p.port, rawPort));
      if (idx >= 0) {
        final existing = updatedPorts[idx];
        if (!existing.disabled) {
          updatedPorts[idx] = PortStatusItem(
            port: existing.port,
            lcpNapPort: existing.lcpNapPort,
            isUsed: true,
            isAvailable: false,
            disabled: true,
            billingStatus: existing.billingStatus ?? localStatus,
            billingStatusCode: existing.billingStatusCode ?? localCode,
          );
        }
        continue;
      }

      final portNum = parsePortNumber(rawPort);
      // Expand 8-port boxes up to 16 if an active local report occupies port 9-16.
      if (portNum != null &&
          portNum > updatedPorts.length &&
          updatedPorts.length <= 8 &&
          portNum <= 16) {
        final catalogNames = await _queryCatalogPortNames(db);
        for (var n = updatedPorts.length + 1; n <= 16; n++) {
          final label =
              catalogNames[n] ?? 'PORT ${n.toString().padLeft(3, '0')}';
          final matchHere = n == portNum;
          updatedPorts.add(
            PortStatusItem(
              port: label,
              lcpNapPort: '$combinedLcpNap $label'.trim(),
              isUsed: matchHere,
              isAvailable: !matchHere,
              disabled: matchHere,
              billingStatus: matchHere ? localStatus : null,
              billingStatusCode: matchHere ? localCode : null,
            ),
          );
        }
      } else {
        updatedPorts.add(
          PortStatusItem(
            port: rawPort,
            lcpNapPort: rowText(row['lcp_nap_port'])?.trim() ??
                '$combinedLcpNap $rawPort'.trim(),
            isUsed: true,
            isAvailable: false,
            disabled: true,
            billingStatus: localStatus,
            billingStatusCode: localCode,
          ),
        );
      }
    }

    final usedCount = updatedPorts.where((p) => p.disabled).length;
    final availableCount = updatedPorts.where((p) => !p.disabled).length;
    return BoxPortAvailability(
      lcp: base.lcp,
      nap: base.nap,
      lcpNap: base.lcpNap,
      boxPortTotal: base.boxPortTotal,
      portTotal: updatedPorts.length,
      usedCount: usedCount,
      availableCount: availableCount,
      isFull: availableCount == 0,
      ports: updatedPorts,
      fromLiveGateway: base.fromLiveGateway,
    );
  }

  Map<String, Object?>? _findMatchingRowByPort(
    List<Map<String, Object?>> rows, {
    required String lcp,
    required String nap,
    required String port,
  }) {
    final targetComboCompact = '$lcp $nap $port'
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_]+'), '');
    for (final row in rows) {
      final rowPort = rowText(row['port'])?.trim() ?? '';
      final rowCombo = rowText(row['lcp_nap_port'])?.trim() ?? '';
      final trailingComboPort = RegExp(
        r'port\s*[-_]*\s*\d+\s*$',
        caseSensitive: false,
      ).firstMatch(rowCombo)?.group(0);
      final rowComboCompact =
          rowCombo.toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '');
      if (samePort(rowPort, port) ||
          (trailingComboPort != null && samePort(trailingComboPort, port)) ||
          (rowComboCompact.isNotEmpty &&
              rowComboCompact == targetComboCompact)) {
        return row;
      }
    }
    return null;
  }

  /*
  Future<BoxPortAvailability?> _getPortsForBoxOffline({
    required String lcp,
    required String nap,
  }) async {
    final db = _database;
    if (db == null) return null;

    final usedRows = await _queryUsedRows(db, lcp, nap);
  */
  Future<BoxPortAvailability?> _getPortsForBoxOffline({
    required String lcp,
    required String nap,
    int? excludeJobOrderId,
    int? excludeServiceOrderId,
  }) async {
    final db = _database;
    if (db == null) return null;

    final billingUsedRows = await _queryUsedRows(db, lcp, nap);
    final localOrderRows = await _queryLocalOrderUsedPorts(
      db,
      lcp,
      nap,
      excludeJobOrderId: excludeJobOrderId,
      excludeServiceOrderId: excludeServiceOrderId,
    );
    // Keep used_ports rows first so billing statuses take priority over local orders.
    final usedRows = [...billingUsedRows, ...localOrderRows];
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

  /*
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
  */
  Future<PortCheckResult?> _checkPortOffline({
    required String lcp,
    required String nap,
    required String port,
    int? excludeJobOrderId,
    int? excludeServiceOrderId,
  }) async {
    final db = _database;
    if (db == null) return null;

    final billingUsedRows = await _queryUsedRows(db, lcp, nap);
    final localOrderRows = await _queryLocalOrderUsedPorts(
      db,
      lcp,
      nap,
      excludeJobOrderId: excludeJobOrderId,
      excludeServiceOrderId: excludeServiceOrderId,
    );
    final matchedRow = _findMatchingRowByPort(
      [...billingUsedRows, ...localOrderRows],
      lcp: lcp,
      nap: nap,
      port: port,
    );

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
