import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../constants/app_constants.dart';
import '../storage/secure_storage_service.dart';
// Gene - Dec, 11, 2026: track active API URL in AppEnvironment
import '../utils/app_environment.dart';
import 'network_exceptions.dart';

/// Centralized HTTP client configured with Bearer token authentication and error interceptors.
class ApiClient {
  static final ApiClient instance = ApiClient._internal();

  factory ApiClient() => instance;

  late final Dio dio;
  final SecureStorageService _storage = SecureStorageService.instance;
  void Function()? onUnauthorized;
  // Gene - Dec, 13, 2026: optional proactive/401 token refresh hook wired by main.dart
  Future<bool> Function({bool force})? onRefreshToken;

  /// Set to `true` in a request's `Options.extra` to send it with no
  /// `Authorization` header at all, exactly like a bare curl.
  static const String skipAuthOption = 'skipAuth';
  // Gene - Dec, 18, 2026: let best-effort reads skip session token clearing on 401
  static const String suppressUnauthorizedOption = 'suppressUnauthorized';

  /// When set, every request through the helpers below fails at once with
  /// an [ApiException] and never reaches Dio. `test/flutter_test_config.dart`
  /// turns it on for the whole suite: screens such as the RADIUS card look
  /// their subscriber up on build, and an unstubbed request from a widget
  /// test would otherwise go to the real server and leave Dio's timers
  /// pending in the test zone. Tests that mock the HTTP adapter switch it
  /// off for themselves.
  @visibleForTesting
  static bool blockNetworkForTesting = false;

  // Gene - Nov, 8, 2026: Expose non-test-annotated getter so periodic UI sync timers can skip polling when network is disabled in tests.
  static bool get isNetworkBlocked => blockNetworkForTesting;

  static void _checkNetworkAllowed(String method, String path) {
    if (blockNetworkForTesting) {
      throw ApiException(
        message: 'Network access is disabled in tests',
        requestMethod: method,
        requestUrl: path,
      );
    }
  }

