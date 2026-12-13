// Gene - Nov, 27, 2026: Dedicated HTTP client for the PowerSync Gateway (RS256 auth, token minting, unified upload batch, and multipart photo uploads).
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

// Gene - Dec, 13, 2026: import UserTeamSummary for v14 auth login and refresh teams list
import '../../features/teams/models/team_models.dart';
import '../constants/app_constants.dart';
// Gene - Dec, 13, 2026: import work clock session models for v2 REST gateway APIs
import '../database/models/work_clock_session.dart';
import '../database/sql_values.dart';
import '../network/api_client.dart';
// Gene - Dec, 11, 2026: resolve active Staging/Live gateway URL dynamically from AppEnvironment
import '../utils/app_environment.dart';
// Gene - Nov, 28, 2026: Added dio validateStatus support and PowerSync v12 lookups/refresh/conflict/timing contracts.

/// Response payload from `GET /api/sync/lookups`.
class GatewayLookupsResult {
  final bool isNotModified;
  final String? etag;
  final DateTime? fetchedAt;
  final Map<String, String> tableEtags;
  final Map<String, List<Map<String, dynamic>>> tables;

  const GatewayLookupsResult({
    this.isNotModified = false,
    this.etag,
    this.fetchedAt,
    this.tableEtags = const {},
    this.tables = const {},
  });

  factory GatewayLookupsResult.fromJson(
    Map<String, dynamic> json, {
    String? headerEtag,
  }) {
    final rawTableEtags = json['tableEtags'];
    final parsedEtags = <String, String>{};
    if (rawTableEtags is Map) {
      rawTableEtags.forEach((k, v) {
        if (v != null) parsedEtags[k.toString()] = v.toString();
      });
    }
    final rawTables = json['tables'];
    final parsedTables = <String, List<Map<String, dynamic>>>{};
    if (rawTables is Map) {
      rawTables.forEach((tableName, rows) {
        if (rows is List) {
          parsedTables[tableName.toString()] = [
            for (final r in rows)
              if (r is Map<String, dynamic>)
                r
              else if (r is Map)
                Map<String, dynamic>.from(r),
          ];
        }
      });
    }
    final rawFetched = json['fetchedAt'] ?? json['fetched_at'];
    final bodyEtag = json['etag']?.toString().trim();
    return GatewayLookupsResult(
      isNotModified: false,
      etag: (bodyEtag != null && bodyEtag.isNotEmpty)
          ? bodyEtag
          : headerEtag?.trim(),
      // Gene - Nov, 28, 2026: Preserve Asia/Manila local ISO lookup timestamps without applying a UTC offset.
      fetchedAt: parseManilaLocalDate(rawFetched),
      tableEtags: parsedEtags,
      tables: parsedTables,
    );
  }
}

/*
/// PowerSync token payload returned by `GET /api/Auth/powersync-token` or
/// nested under `powersync` in `POST /api/Auth/login`.
class PowerSyncTokenResult {
  final String token;
  final String userId;
  final String endpoint;
  final DateTime? expiresAt;

  const PowerSyncTokenResult({
    required this.token,
    required this.userId,
    required this.endpoint,
    this.expiresAt,
  });

  factory PowerSyncTokenResult.fromJson(Map<String, dynamic> json) {
    final rawToken = (json['token'] ?? '').toString().trim();
    final rawUserId = (json['userId'] ?? json['user_id'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final rawEndpoint = (json['endpoint'] ?? '').toString().trim();
    final rawExp = json['expiresAt'] ?? json['expires_at'];
    return PowerSyncTokenResult(
      token: rawToken,
      userId: rawUserId,
      endpoint: rawEndpoint,
      expiresAt: rawExp == null ? null : DateTime.tryParse(rawExp.toString()),
    );
  }
}

/// Gateway login response returned by `POST /api/Auth/login`.
class GatewayLoginResult {
  final Map<String, dynamic> rawJson;
  final String? email;
  final String sessionToken;
  final DateTime? tokenExpiresAt;
  final PowerSyncTokenResult? powerSync;

  const GatewayLoginResult({
    required this.rawJson,
    required this.email,
    required this.sessionToken,
    this.tokenExpiresAt,
    this.powerSync,
  });

  factory GatewayLoginResult.fromJson(Map<String, dynamic> json) {
    String? emailStr = json['email']?.toString().trim();
    if ((emailStr == null || emailStr.isEmpty) &&
        json['user'] is Map<String, dynamic>) {
      emailStr =
          (json['user'] as Map<String, dynamic>)['email']?.toString().trim();
    }
    final normalizedEmail = (emailStr != null && emailStr.isNotEmpty)
        ? emailStr.toLowerCase()
        : null;

    final sessionToken =
        (json['token'] ?? json['accessToken'] ?? '').toString().trim();
    final expRaw = json['tokenExpiresAt'] ?? json['token_expires_at'];
    final psMap = json['powersync'];

    return GatewayLoginResult(
      rawJson: json,
      email: normalizedEmail,
      sessionToken: sessionToken,
      tokenExpiresAt:
          expRaw == null ? null : DateTime.tryParse(expRaw.toString()),
      powerSync: psMap is Map<String, dynamic>
          ? PowerSyncTokenResult.fromJson(psMap)
          : (psMap is Map
              ? PowerSyncTokenResult.fromJson(Map<String, dynamic>.from(psMap))
              : null),
    );
  }
}
*/
// Gene - Dec, 13, 2026: parse powersync.numericUserId and auth teams from v14 login and refresh responses
class PowerSyncTokenResult {
  final String token;
  final String userId;
  final int? numericUserId;
  final String endpoint;
  final DateTime? expiresAt;

  const PowerSyncTokenResult({
    required this.token,
    required this.userId,
    this.numericUserId,
    required this.endpoint,
    this.expiresAt,
  });

