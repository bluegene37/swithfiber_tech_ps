// Gene - Dec, 20, 2026: regression tests for repeated session expired popups after login
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/daos/lookups_dao.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/network/network_exceptions.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/lookups_sync_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/services/auth_service.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/auth/widgets/reauth_dialog.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/models/gps_models.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/services/gps_api_client.dart';

class _CapturedReq {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;

  const _CapturedReq({
    required this.method,
    required this.uri,
    required this.headers,
  });
}

class _FakeAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedReq req) onFetch;
  final List<_CapturedReq> requests = [];

  _FakeAdapter(this.onFetch);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final captured = _CapturedReq(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: Map<String, dynamic>.from(options.headers),
    );
    requests.add(captured);
    return onFetch(captured);
  }

  @override
  void close({bool force = false}) {}
}

class _UnusedLookupsDao extends Fake implements LookupsDao {}

class _FakeAuthService extends Fake implements AuthService {
  final UserModel user;
  _FakeAuthService(this.user);

  @override
  Future<UserModel> login({
    required String username,
    required String password,
  }) async =>
      user;
}

class _NullRefreshAuthService extends Fake implements AuthService {
  @override
  Future<GatewayLoginResult?> refreshGatewaySession() async => null;
}

ResponseBody _json(dynamic body, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

UserModel _testUser() => UserModel(
      id: 7,
      username: 'tech.one',
      fname: 'Tech',
      lname: 'One',
      email: 'tech.one@example.com',
      accessLevelId: 2,
      active: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HttpClientAdapter prevAdapter;
  late String prevBaseUrl;
  late void Function()? prevOnUnauthorized;
  late Future<bool> Function({bool force})? prevOnRefreshToken;

  setUp(() {
    prevAdapter = ApiClient.instance.dio.httpClientAdapter;
    prevBaseUrl = ApiClient.instance.dio.options.baseUrl;
    prevOnUnauthorized = ApiClient.instance.onUnauthorized;
    prevOnRefreshToken = ApiClient.instance.onRefreshToken;
    ApiClient.blockNetworkForTesting = false;
    ApiClient.instance.dio.options.baseUrl = 'https://api.example.com/api';
    ApiClient.instance.onRefreshToken = null;
    ApiClient.instance.onUnauthorized = null;
    FlutterSecureStorage.setMockInitialValues({
      AppConstants.keyPowerSyncGatewayToken: 'valid-gw-token',
      AppConstants.keyJwtToken: 'valid-gw-token',
    });
  });

  tearDown(() {
    ApiClient.blockNetworkForTesting = true;
    ApiClient.instance.dio.httpClientAdapter = prevAdapter;
    ApiClient.instance.dio.options.baseUrl = prevBaseUrl;
    ApiClient.instance.onUnauthorized = prevOnUnauthorized;
    ApiClient.instance.onRefreshToken = prevOnRefreshToken;
    AuthSignals.instance.clearReauthPrompt();
    AuthSignals.instance.currentUser.value = null;
  });

  group('Session expired loop fixes', () {
    test(
        'GpsApiClient.fetchConfig falls back without Authorization on 401 and keeps session tokens',
        () async {
      var unauthorizedCalls = 0;
      final adapter = _FakeAdapter((req) async {
        final auth = req.headers['Authorization']?.toString() ?? '';
        if (auth.isNotEmpty) {
          return _json({'detail': 'invalid_token'}, statusCode: 401);
        }
        return _json({
          ...GpsTrackingConfig.defaults.toJson(),
          'movingIntervalSeconds': 45,
        });
      });
      ApiClient.instance.dio.httpClientAdapter = adapter;
      ApiClient.instance.onUnauthorized = () => unauthorizedCalls++;

      final client = GpsApiClient(
        baseUrlResolver: () => 'https://api.example.com/api',
      );
      final cfg = await client.fetchConfig(
        actorEmail: 'tech.one@example.com',
        actorId: 7,
      );

      expect(cfg, isNotNull);
      expect(cfg!.movingIntervalSeconds, 45);
      expect(unauthorizedCalls, 0);
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyPowerSyncGatewayToken),
        'valid-gw-token',
      );
      expect(adapter.requests.length, 2);
      expect(adapter.requests.first.headers['Authorization'],
          'Bearer valid-gw-token');
      expect(adapter.requests.last.headers['Authorization'], isNull);
    });

    test(
        'GpsApiClient.uploadBatch refreshes and retries on 401 without clearing session tokens if still 401',
        () async {
      var refreshCalls = 0;
      var unauthorizedCalls = 0;
      final adapter = _FakeAdapter(
        (_) async => _json({'detail': 'invalid_token'}, statusCode: 401),
      );
      ApiClient.instance.dio.httpClientAdapter = adapter;
      ApiClient.instance.onUnauthorized = () => unauthorizedCalls++;
      ApiClient.instance.onRefreshToken = ({bool force = false}) async {
        if (!force) return false;
        refreshCalls++;
        await SecureStorageService.instance
            .write(AppConstants.keyPowerSyncGatewayToken, 'refreshed-gw-token');
        return true;
      };

      final client = GpsApiClient(
        baseUrlResolver: () => 'https://api.example.com/api',
      );
      final result = await client.uploadBatch(
        pings: [
          GpsPingRecord(
            accountScope: 'staging:tech.one@example.com',
            recordedAtUtc: DateTime.utc(2026, 12, 20, 6, 0, 0),
            latitude: 14.4655,
            longitude: 121.1922,
            isMoving: true,
          ),
        ],
        actorEmail: 'tech.one@example.com',
        actorId: 7,
      );

      expect(result, isNull);
      expect(refreshCalls, 1);
      expect(unauthorizedCalls, 0);
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyPowerSyncGatewayToken),
        'refreshed-gw-token',
      );
      expect(adapter.requests.length, 2);
      expect(adapter.requests.last.headers['Authorization'],
          'Bearer refreshed-gw-token');
    });

    test('AuthService.fetchProfile suppresses 401 session clear', () async {
      var unauthorizedCalls = 0;
      ApiClient.instance.dio.httpClientAdapter = _FakeAdapter(
        (_) async => _json({'message': 'invalid_token'}, statusCode: 401),
      );
      ApiClient.instance.onUnauthorized = () => unauthorizedCalls++;

      final service = AuthService(api: ApiClient.instance);
      await expectLater(
        () => service.fetchProfile(7, persistSession: false),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
      );
      expect(unauthorizedCalls, 0);
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyPowerSyncGatewayToken),
        'valid-gw-token',
      );
    });

    test(
        'stale in-flight 401 retries with newer token and never clears it',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyPowerSyncGatewayToken: 'old-token',
        AppConstants.keyJwtToken: 'old-token',
      });
      var unauthorizedCalls = 0;
      var refreshCalls = 0;
      final adapter = _FakeAdapter((req) async {
        final auth = req.headers['Authorization']?.toString();
        if (auth == 'Bearer old-token') {
          // Simulate a fresh login saving a new token before the stale 401 returns.
          await SecureStorageService.instance
              .write(AppConstants.keyPowerSyncGatewayToken, 'fresh-token');
          await SecureStorageService.instance.saveToken('fresh-token');
          return _json({'message': 'expired'}, statusCode: 401);
        }
        return _json({'ok': true});
      });
      ApiClient.instance.dio.httpClientAdapter = adapter;
      ApiClient.instance.onUnauthorized = () => unauthorizedCalls++;
      ApiClient.instance.onRefreshToken = ({bool force = false}) async {
        if (force) refreshCalls++;
        return false;
      };

      final response = await ApiClient.instance.get<dynamic>('/JobOrders');

      expect(response.statusCode, 200);
      expect(refreshCalls, 0);
      expect(unauthorizedCalls, 0);
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyPowerSyncGatewayToken),
        'fresh-token',
      );
      expect(adapter.requests.length, 2);
      expect(adapter.requests.last.headers['Authorization'],
          'Bearer fresh-token');
    });

    test(
        'stale FormData 401 does not wipe a newer token written before response arrived',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyPowerSyncGatewayToken: 'old-token',
        AppConstants.keyJwtToken: 'old-token',
      });
      var unauthorizedCalls = 0;
      ApiClient.instance.dio.httpClientAdapter = _FakeAdapter((req) async {
        await SecureStorageService.instance
            .write(AppConstants.keyPowerSyncGatewayToken, 'fresh-token');
        await SecureStorageService.instance.saveToken('fresh-token');
        return _json({'message': 'expired'}, statusCode: 401);
      });
      ApiClient.instance.onUnauthorized = () => unauthorizedCalls++;

      await expectLater(
        () => ApiClient.instance.post<dynamic>(
          '/JobOrders/1',
          data: FormData.fromMap({'note': 'test'}),
        ),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
      );
      expect(unauthorizedCalls, 0);
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyPowerSyncGatewayToken),
        'fresh-token',
      );
    });

    test('skipAuthOption 401 never clears session tokens or fires onUnauthorized',
        () async {
      var unauthorizedCalls = 0;
      ApiClient.instance.dio.httpClientAdapter = _FakeAdapter(
        (_) async => _json({'message': 'unauthorized'}, statusCode: 401),
      );
      ApiClient.instance.onUnauthorized = () => unauthorizedCalls++;

      await expectLater(
        () => ApiClient.instance.get<dynamic>(
          '/v2/public/check',
          options: Options(extra: const {ApiClient.skipAuthOption: true}),
        ),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
      );
      expect(unauthorizedCalls, 0);
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyPowerSyncGatewayToken),
        'valid-gw-token',
      );
    });

    test(
        'LookupsSyncService ignores stale 401 after a fresh login replaced the gateway token',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyPowerSyncGatewayToken: 'old-gw-token',
        AppConstants.keyJwtToken: 'old-gw-token',
      });
      var unauthorizedCalls = 0;
      final gwDio = Dio()
        ..httpClientAdapter = _FakeAdapter((req) async {
          await SecureStorageService.instance
              .write(AppConstants.keyPowerSyncGatewayToken, 'fresh-gw-token');
          await SecureStorageService.instance.saveToken('fresh-gw-token');
          return _json({'message': 'expired'}, statusCode: 401);
        });
      final service = LookupsSyncService(
        lookupsDao: _UnusedLookupsDao(),
        authService: _NullRefreshAuthService(),
        gatewayClient: PowerSyncGatewayClient(
          baseUrl: 'https://gateway.example.com',
          dio: gwDio,
        ),
        onUnauthorized: () => unauthorizedCalls++,
      );

      final synced = await service.sync();

      expect(synced, isFalse);
      expect(unauthorizedCalls, 0);
      expect(
        await SecureStorageService.instance
            .read(AppConstants.keyPowerSyncGatewayToken),
        'fresh-gw-token',
      );
    });

    testWidgets(
        'Work Offline dismisses ReauthDialog without re-popping while keeping banner state until login',
        (tester) async {
      final user = _testUser();
      final authSignals = AuthSignals.forTesting(
        authService: _FakeAuthService(user),
      );
      authSignals.currentUser.value = user;

      // Ignore 401 prompts while login is actively running.
      authSignals.authLoading.value = true;
      authSignals.requireReauth(reason: 'stale');
      expect(authSignals.reauthRequired.value, isFalse);
      authSignals.authLoading.value = false;

      // First expiry triggers modal + banner.
      authSignals.requireReauth(reason: 'Token expired');
      expect(authSignals.reauthRequired.value, isTrue);
      expect(authSignals.reauthPromptDismissed.value, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDialog<bool>(
                  context: context,
                  builder: (_) => ReauthDialog(authSignals: authSignals),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reauth_dialog')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('reauth_offline_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reauth_dialog')), findsNothing);
      expect(authSignals.reauthRequired.value, isTrue);
      expect(authSignals.reauthPromptDismissed.value, isTrue);

      // Repeated background 401s must not un-dismiss the modal.
      authSignals.requireReauth(reason: 'Still expired');
      expect(authSignals.reauthRequired.value, isTrue);
      expect(authSignals.reauthPromptDismissed.value, isTrue);

      // Fresh login resets both flags.
      final ok = await authSignals.login(
        username: user.username,
        password: 'example_password',
      );
      expect(ok, isTrue);
      expect(authSignals.reauthRequired.value, isFalse);
      expect(authSignals.reauthPromptDismissed.value, isFalse);

      // clearReauthPrompt also resets both flags cleanly.
      authSignals.requireReauth(reason: 'Expired again');
      authSignals.dismissReauthDialog();
      authSignals.clearReauthPrompt();
      expect(authSignals.reauthRequired.value, isFalse);
      expect(authSignals.reauthPromptDismissed.value, isFalse);
    });
  });
}