  ApiClient._internal() {
    dio = Dio(
      BaseOptions(
        baseUrl: AppConstants.defaultBaseUrl,
        connectTimeout:
            const Duration(milliseconds: AppConstants.connectTimeout),
        receiveTimeout:
            const Duration(milliseconds: AppConstants.receiveTimeout),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    _setupInterceptors();
    _setupCertificatePinning();
  }

  /// Trust the Switch Fiber API server's self-signed certificate, and only that
  /// certificate.
  ///
  /// The server presents a self-signed cert with no Subject Alternative Name, so
  /// Dart's normal hostname verification can never pass for it, and adding the
  /// CA as a trusted root would not help. Instead the exact certificate is
  /// pinned by SHA-256 fingerprint: any other certificate, including a valid one
  /// swapped in by an attacker, is still rejected. Certificates that verify
  /// normally never reach this callback, so public HTTPS hosts are unaffected.
  ///
  /// If the server's certificate is ever reissued, this fingerprint must be
  /// updated or the app will refuse to connect.
  /// Creates an [HttpClient] pinned to [AppConstants.pinnedApiCertSha256].
  ///
  /// Certificates that verify normally (e.g. standard public CA certs or
  /// non-TLS HTTP endpoints) never invoke [HttpClient.badCertificateCallback],
  /// preserving local/HTTP dev and staging behavior while rejecting any
  /// untrusted or swapped self-signed certificate.
  static HttpClient createPinnedHttpClient({bool autoUncompress = true}) {
    final client = HttpClient();
    client.autoUncompress = autoUncompress;
    client.badCertificateCallback = (cert, host, port) =>
        certificateFingerprint(cert) == AppConstants.pinnedApiCertSha256;
    return client;
  }

  /// Uppercase colon-delimited SHA-256 fingerprint of [cert]'s DER bytes.
  static String certificateFingerprint(X509Certificate cert) => sha256
      .convert(cert.der)
      .bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join(':')
      .toUpperCase();

  void _setupCertificatePinning() {
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => createPinnedHttpClient(),
    );
  }

  /// Update base URL dynamically (e.g., from technician settings)
  /*
  void setBaseUrl(String newUrl) {
    dio.options.baseUrl = newUrl;
  }
  */
  /*
  // Gene - Dec, 11, 2026: sync active API URL changes with AppEnvironment
  void setBaseUrl(String newUrl) {
    dio.options.baseUrl = newUrl;
    AppEnvironment.instance.setApiUrl(newUrl);
  }
  */
  // Gene - Dec, 11, 2026: normalize API base URL and allow internal mode sync without recursion
  void setBaseUrl(String newUrl, {bool notifyEnvironment = true}) {
    final normalized = AppEnvironment.normalizeApiBaseUrl(newUrl);
    dio.options.baseUrl = normalized.isNotEmpty ? normalized : newUrl;
    if (notifyEnvironment) {
      AppEnvironment.instance.setApiUrl(newUrl);
    }
  }

  static const String _retriedAuthOption = '_retriedAuth';
  // Gene - Dec, 20, 2026: remember which token a request sent so stale 401s don't wipe newer logins
  static const String _sentBearerTokenOption = '_sentBearerToken';

  Future<String?> _readBearerToken() async {
    final gatewayToken =
        await _storage.read(AppConstants.keyPowerSyncGatewayToken);
    final legacyToken = await _storage.getToken();
    final token = (gatewayToken != null && gatewayToken.trim().isNotEmpty)
        ? gatewayToken
        : legacyToken;
    final clean = token?.trim() ?? '';
    return clean.isNotEmpty ? clean : null;
  }

  void _setupInterceptors() {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.extra[skipAuthOption] == true) {
            options.headers.remove('Authorization');
            // Gene - Dec, 20, 2026: clear tracked bearer token for unauthenticated requests
            options.extra.remove(_sentBearerTokenOption);
            return handler.next(options);
          }
          final lowerPath = options.path.toLowerCase();
          // Gene - Dec, 13, 2026: proactively refresh expiring session tokens before API requests
          if (onRefreshToken != null &&
              options.extra[_retriedAuthOption] != true &&
              !lowerPath.contains('login') &&
              !lowerPath.contains('refresh')) {
            try {
              await onRefreshToken!(force: false);
            } catch (_) {}
          }
          /*
          // Gene - Nov, 28, 2026: Prefer RS256 gateway session token when present so all API calls carry valid Bearer auth.
          final token = await _readBearerToken();
          if (token != null) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          */
          // Gene - Dec, 20, 2026: track the exact bearer token attached to this request
          final token = await _readBearerToken();
          options.extra[_sentBearerTokenOption] = token;
          if (token != null) {
            options.headers['Authorization'] = 'Bearer $token';
          } else {
            options.headers.remove('Authorization');
          }
          return handler.next(options);
        },
        onResponse: (response, handler) {
          return handler.next(response);
        },
        onError: (DioException error, handler) async {
          final lowerPath = error.requestOptions.path.toLowerCase();
          if (error.response?.statusCode == 401) {
            /*
            // Gene - Dec, 13, 2026: try one forced token refresh before falling back to non-destructive reauth
            if (onRefreshToken != null &&
                error.requestOptions.extra[skipAuthOption] != true &&
                error.requestOptions.extra[_retriedAuthOption] != true &&
                !lowerPath.contains('login') &&
                !lowerPath.contains('refresh') &&
                error.requestOptions.data is! FormData) {
              try {
                final refreshed = await onRefreshToken!(force: true);
                if (refreshed) {
                  final freshToken = await _readBearerToken();
                  if (freshToken != null) {
                    error.requestOptions.extra[_retriedAuthOption] = true;
                    error.requestOptions.headers['Authorization'] =
                        'Bearer $freshToken';
                    try {
                      final retryResponse = await dio.fetch(error.requestOptions);
                      return handler.resolve(retryResponse);
                    } on DioException catch (retryError) {
                      error = retryError;
                      if (retryError.response?.statusCode != 401) {
                        final retryEx = ApiException.fromDioException(retryError);
                        return handler.reject(
                          DioException(
                            requestOptions: retryError.requestOptions,
                            response: retryError.response,
                            type: retryError.type,
                            error: retryEx,
                            message: retryEx.message,
                          ),
                        );
                      }
                    }
                  }
                }
              } catch (_) {}
            }
            */
            // Gene - Dec, 20, 2026: reuse any newer stored token first and ignore stale 401s after login
            final skipAuth = error.requestOptions.extra[skipAuthOption] == true;
            final suppressUnauthorized =
                error.requestOptions.extra[suppressUnauthorizedOption] == true;
            final alreadyRetried =
                error.requestOptions.extra[_retriedAuthOption] == true;
            final isAuthEndpoint =
                lowerPath.contains('login') || lowerPath.contains('refresh');
            final sentToken =
                (error.requestOptions.extra[_sentBearerTokenOption] as String?)
                    ?.trim();

            if (!skipAuth &&
                !alreadyRetried &&
                !isAuthEndpoint &&
                error.requestOptions.data is! FormData) {
              try {
                final storedBeforeRefresh = await _readBearerToken();
                String? nextToken;
                if (storedBeforeRefresh != null &&
                    storedBeforeRefresh != sentToken) {
                  nextToken = storedBeforeRefresh;
                } else if (onRefreshToken != null) {
                  final refreshed = await onRefreshToken!(force: true);
                  if (refreshed) {
                    nextToken = await _readBearerToken();
                  }
                }
                if (nextToken != null) {
                  error.requestOptions.extra[_retriedAuthOption] = true;
                  error.requestOptions.extra[_sentBearerTokenOption] =
                      nextToken;
                  error.requestOptions.headers['Authorization'] =
                      'Bearer $nextToken';
                  try {
                    final retryResponse = await dio.fetch(error.requestOptions);
                    return handler.resolve(retryResponse);
                  } on DioException catch (retryError) {
                    error = retryError;
                    if (retryError.response?.statusCode != 401) {
                      final retryEx = ApiException.fromDioException(retryError);
                      return handler.reject(
                        DioException(
                          requestOptions: retryError.requestOptions,
                          response: retryError.response,
                          type: retryError.type,
                          error: retryEx,
                          message: retryEx.message,
                        ),
                      );
                    }
                  }
                }
              } catch (_) {}
            }
            /*
            // Clear credentials on 401 Unauthorized, but keep the configured
            // base URL so the app still points at the right server afterwards.
            await _storage.clearCredentials();
            onUnauthorized?.call();
            */
            /*
            // Gene - Nov, 28, 2026: Preserve user_session and local SQLite/ps_crud on 401; clear only tokens and prompt in-place re-authentication.
            await _storage.clearTokensOnly(markReauthPending: true);
            onUnauthorized?.call();
            */
            /*
            // Gene - Dec, 18, 2026: keep current session intact when a best-effort fallback read gets 401
            if (error.requestOptions.extra[suppressUnauthorizedOption] != true) {
              await _storage.clearTokensOnly(markReauthPending: true);
              onUnauthorized?.call();
            }
            */
            final finalSentToken =
                (error.requestOptions.extra[_sentBearerTokenOption] as String?)
                    ?.trim();
            final currentStoredToken = await _readBearerToken();
            final tokenReplaced = currentStoredToken != null &&
                currentStoredToken != finalSentToken;
            if (!skipAuth &&
                !suppressUnauthorized &&
                !isAuthEndpoint &&
                !tokenReplaced) {
              await _storage.clearTokensOnly(markReauthPending: true);
              onUnauthorized?.call();
            }
          }

          // Convert to domain-friendly ApiException
          final apiException = ApiException.fromDioException(error);
          return handler.reject(
            DioException(
              requestOptions: error.requestOptions,
              response: error.response,
              type: error.type,
              error: apiException,
              message: apiException.message,
            ),
          );
        },
      ),
    );
  }

  /// GET helper
  Future<Response<T>> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    _checkNetworkAllowed('GET', path);
    try {
      return await dio.get<T>(path,
          queryParameters: queryParameters, options: options);
    } on DioException catch (e) {
      if (e.error is ApiException) {
        throw e.error as ApiException;
      }
      throw ApiException.fromDioException(e);
    }
  }

  /// POST helper
  Future<Response<T>> post<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    _checkNetworkAllowed('POST', path);
    try {
      return await dio.post<T>(path,
          data: data, queryParameters: queryParameters, options: options);
    } on DioException catch (e) {
      if (e.error is ApiException) {
        throw e.error as ApiException;
      }
      throw ApiException.fromDioException(e);
    }
  }

  /// PUT helper
  Future<Response<T>> put<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    _checkNetworkAllowed('PUT', path);
    try {
      return await dio.put<T>(path,
          data: data, queryParameters: queryParameters, options: options);
    } on DioException catch (e) {
      if (e.error is ApiException) {
        throw e.error as ApiException;
      }
      throw ApiException.fromDioException(e);
    }
  }

  /// DELETE helper
  Future<Response<T>> delete<T>(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    _checkNetworkAllowed('DELETE', path);
    try {
      return await dio.delete<T>(path,
          data: data, queryParameters: queryParameters, options: options);
    } on DioException catch (e) {
      if (e.error is ApiException) {
        throw e.error as ApiException;
      }
      throw ApiException.fromDioException(e);
    }
  }
}
