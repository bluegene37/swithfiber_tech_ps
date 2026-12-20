import 'package:dio/dio.dart';

import '../../../core/network/api_client.dart';
import '../../../core/utils/app_environment.dart';
import '../models/gps_models.dart';

/// Permanent client/authorization rejection returned by `/api/v2/gps/pings/batch`.
class GpsUploadRejectedException implements Exception {
  final int statusCode;
  final String message;

  const GpsUploadRejectedException({
    required this.statusCode,
    required this.message,
  });

  @override
  String toString() => 'GpsUploadRejectedException($statusCode): $message';
}

/// Direct HTTP client for SwitchReadApi v2 GPS endpoints (`/api/v2/gps/*`).
///
/// Bypasses PowerSync (`ps_crud`) and posts directly to the active Staging or
/// Production API URL managed by [AppEnvironment].
class GpsApiClient {
  static const String appSourceHeader = 'MOBILE_TECH_APP';

  final Dio? _customDio;
  final String Function() _baseUrlResolver;
  final DateTime Function() _clock;

  GpsApiClient({
    Dio? dio,
    String Function()? baseUrlResolver,
    DateTime Function()? clock,
  })  : _customDio = dio,
        _baseUrlResolver =
            baseUrlResolver ?? (() => AppEnvironment.instance.activeApiUrl),
        _clock = clock ?? (() => DateTime.now().toUtc());

  bool get _usingDefaultClient => _customDio == null;

  Dio get _dio => _customDio ?? ApiClient.instance.dio;

  String _endpoint(String path) {
    var base = _baseUrlResolver().trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.isEmpty) return path;
    return '$base$path';
  }

  /// Fetches the technician GPS policy from `GET /api/v2/gps/config`.
  /// Returns `null` when offline or when network access is blocked in tests.
  Future<GpsTrackingConfig?> fetchConfig({
    String? actorEmail,
    int? actorId,
  }) async {
    if (_usingDefaultClient && ApiClient.isNetworkBlocked) {
      return null;
    }
    final cleanEmail = actorEmail?.trim() ?? '';
    final headers = <String, dynamic>{
      'X-App-Source': appSourceHeader,
      if (cleanEmail.isNotEmpty) 'X-Actor-Email': cleanEmail,
      if (actorId != null && actorId > 0) 'X-Actor-Id': actorId.toString(),
    };

    try {
      /*
      final response = await _dio.get<dynamic>(
        _endpoint('/v2/gps/config'),
        options: Options(headers: headers),
      );
      */
      // Gene - Dec, 20, 2026: don't let /v2/gps/config 401 clear session; retry without auth header
      Response<dynamic> response;
      try {
        response = await _dio.get<dynamic>(
          _endpoint('/v2/gps/config'),
          options: Options(
            headers: headers,
            extra: const {ApiClient.suppressUnauthorizedOption: true},
          ),
        );
      } on DioException catch (e) {
        if (e.response?.statusCode != 401) rethrow;
        response = await _dio.get<dynamic>(
          _endpoint('/v2/gps/config'),
          options: Options(
            headers: headers,
            extra: const {
              ApiClient.skipAuthOption: true,
              ApiClient.suppressUnauthorizedOption: true,
            },
          ),
        );
      }
      if (response.statusCode == 200 && response.data is Map) {
        return GpsTrackingConfig.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Uploads a batch of queued pings (or a single `heartbeatOnly` ping) to
  /// `POST /api/v2/gps/pings/batch`.
  ///
  /// Returns `null` on transient network/5xx errors so the caller keeps local
  /// rows queued for retry. Throws [GpsUploadRejectedException] on `400` or
  /// `403` responses.
  Future<GpsBatchIngestResult?> uploadBatch({
    required List<GpsPingRecord> pings,
    bool heartbeatOnly = false,
    String? actorEmail,
    int? actorId,
  }) async {
    if (pings.isEmpty) return null;
    if (_usingDefaultClient && ApiClient.isNetworkBlocked) {
      return null;
    }
    final cleanEmail = actorEmail?.trim() ?? '';
    if (cleanEmail.isEmpty && (actorId == null || actorId <= 0)) {
      return null;
    }

    final nowUtc = _clock().toUtc();
    final payload = <String, dynamic>{
      'heartbeatOnly': heartbeatOnly,
      'pings': [
        for (final p in pings) p.toApiJson(nowUtc: nowUtc),
      ],
    };

    final headers = <String, dynamic>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-App-Source': appSourceHeader,
      if (cleanEmail.isNotEmpty) 'X-Actor-Email': cleanEmail,
      if (actorId != null && actorId > 0) 'X-Actor-Id': actorId.toString(),
    };

    try {
      final response = await _dio.post<dynamic>(
        _endpoint('/v2/gps/pings/batch'),
        data: payload,
        options: Options(
          headers: headers,
          /*
          validateStatus: (code) => code != null && code < 500,
          */
          // Gene - Dec, 19, 2026: let 401 reject through Dio so ApiClient refreshes token and retries
          validateStatus: (code) => code != null && code < 500 && code != 401,
          // Gene - Dec, 20, 2026: keep session tokens intact if GPS endpoint still returns 401 after retry
          extra: const {ApiClient.suppressUnauthorizedOption: true},
        ),
      );
      final status = response.statusCode ?? 500;
      if (status == 200 && response.data is Map) {
        return GpsBatchIngestResult.fromJson(
          Map<String, dynamic>.from(response.data as Map),
        );
      }
      if (status == 400 || status == 403) {
        final msg = _extractErrorMessage(response.data) ??
            'GPS batch rejected with HTTP $status';
        throw GpsUploadRejectedException(statusCode: status, message: msg);
      }
      return null;
    } on GpsUploadRejectedException {
      rethrow;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 400 || status == 403) {
        final msg = _extractErrorMessage(e.response?.data) ??
            e.message ??
            'GPS batch rejected with HTTP $status';
        throw GpsUploadRejectedException(statusCode: status!, message: msg);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  String? _extractErrorMessage(dynamic data) {
    if (data is Map) {
      final detail = data['detail'] ?? data['title'] ?? data['message'];
      if (detail != null && detail.toString().trim().isNotEmpty) {
        return detail.toString().trim();
      }
    }
    return null;
  }
}