  factory PowerSyncTokenResult.fromJson(Map<String, dynamic> json) {
    final rawToken = (json['token'] ?? '').toString().trim();
    final rawUserId = (json['userId'] ?? json['user_id'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final numericId =
        rowIntOrNull(json['numericUserId'] ?? json['numeric_user_id']);
    final rawEndpoint = (json['endpoint'] ?? '').toString().trim();
    final rawExp = json['expiresAt'] ?? json['expires_at'];
    return PowerSyncTokenResult(
      token: rawToken,
      userId: rawUserId,
      numericUserId: (numericId != null && numericId > 0) ? numericId : null,
      endpoint: rawEndpoint,
      expiresAt: rawExp == null ? null : DateTime.tryParse(rawExp.toString()),
    );
  }
}

/// Gateway login response returned by `POST /api/Auth/login`.
class GatewayLoginResult {
  final Map<String, dynamic> rawJson;
  final String? email;
  final String sessionToken;
  final DateTime? tokenExpiresAt;
  final PowerSyncTokenResult? powerSync;
  final List<UserTeamSummary> teams;

  const GatewayLoginResult({
    required this.rawJson,
    required this.email,
    required this.sessionToken,
    this.tokenExpiresAt,
    this.powerSync,
    this.teams = const [],
  });

  factory GatewayLoginResult.fromJson(Map<String, dynamic> json) {
    String? emailStr = json['email']?.toString().trim();
    if ((emailStr == null || emailStr.isEmpty) &&
        json['user'] is Map<String, dynamic>) {
      emailStr =
          (json['user'] as Map<String, dynamic>)['email']?.toString().trim();
    }
    final normalizedEmail = (emailStr != null && emailStr.isNotEmpty)
        ? emailStr.toLowerCase()
        : null;

    final sessionToken =
        (json['token'] ?? json['accessToken'] ?? '').toString().trim();
    final expRaw = json['tokenExpiresAt'] ?? json['token_expires_at'];
    final psMap = json['powersync'];
    final rawTeams = json['teams'] ??
        (json['user'] is Map ? (json['user'] as Map)['teams'] : null);
    final parsedTeams = <UserTeamSummary>[
      if (rawTeams is List)
        for (final item in rawTeams)
          if (item is Map<String, dynamic>)
            UserTeamSummary.fromJson(item)
          else if (item is Map)
            UserTeamSummary.fromJson(Map<String, dynamic>.from(item)),
    ];

    return GatewayLoginResult(
      rawJson: json,
      email: normalizedEmail,
      sessionToken: sessionToken,
      tokenExpiresAt:
          expRaw == null ? null : DateTime.tryParse(expRaw.toString()),
      powerSync: psMap is Map<String, dynamic>
          ? PowerSyncTokenResult.fromJson(psMap)
          : (psMap is Map
              ? PowerSyncTokenResult.fromJson(Map<String, dynamic>.from(psMap))
              : null),
      teams: parsedTeams,
    );
  }
}

/// HTTP failure raised by [PowerSyncGatewayClient].
class PowerSyncUploadException implements Exception {
  final int? statusCode;
  final String message;
  // Gene - Nov, 28, 2026: Added errorCode and retryAfterSeconds to surface PowerSync v13 429 RATE_LIMITED and 403 NOT_ASSIGNED gateway errors cleanly.
  final String? errorCode;
  final int? retryAfterSeconds;
  final String? requestMethod;
  final String? requestUrl;
  final dynamic requestBody;
  final dynamic responseBody;

  const PowerSyncUploadException({
    this.statusCode,
    required this.message,
    this.errorCode,
    this.retryAfterSeconds,
    this.requestMethod,
    this.requestUrl,
    this.requestBody,
    this.responseBody,
  });

  /// True for HTTP 401 Unauthorized, triggering a PowerSync token refresh.
  bool get isUnauthorized => statusCode == 401;

  bool get isRateLimited => statusCode == 429 || errorCode == 'RATE_LIMITED';

  // Gene - Dec, 13, 2026: treat offline, timeout, and 5xx responses as transient retryable errors
  bool get isTransient =>
      statusCode == null ||
      statusCode == 408 ||
      statusCode == 500 ||
      statusCode == 502 ||
      statusCode == 503 ||
      statusCode == 504;

  bool get isNotAssigned =>
      statusCode == 403 && (errorCode == null || errorCode == 'NOT_ASSIGNED');

  // Gene - Dec, 13, 2026: expose 403 USER_MISMATCH and 409 activeSession for work clock conflicts
  bool get isForbidden => statusCode == 403;

  bool get isUserMismatch =>
      statusCode == 403 && errorCode == 'USER_MISMATCH';

  // Gene - Nov, 28, 2026: Identify non-blocking 409 Conflict responses (REASSIGNED / CANCELLED) and expose parsed serverRecord metadata.
  bool get isConflict => statusCode == 409;

  Map<String, dynamic>? get _responseMap => _asMapStatic(responseBody);

  String get conflictCode => (_responseMap?['code'] ?? errorCode ?? 'CONFLICT')
      .toString()
      .trim()
      .toUpperCase();

  Map<String, dynamic>? get serverRecord =>
      _asMapStatic(_responseMap?['serverRecord']);

  Map<String, dynamic>? get activeSession =>
      _asMapStatic(_responseMap?['activeSession']);

  String? get conflictAssignedEmail =>
      _responseMap?['assignedEmail']?.toString().trim();

  String? get conflictServerStatus =>
      _responseMap?['serverStatus']?.toString().trim();

  static Map<String, dynamic>? _asMapStatic(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  /// True for permanent client-side 4xx rejections (excluding 401/408/409/429)
  /// that should be logged and cleared from `ps_crud` rather than blocking the queue.
  bool get isPermanent =>
      statusCode != null &&
      statusCode! >= 400 &&
      statusCode! < 500 &&
      statusCode != 401 &&
      statusCode != 408 &&
      statusCode != 409 &&
      statusCode != 429;

  @override
  String toString() => statusCode != null
      ? 'PowerSyncUploadException($statusCode): $message'
      : 'PowerSyncUploadException: $message';
}

/// Client communicating with the self-hosted PowerSync Gateway (`:8081`).
/*
class PowerSyncGatewayClient {
  final String _baseUrl;
  final Dio _dio;
  final bool _customDio;

  PowerSyncGatewayClient({
    String? baseUrl,
    Dio? dio,
  })  : _baseUrl = _normalizeBaseUrl(
          baseUrl ?? AppConstants.defaultPowerSyncGatewayUrl,
        ),
        _customDio = dio != null,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout:
                    const Duration(milliseconds: AppConstants.connectTimeout),
                receiveTimeout:
                    const Duration(milliseconds: AppConstants.receiveTimeout),
                headers: const {'Accept': 'application/json'},
              ),
            );

  static String _normalizeBaseUrl(String raw) {
    var s = raw.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.toLowerCase().endsWith('/api')) {
      s = s.substring(0, s.length - 4);
      while (s.endsWith('/')) {
        s = s.substring(0, s.length - 1);
      }
    }
    return s;
  }

  /// Normalized base origin without trailing `/` or `/api`.
  String get baseUrl => _baseUrl;

  /// Whether a PowerSync Gateway URL is configured.
  bool get hasBaseUrl => _baseUrl.isNotEmpty;

  String _endpoint(String path) {
    if (!hasBaseUrl) {
      throw const PowerSyncUploadException(
        message: 'PowerSync Gateway URL is not configured.',
      );
    }
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final apiPath = cleanPath.toLowerCase().startsWith('/api/') ||
            cleanPath.toLowerCase() == '/api'
        ? cleanPath
        : '/api$cleanPath';
    return '$_baseUrl$apiPath';
  }
*/
// Gene - Dec, 11, 2026: resolve gateway base URL dynamically from AppEnvironment unless overridden in tests
class PowerSyncGatewayClient {
  final String? _explicitBaseUrl;
  final Dio _dio;
  final bool _customDio;

  PowerSyncGatewayClient({
    String? baseUrl,
    Dio? dio,
  })  : _explicitBaseUrl = baseUrl != null ? _normalizeBaseUrl(baseUrl) : null,
        _customDio = dio != null,
        /*
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout:
                    const Duration(milliseconds: AppConstants.connectTimeout),
                receiveTimeout:
                    const Duration(milliseconds: AppConstants.receiveTimeout),
                headers: const {'Accept': 'application/json'},
              ),
            );
        */
        // Gene - Dec, 13, 2026: enable gzip requests and automatic HTTP gzip decompression by default
        _dio = dio ?? _createDefaultDio();

  static Dio _createDefaultDio() {
    final client = Dio(
      BaseOptions(
        connectTimeout:
            const Duration(milliseconds: AppConstants.connectTimeout),
        receiveTimeout:
            const Duration(milliseconds: AppConstants.receiveTimeout),
        headers: const {
          'Accept': 'application/json',
          'Accept-Encoding': 'gzip',
        },
      ),
    );
    client.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final httpClient = HttpClient();
        httpClient.autoUncompress = true;
        return httpClient;
      },
    );
    return client;
  }

  static String _normalizeBaseUrl(String raw) {
    var s = raw.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.toLowerCase().endsWith('/api')) {
      s = s.substring(0, s.length - 4);
      while (s.endsWith('/')) {
        s = s.substring(0, s.length - 1);
      }
    }
    return s;
  }

  /// Normalized base origin without trailing `/` or `/api`.
  String get baseUrl =>
      _explicitBaseUrl ??
      _normalizeBaseUrl(AppEnvironment.instance.activePowerSyncGatewayUrl);

  /// Whether a PowerSync Gateway URL is configured.
  bool get hasBaseUrl => baseUrl.isNotEmpty;

  String _endpoint(String path) {
    final currentBase = baseUrl;
    if (currentBase.isEmpty) {
      throw const PowerSyncUploadException(
        message: 'PowerSync Gateway URL is not configured.',
      );
    }
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final apiPath = cleanPath.toLowerCase().startsWith('/api/') ||
            cleanPath.toLowerCase() == '/api'
        ? cleanPath
        : '/api$cleanPath';
    return '$currentBase$apiPath';
  }

  void _guardNetwork(String method, String url) {
    if (!_customDio && ApiClient.isNetworkBlocked) {
      throw PowerSyncUploadException(
        message: 'Network access is disabled in tests',
        requestMethod: method,
        requestUrl: url,
      );
    }
  }

  /// Authenticates against `POST /api/Auth/login` on the Gateway.
  Future<GatewayLoginResult> login({
    required String username,
    required String password,
  }) async {
    final url = _endpoint('/api/Auth/login');
    _guardNetwork('POST', url);
    try {
      final response = await _dio.post<dynamic>(
        url,
        data: {
          'username': username.trim(),
          'password': password,
        },
        options: Options(contentType: 'application/json'),
      );
      final map = _asMap(response.data);
      if (map == null) {
        throw PowerSyncUploadException(
          statusCode: response.statusCode,
          message: 'Unexpected response from gateway login.',
          requestMethod: 'POST',
          requestUrl: url,
          responseBody: response.data,
        );
      }
      return GatewayLoginResult.fromJson(map);
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'POST', url: url);
    }
  }

  /// Mints or refreshes a short-lived RS256 PowerSync token via
  /// `GET /api/Auth/powersync-token`.
  Future<PowerSyncTokenResult> fetchPowerSyncToken({
    required String bearerToken,
  }) async {
    final url = _endpoint('/api/Auth/powersync-token');
    _guardNetwork('GET', url);
    try {
      final response = await _dio.get<dynamic>(
        url,
        options: Options(
          headers: {'Authorization': 'Bearer ${bearerToken.trim()}'},
        ),
      );
      final map = _asMap(response.data);
      if (map == null) {
        throw PowerSyncUploadException(
          statusCode: response.statusCode,
          message: 'Unexpected response from powersync-token endpoint.',
          requestMethod: 'GET',
          requestUrl: url,
          responseBody: response.data,
        );
      }
      final result = PowerSyncTokenResult.fromJson(map);
      if (result.token.isEmpty) {
        throw PowerSyncUploadException(
          statusCode: response.statusCode,
          message: 'Gateway returned an empty PowerSync token.',
          requestMethod: 'GET',
          requestUrl: url,
          responseBody: response.data,
        );
      }
      return result;
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'GET', url: url);
    }
  }

  /// Sends one or more PowerSync scalar CRUD operations to `POST /api/powersync/upload`.
  /*
  Future<void> uploadBatch({
    required List<Map<String, dynamic>> operations,
    required String bearerToken,
  }) async {
    if (operations.isEmpty) return;
    final url = _endpoint('/api/powersync/upload');
    _guardNetwork('POST', url);
    final body = {'operations': operations};
    try {
      await _dio.post<dynamic>(
        url,
        data: body,
        options: Options(
          contentType: 'application/json',
          headers: {'Authorization': 'Bearer ${bearerToken.trim()}'},
        ),
      );
    } on DioException catch (e) {
      throw _mapDioError(
        e,
        method: 'POST',
        url: url,
        requestBody: body,
      );
    }
  }
  */
  // Gene - Dec, 13, 2026: support optional Idempotency-Key header on /api/powersync/upload batch calls
  Future<void> uploadBatch({
    required List<Map<String, dynamic>> operations,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    if (operations.isEmpty) return;
    final url = _endpoint('/api/powersync/upload');
    _guardNetwork('POST', url);
    final body = {'operations': operations};
    try {
      await _dio.post<dynamic>(
        url,
        data: body,
        options: Options(
          contentType: 'application/json',
          headers: {
            'Authorization': 'Bearer ${bearerToken.trim()}',
            if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
              'Idempotency-Key': idempotencyKey.trim(),
          },
        ),
      );
    } on DioException catch (e) {
      throw _mapDioError(
        e,
        method: 'POST',
        url: url,
        requestBody: body,
      );
    }
  }

  /// Refreshes both session token and PowerSync RS256 token via `POST /api/Auth/refresh`.
  // Gene - Nov, 28, 2026: Added POST /api/Auth/refresh and GET /api/sync/lookups (with If-None-Match / 304) and authenticated sendTiming for PowerSync v12.
  Future<GatewayLoginResult> refreshSession({
    required String bearerToken,
  }) async {
    final url = _endpoint('/api/Auth/refresh');
    _guardNetwork('POST', url);
    try {
      final response = await _dio.post<dynamic>(
        url,
        options: Options(
          contentType: 'application/json',
          headers: {'Authorization': 'Bearer ${bearerToken.trim()}'},
        ),
      );
      final map = _asMap(response.data);
      if (map == null) {
        throw PowerSyncUploadException(
          statusCode: response.statusCode,
          message: 'Unexpected response from gateway auth refresh.',
          requestMethod: 'POST',
          requestUrl: url,
          responseBody: response.data,
        );
      }
      return GatewayLoginResult.fromJson(map);
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'POST', url: url);
    }
  }

  /*
  /// Fetches cached lookup tables via `GET /api/sync/lookups` using optional `If-None-Match` ETag.
  Future<GatewayLookupsResult> fetchLookups({
    required String bearerToken,
    String? ifNoneMatch,
  }) async {
  */
  // Gene - Dec, 13, 2026: support optional ?tables=... filter on /api/sync/lookups (used for used_ports)
  Future<GatewayLookupsResult> fetchLookups({
    required String bearerToken,
    String? ifNoneMatch,
    List<String>? tables,
  }) async {
    final url = _endpoint('/api/sync/lookups');
    _guardNetwork('GET', url);
    try {
      // Gene - Dec, 13, 2026: explicitly send Accept-Encoding: gzip on lookup sync
      final headers = <String, String>{
        'Authorization': 'Bearer ${bearerToken.trim()}',
        'Accept-Encoding': 'gzip',
        if (ifNoneMatch != null && ifNoneMatch.trim().isNotEmpty)
          'If-None-Match': ifNoneMatch.trim(),
      };
      final cleanTables = [
        for (final t in tables ?? const <String>[])
          if (t.trim().isNotEmpty) t.trim(),
      ];
      final response = await _dio.get<dynamic>(
        url,
        queryParameters: cleanTables.isEmpty
            ? null
            : {'tables': cleanTables.join(',')},
        options: Options(
          headers: headers,
          validateStatus: (status) =>
              status != null &&
              ((status >= 200 && status < 300) || status == 304),
        ),
      );
      if (response.statusCode == 304) {
        /*
        return GatewayLookupsResult(
          isNotModified: true,
          etag: ifNoneMatch?.trim(),
        );
        */
        // Gene - Dec, 13, 2026: keep any refreshed ETag header returned on 304 Not Modified
        final nextEtag = response.headers.value('etag')?.trim();
        return GatewayLookupsResult(
          isNotModified: true,
          etag: (nextEtag != null && nextEtag.isNotEmpty)
              ? nextEtag
              : ifNoneMatch?.trim(),
        );
      }
      final map = _asMap(response.data);
      if (map == null) {
        throw PowerSyncUploadException(
          statusCode: response.statusCode,
          message: 'Unexpected response from /api/sync/lookups.',
          requestMethod: 'GET',
          requestUrl: url,
          responseBody: response.data,
        );
      }
      final headerEtag = response.headers.value('etag');
      return GatewayLookupsResult.fromJson(map, headerEtag: headerEtag);
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'GET', url: url);
    }
  }

  // Gene - Dec, 13, 2026: live port occupancy reads from /api/ports/availability and /api/ports/check
  Future<Map<String, dynamic>> fetchPortAvailability({
    required String bearerToken,
    required String lcp,
    required String nap,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final url = _endpoint('/api/ports/availability');
    _guardNetwork('GET', url);
    try {
      final response = await _dio.get<dynamic>(
        url,
        queryParameters: {'lcp': lcp.trim(), 'nap': nap.trim()},
        options: Options(
          headers: {'Authorization': 'Bearer ${bearerToken.trim()}'},
          sendTimeout: timeout,
          receiveTimeout: timeout,
        ),
      );
      final map = _asMap(response.data);
      if (map == null) {
        throw PowerSyncUploadException(
          statusCode: response.statusCode,
          message: 'Unexpected response from /api/ports/availability.',
          requestMethod: 'GET',
          requestUrl: url,
          responseBody: response.data,
        );
      }
      return map;
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'GET', url: url);
    }
  }

  Future<Map<String, dynamic>> checkPortAvailability({
    required String bearerToken,
    required String lcp,
    required String nap,
    required String port,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final url = _endpoint('/api/ports/check');
    _guardNetwork('GET', url);
    try {
      final response = await _dio.get<dynamic>(
        url,
        queryParameters: {
          'lcp': lcp.trim(),
          'nap': nap.trim(),
          'port': port.trim(),
        },
        options: Options(
          headers: {'Authorization': 'Bearer ${bearerToken.trim()}'},
          sendTimeout: timeout,
          receiveTimeout: timeout,
        ),
      );
      final map = _asMap(response.data);
      if (map == null) {
        throw PowerSyncUploadException(
          statusCode: response.statusCode,
          message: 'Unexpected response from /api/ports/check.',
          requestMethod: 'GET',
          requestUrl: url,
          responseBody: response.data,
        );
      }
      return map;
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'GET', url: url);
    }
  }

  /*
  static int? _parsePositiveInt(dynamic raw) {
    if (raw is int) return raw > 0 ? raw : null;
    if (raw is num) {
      final asInt = raw.toInt();
      return (asInt > 0 && raw == asInt) ? asInt : null;
    }
    if (raw == null) return null;
    final parsed = int.tryParse(raw.toString().trim());
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  /// Sends an authenticated Start/Finish timing request (`createtiming` or `updatetiming`) with `Idempotency-Key`.
  Future<void> sendTiming({
    required String method,
    required String apiPath,
    required Map<String, dynamic> body,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    final upperMethod = method.toUpperCase();
    // Gene - Dec, 13, 2026: enforce valid positive order/timing ID, non-empty bearer token, and Idempotency-Key on timing writes
    final orderId = _parsePositiveInt(body['joId']) ??
        _parsePositiveInt(body['jo_id']) ??
        _parsePositiveInt(body['soId']) ??
        _parsePositiveInt(body['so_id']);
    final timingRowId =
        upperMethod == 'PUT' ? _parsePositiveInt(body['id']) : null;
    if (orderId == null && timingRowId == null) {
      throw ArgumentError.value(
        body,
        'body',
        'Timing request requires a positive integer order ID',
      );
    }
    final cleanToken = bearerToken.trim();
    if (cleanToken.isEmpty) {
      throw const PowerSyncUploadException(
        statusCode: 401,
        message: 'Missing bearer token for timing request.',
      );
    }
    final resolvedKey =
        (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
            ? idempotencyKey.trim()
            : 'timing_${upperMethod.toLowerCase()}_${orderId ?? timingRowId}_${body['startTime'] ?? body['endTime'] ?? ''}';
    final url = _endpoint(apiPath);
    _guardNetwork(upperMethod, url);
    try {
      await _dio.request<dynamic>(
        url,
        data: body,
        options: Options(
          method: upperMethod,
          contentType: 'application/json',
          headers: {
            'Authorization': 'Bearer $cleanToken',
            'Idempotency-Key': resolvedKey,
          },
        ),
      );
    } on DioException catch (e) {
      throw _mapDioError(
        e,
        method: upperMethod,
        url: url,
        requestBody: body,
      );
    }
  }
  */

  // Gene - Dec, 13, 2026: Work Clocks v2 Gateway REST endpoints replacing legacy createtiming/updatetiming
  Future<Map<String, dynamic>?> _workClockWrite({
    required String method,
    required String apiPath,
    Map<String, dynamic>? body,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    final cleanToken = bearerToken.trim();
    if (cleanToken.isEmpty) {
      throw const PowerSyncUploadException(
        statusCode: 401,
        message: 'Missing bearer token for work clock request.',
      );
    }
    final upperMethod = method.toUpperCase();
    final url = _endpoint(apiPath);
    _guardNetwork(upperMethod, url);
    try {
      final response = await _dio.request<dynamic>(
        url,
        data: body,
        options: Options(
          method: upperMethod,
          contentType: 'application/json',
          headers: {
            'Authorization': 'Bearer $cleanToken',
            if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
              'Idempotency-Key': idempotencyKey.trim(),
          },
        ),
      );
      return _asMap(response.data);
    } on DioException catch (e) {
      throw _mapDioError(
        e,
        method: upperMethod,
        url: url,
        requestBody: body,
      );
    }
  }

  WorkClockSession? _extractWorkClockSession(Map<String, dynamic>? json) {
    if (json == null) return null;
    final nested = json['session'] ?? json['activeSession'] ?? json['data'];
    if (nested is Map<String, dynamic>) {
      return WorkClockSession.fromApiJson(nested);
    }
    if (nested is Map) {
      return WorkClockSession.fromApiJson(Map<String, dynamic>.from(nested));
    }
    if (json.containsKey('sessionUid') ||
        json.containsKey('session_uid') ||
        json.containsKey('startedAtUtc') ||
        json.containsKey('started_at_utc')) {
      return WorkClockSession.fromApiJson(json);
    }
    return null;
  }

  Future<WorkClockSession?> startWorkClock({
    required String entityType,
    required int entityId,
    String? sessionUid,
    DateTime? startedAtUtc,
    String? startNotes,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    // Gene - Dec, 13, 2026: reject invalid order ID before touching network
    if (entityId <= 0) {
      throw ArgumentError.value(
        entityId,
        'entityId',
        'Work clock request requires a positive integer order ID',
      );
    }
    final cleanNotes = clipWorkClockText(startNotes, 500);
    final body = <String, dynamic>{
      'entityType': WorkClockEntityType.normalize(entityType),
      'entityId': entityId,
      if (sessionUid != null && sessionUid.trim().isNotEmpty)
        'sessionUid': sessionUid.trim(),
      if (startedAtUtc != null)
        'startedAtUtc': startedAtUtc.toUtc().toIso8601String(),
      if (cleanNotes != null) 'startNotes': cleanNotes,
    };
    final res = await _workClockWrite(
      method: 'POST',
      apiPath: '/api/v2/WorkClocks/start',
      body: body,
      bearerToken: bearerToken,
      idempotencyKey: idempotencyKey ?? sessionUid,
    );
    return _extractWorkClockSession(res);
  }

  Future<WorkClockSession?> stopWorkClock({
    String? sessionUid,
    String? entityType,
    int? entityId,
    DateTime? stoppedAtUtc,
    String? stopNotes,
    String? pauseReason,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    // Gene - Dec, 13, 2026: require a sessionUid or positive entityId before calling stop
    final hasUid = sessionUid != null && sessionUid.trim().isNotEmpty;
    if (!hasUid && (entityId == null || entityId <= 0)) {
      throw ArgumentError(
        'Stop work clock requires sessionUid or positive entityId',
      );
    }
    final cleanNotes = clipWorkClockText(stopNotes, 500);
    final cleanReason = clipWorkClockText(pauseReason, 100);
    final body = <String, dynamic>{
      if (sessionUid != null && sessionUid.trim().isNotEmpty)
        'sessionUid': sessionUid.trim(),
      if (entityType != null && entityType.trim().isNotEmpty)
        'entityType': WorkClockEntityType.normalize(entityType),
      if (entityId != null && entityId > 0) 'entityId': entityId,
      if (stoppedAtUtc != null)
        'stoppedAtUtc': stoppedAtUtc.toUtc().toIso8601String(),
      if (cleanNotes != null) 'stopNotes': cleanNotes,
      if (cleanReason != null) 'pauseReason': cleanReason,
    };
    final res = await _workClockWrite(
      method: 'POST',
      apiPath: '/api/v2/WorkClocks/stop',
      body: body,
      bearerToken: bearerToken,
      idempotencyKey: idempotencyKey,
    );
    return _extractWorkClockSession(res);
  }

  Future<WorkClockSession?> stopWorkClockById({
    required int serverId,
    DateTime? stoppedAtUtc,
    String? stopNotes,
    String? pauseReason,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    if (serverId <= 0) {
      throw ArgumentError.value(
        serverId,
        'serverId',
        'Work clock serverId must be positive',
      );
    }
    final cleanNotes = clipWorkClockText(stopNotes, 500);
    final cleanReason = clipWorkClockText(pauseReason, 100);
    final body = <String, dynamic>{
      if (stoppedAtUtc != null)
        'stoppedAtUtc': stoppedAtUtc.toUtc().toIso8601String(),
      if (cleanNotes != null) 'stopNotes': cleanNotes,
      if (cleanReason != null) 'pauseReason': cleanReason,
    };
    final res = await _workClockWrite(
      method: 'POST',
      apiPath: '/api/v2/WorkClocks/$serverId/stop',
      body: body,
      bearerToken: bearerToken,
      idempotencyKey: idempotencyKey,
    );
    return _extractWorkClockSession(res);
  }

  Future<WorkClockSession?> stopWorkClockByUid({
    required String sessionUid,
    DateTime? stoppedAtUtc,
    String? stopNotes,
    String? pauseReason,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    if (sessionUid.trim().isEmpty) {
      throw ArgumentError.value(
        sessionUid,
        'sessionUid',
        'sessionUid must not be empty',
      );
    }
    final cleanNotes = clipWorkClockText(stopNotes, 500);
    final cleanReason = clipWorkClockText(pauseReason, 100);
    final body = <String, dynamic>{
      if (stoppedAtUtc != null)
        'stoppedAtUtc': stoppedAtUtc.toUtc().toIso8601String(),
      if (cleanNotes != null) 'stopNotes': cleanNotes,
      if (cleanReason != null) 'pauseReason': cleanReason,
    };
    final res = await _workClockWrite(
      method: 'POST',
      apiPath: '/api/v2/WorkClocks/by-uid/${Uri.encodeComponent(sessionUid)}/stop',
      body: body,
      bearerToken: bearerToken,
      idempotencyKey: idempotencyKey,
    );
    return _extractWorkClockSession(res);
  }

  Future<WorkClockSession?> syncWorkClock({
    required WorkClockSession session,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    if (session.entityId <= 0) {
      throw ArgumentError.value(
        session.entityId,
        'session.entityId',
        'Work clock sync requires a positive integer order ID',
      );
    }
    final cleanStartNotes = clipWorkClockText(session.startNotes, 500);
    final cleanStopNotes = clipWorkClockText(session.stopNotes, 500);
    final cleanReason = clipWorkClockText(session.pauseReason, 100);
    final body = <String, dynamic>{
      'sessionUid': session.id,
      'entityType': WorkClockEntityType.normalize(session.entityType),
      'entityId': session.entityId,
      'status': WorkClockStatus.normalize(session.status),
      'startedAtUtc': session.startedAtUtc.toUtc().toIso8601String(),
      if (session.stoppedAtUtc != null)
        'stoppedAtUtc': session.stoppedAtUtc!.toUtc().toIso8601String(),
      if (cleanStartNotes != null) 'startNotes': cleanStartNotes,
      if (cleanStopNotes != null) 'stopNotes': cleanStopNotes,
      if (cleanReason != null) 'pauseReason': cleanReason,
    };
    final res = await _workClockWrite(
      method: 'POST',
      apiPath: '/api/v2/WorkClocks/sync',
      body: body,
      bearerToken: bearerToken,
      idempotencyKey: idempotencyKey ?? session.id,
    );
    return _extractWorkClockSession(res);
  }

  Future<WorkClockSession?> cancelWorkClockByUid({
    required String sessionUid,
    String? stopNotes,
    String? pauseReason,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    if (sessionUid.trim().isEmpty) {
      throw ArgumentError.value(
        sessionUid,
        'sessionUid',
        'sessionUid must not be empty',
      );
    }
    final cleanNotes = clipWorkClockText(stopNotes, 500);
    final cleanReason = clipWorkClockText(pauseReason, 100);
    final body = <String, dynamic>{
      if (cleanNotes != null) 'stopNotes': cleanNotes,
      if (cleanReason != null) 'pauseReason': cleanReason,
    };
    final res = await _workClockWrite(
      method: 'POST',
      apiPath:
          '/api/v2/WorkClocks/by-uid/${Uri.encodeComponent(sessionUid)}/cancel',
      body: body,
      bearerToken: bearerToken,
      idempotencyKey: idempotencyKey,
    );
    return _extractWorkClockSession(res);
  }

  Future<WorkClockSession?> patchWorkClock({
    required int serverId,
    String? startNotes,
    String? stopNotes,
    String? pauseReason,
    required String bearerToken,
    String? idempotencyKey,
  }) async {
    if (serverId <= 0) {
      throw ArgumentError.value(
        serverId,
        'serverId',
        'Work clock serverId must be positive',
      );
    }
    final cleanStart = clipWorkClockText(startNotes, 500);
    final cleanStop = clipWorkClockText(stopNotes, 500);
    final cleanReason = clipWorkClockText(pauseReason, 100);
    final body = <String, dynamic>{
      if (cleanStart != null) 'startNotes': cleanStart,
      if (cleanStop != null) 'stopNotes': cleanStop,
      if (cleanReason != null) 'pauseReason': cleanReason,
    };
    final res = await _workClockWrite(
      method: 'PATCH',
      apiPath: '/api/v2/WorkClocks/$serverId',
      body: body,
      bearerToken: bearerToken,
      idempotencyKey: idempotencyKey,
    );
    return _extractWorkClockSession(res);
  }

  Future<List<WorkClockSession>> fetchActiveWorkClocks({
    required String bearerToken,
  }) async {
    final cleanToken = bearerToken.trim();
    if (cleanToken.isEmpty) {
      throw const PowerSyncUploadException(
        statusCode: 401,
        message: 'Missing bearer token for active clocks request.',
      );
    }
    final url = _endpoint('/api/v2/WorkClocks/active');
    _guardNetwork('GET', url);
    try {
      final response = await _dio.get<dynamic>(
        url,
        options: Options(
          headers: {'Authorization': 'Bearer $cleanToken'},
        ),
      );
      final map = _asMap(response.data);
      final rawItems = map?['items'];
      return <WorkClockSession>[
        if (rawItems is List)
          for (final item in rawItems)
            if (item is Map<String, dynamic>)
              WorkClockSession.fromApiJson(item)
            else if (item is Map)
              WorkClockSession.fromApiJson(Map<String, dynamic>.from(item)),
      ];
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'GET', url: url);
    }
  }

  Future<WorkClockHistoryPage> fetchWorkClockHistory({
    required String bearerToken,
    String? entityType,
    int? entityId,
    String? status,
    DateTime? fromUtc,
    DateTime? toUtc,
    String? search,
    int pageNumber = 1,
    int pageSize = 50,
  }) async {
    final cleanToken = bearerToken.trim();
    if (cleanToken.isEmpty) {
      throw const PowerSyncUploadException(
        statusCode: 401,
        message: 'Missing bearer token for clock history request.',
      );
    }
    final url = _endpoint('/api/v2/WorkClocks/history');
    _guardNetwork('GET', url);
    final query = <String, dynamic>{
      'pageNumber': pageNumber,
      'pageSize': pageSize,
      if (entityType != null && entityType.trim().isNotEmpty)
        'entityType': WorkClockEntityType.normalize(entityType),
      if (entityId != null && entityId > 0) 'entityId': entityId,
      if (status != null && status.trim().isNotEmpty)
        'status': WorkClockStatus.normalize(status),
      if (fromUtc != null) 'fromUtc': fromUtc.toUtc().toIso8601String(),
      if (toUtc != null) 'toUtc': toUtc.toUtc().toIso8601String(),
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
    };
    try {
      final response = await _dio.get<dynamic>(
        url,
        queryParameters: query,
        options: Options(
          headers: {'Authorization': 'Bearer $cleanToken'},
        ),
      );
      final map = _asMap(response.data) ?? const <String, dynamic>{};
      return WorkClockHistoryPage.fromApiJson(map);
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'GET', url: url);
    }
  }

  Future<OrderClockSummary> fetchOrderWorkClocks({
    required String entityType,
    required int entityId,
    required int currentUserId,
    required String bearerToken,
  }) async {
    if (entityId <= 0) {
      throw ArgumentError.value(
        entityId,
        'entityId',
        'Order ID must be positive',
      );
    }
    final cleanToken = bearerToken.trim();
    if (cleanToken.isEmpty) {
      throw const PowerSyncUploadException(
        statusCode: 401,
        message: 'Missing bearer token for order clocks request.',
      );
    }
    final normalizedType = WorkClockEntityType.normalize(entityType);
    final segment = normalizedType == WorkClockEntityType.serviceOrder
        ? 'ServiceOrders'
        : 'JobOrders';
    final url = _endpoint('/api/v2/$segment/$entityId/clocks');
    _guardNetwork('GET', url);
    try {
      final response = await _dio.get<dynamic>(
        url,
        options: Options(
          headers: {'Authorization': 'Bearer $cleanToken'},
        ),
      );
      final map = _asMap(response.data) ?? const <String, dynamic>{};
      return OrderClockSummary.fromApiJson(
        map,
        entityType: normalizedType,
        entityId: entityId,
        currentUserId: currentUserId,
      );
    } on DioException catch (e) {
      throw _mapDioError(e, method: 'GET', url: url);
    }
  }

  /// Sends a `multipart/form-data` write (`PATCH`, `PUT`, or `POST`) to the Gateway
  /// (used for coalesced PowerSync v12 mutations & captured photo slots).
  Future<Map<String, dynamic>?> uploadMultipart({
    required String method,
    required String apiPath,
    required FormData formData,
    required String bearerToken,
    String? idempotencyKey,
    dynamic requestBodySummary,
  }) async {
    final upperMethod = method.toUpperCase();
    final url = _endpoint(apiPath);
    _guardNetwork(upperMethod, url);
    try {
      final response = await _dio.request<dynamic>(
        url,
        data: formData,
        options: Options(
          method: upperMethod,
          contentType: 'multipart/form-data',
          headers: {
            'Authorization': 'Bearer ${bearerToken.trim()}',
            if (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
              'Idempotency-Key': idempotencyKey.trim(),
          },
        ),
      );
      return _asMap(response.data);
    } on DioException catch (e) {
      throw _mapDioError(
        e,
        method: upperMethod,
        url: url,
        requestBody: requestBodySummary,
      );
    }
  }

  static Map<String, dynamic>? _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return null;
  }

  static PowerSyncUploadException _mapDioError(
    DioException error, {
    required String method,
    required String url,
    dynamic requestBody,
  }) {
    int? status = error.response?.statusCode;
    String message = 'Gateway request failed.';
    String? errorCode;
    int? retryAfterSeconds;

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        status = 408;
        message = 'Connection timed out reaching PowerSync gateway.';
        break;
      case DioExceptionType.badResponse:
        final data = error.response?.data;
        if (data is Map) {
          message = (data['message'] ??
                  data['error'] ??
                  data['title'] ??
                  'Gateway returned HTTP $status.')
              .toString();
          final rawCode = data['code']?.toString().trim();
          if (rawCode != null && rawCode.isNotEmpty) {
            errorCode = rawCode.toUpperCase();
          }
          final rawRetry = data['retryAfterSeconds'];
          if (rawRetry is int) {
            retryAfterSeconds = rawRetry;
          } else if (rawRetry != null) {
            retryAfterSeconds = int.tryParse(rawRetry.toString());
          }
          if (data['errors'] is Map) {
            final errMap = data['errors'] as Map;
            final details = <String>[];
            errMap.forEach((k, v) {
              if (v is List) {
                details.add('$k: ${v.join(", ")}');
              } else {
                details.add('$k: $v');
              }
            });
            if (details.isNotEmpty) {
              message = '$message (${details.join(" | ")})';
            }
          }
        } else if (data is String && data.trim().isNotEmpty) {
          message = data.trim();
        } else {
          message = 'Gateway returned HTTP ${status ?? "unknown"}.';
        }
        /*
        if (retryAfterSeconds == null && status == 429) {
          final headerRetry = error.response?.headers.value('retry-after');
          if (headerRetry != null) {
            retryAfterSeconds = int.tryParse(headerRetry.trim());
          }
        }
        */
        // Gene - Dec, 13, 2026: support numeric and HTTP-date Retry-After headers on 429
        if (retryAfterSeconds == null && status == 429) {
          final headerRetry =
              error.response?.headers.value('retry-after')?.trim();
          if (headerRetry != null && headerRetry.isNotEmpty) {
            retryAfterSeconds = int.tryParse(headerRetry);
            if (retryAfterSeconds == null) {
              try {
                final retryAt = HttpDate.parse(headerRetry);
                final delta =
                    retryAt.difference(DateTime.now().toUtc()).inSeconds;
                if (delta > 0) retryAfterSeconds = delta;
              } catch (_) {}
            }
          }
        }
        break;
      case DioExceptionType.connectionError:
        message = 'Cannot reach PowerSync gateway. Device may be offline.';
        break;
      case DioExceptionType.cancel:
        message = 'Gateway request cancelled.';
        break;
      case DioExceptionType.badCertificate:
        message = 'TLS certificate rejected by PowerSync gateway.';
        break;
      case DioExceptionType.unknown:
        message = error.message ?? 'Unexpected gateway error.';
        break;
    }

    return PowerSyncUploadException(
      statusCode: status,
      message: message,
      errorCode: errorCode,
      retryAfterSeconds: retryAfterSeconds,
      requestMethod: method,
      requestUrl: url,
      requestBody: requestBody,
      responseBody: error.response?.data,
    );
  }
}
