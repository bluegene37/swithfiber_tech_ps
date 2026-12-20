// Gene - Dec, 19, 2026: regression tests for GPS Play readiness, 401 refresh, stream recovery, inventory isolation, and 200% layouts
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// Gene - Dec, 19, 2026: use app-owned GeoPosition and tracelet models
// import 'package:geolocator/geolocator.dart';
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/services/location_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/app_environment.dart';
import 'package:tracelet/tracelet.dart' as tl;
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/models/gps_models.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/services/device_battery_service.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/services/gps_api_client.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/services/gps_tracking_service.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/storage/gps_queue_store.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/widgets/gps_disclosure_dialog.dart';
import 'package:swithfiber_tech_ps/features/inventory/screens/my_van_stock_screen.dart';
import 'package:swithfiber_tech_ps/features/inventory/signals/inventory_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/settings/screens/settings_screen.dart';
import 'package:swithfiber_tech_ps/features/teams/models/team_models.dart';
import 'package:swithfiber_tech_ps/features/toolkit/screens/network_diagnostic_tool.dart';

class _CapturedReq {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String body;

  const _CapturedReq({
    required this.method,
    required this.uri,
    required this.headers,
    required this.body,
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
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
    }
    final captured = _CapturedReq(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: Map<String, dynamic>.from(options.headers),
      body: bytes.isEmpty ? '' : utf8.decode(bytes, allowMalformed: true),
    );
    requests.add(captured);
    return onFetch(captured);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(dynamic body, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    ApiClient.blockNetworkForTesting = true;
    AppEnvironment.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
  });

  tearDown(() {
    AppEnvironment.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    GpsTrackingService.instance.status.value = GpsTrackingStatus.pausedOffDuty;
    GpsTrackingService.instance.lastError.value = null;
    GpsTrackingService.instance.oemBatteryWarning.value = null;
  });

  group('GPS 401 refresh, disclosure, status, stream recovery & isolation', () {
    test('GpsApiClient.uploadBatch lets HTTP 401 trigger Dio onError interceptor',
        () async {
      var sawOnError401 = false;
      final dio = Dio()
        ..httpClientAdapter = _FakeAdapter(
          (_) async => _json({'detail': 'Expired'}, statusCode: 401),
        );
      dio.interceptors.add(
        InterceptorsWrapper(
          onError: (err, handler) {
            if (err.response?.statusCode == 401) {
              sawOnError401 = true;
            }
            handler.next(err);
          },
        ),
      );
      final client = GpsApiClient(
        dio: dio,
        baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
      );

      final result = await client.uploadBatch(
        pings: [
          GpsPingRecord(
            accountScope: 'staging:tech@switchfiber.ph',
            recordedAtUtc: DateTime.utc(2026, 12, 19, 10, 0, 0),
            latitude: 14.4655,
            longitude: 121.1922,
            isMoving: true,
          ),
        ],
        actorEmail: 'tech@switchfiber.ph',
        actorId: 7,
      );

      expect(sawOnError401, isTrue);
      expect(result, isNull);
    });

    test('disclosure gate blocks tracking until acceptDisclosure is called',
        () async {
      final store = GpsQueueStore.forTesting();
      var permChecks = 0;
      var streamStarts = 0;
      final service = GpsTrackingService.forTesting(
        store: store,
        apiClient: GpsApiClient(
          dio: Dio()
            ..httpClientAdapter = _FakeAdapter(
              (_) async => _json(GpsTrackingConfig.defaults.toJson()),
            ),
          baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
        ),
        permissionChecker: () async {
          permChecks++;
          return true;
        },
        positionStreamFactory: (_) {
          streamStarts++;
          return const Stream<GeoPosition>.empty();
        },
        requireDisclosure: true,
      );
      addTearDown(service.dispose);

      await service.updateTechnicianContext(
        email: 'tech@switchfiber.ph',
        numericUserId: 7,
        environmentMode: AppEnvironmentMode.staging,
      );

      expect(service.status.value, GpsTrackingStatus.disclosureRequired);
      expect(service.requiresInteractiveDisclosure, isTrue);
      expect(permChecks, 0);
      expect(streamStarts, 0);

      await service.acceptDisclosure();

      expect(service.disclosureAccepted.value, isTrue);
      expect(service.requiresInteractiveDisclosure, isFalse);
      expect(permChecks, 1);
      expect(streamStarts, 1);
      expect(service.status.value, GpsTrackingStatus.waitingForFix);
    });

    test('distinguishes locationDisabled from permissionDenied', () async {
      final store = GpsQueueStore.forTesting();
      var serviceEnabled = false;
      var permissionGranted = false;
      final service = GpsTrackingService.forTesting(
        store: store,
        apiClient: GpsApiClient(
          dio: Dio()
            ..httpClientAdapter = _FakeAdapter(
              (_) async => _json(GpsTrackingConfig.defaults.toJson()),
            ),
          baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
        ),
        locationServiceEnabledChecker: () async => serviceEnabled,
        permissionChecker: () async => permissionGranted,
        enablePlatformTracking: false,
      );
      addTearDown(service.dispose);

      await service.updateTechnicianContext(
        email: 'tech@switchfiber.ph',
        numericUserId: 7,
        environmentMode: AppEnvironmentMode.staging,
      );
      expect(service.status.value, GpsTrackingStatus.locationDisabled);

      serviceEnabled = true;
      await service.onAppResumed();
      expect(service.status.value, GpsTrackingStatus.permissionDenied);

      permissionGranted = true;
      await service.onAppResumed();
      expect(service.status.value, GpsTrackingStatus.waitingForFix);
    });

    test('stream recovers after onError, onDone, and policy interval changes',
        () async {
      final store = GpsQueueStore.forTesting();
      var cfgInterval = 20;
      var cfgMinDist = 35;
      final controllers = <StreamController<GeoPosition>>[];
      final service = GpsTrackingService.forTesting(
        store: store,
        apiClient: GpsApiClient(
          dio: Dio()
            ..httpClientAdapter = _FakeAdapter((req) async {
              if (req.uri.path.endsWith('/v2/gps/config')) {
                return _json({
                  ...GpsTrackingConfig.defaults.toJson(),
                  'movingIntervalSeconds': cfgInterval,
                  'minDistanceMeters': cfgMinDist,
                });
              }
              return _json({
                'accepted': 1,
                'skippedDuplicates': 0,
                'rejected': 0,
                'liveUpdated': true,
                'serverTimeUtc': DateTime.now().toUtc().toIso8601String(),
                'recommendedIntervalSeconds': cfgInterval,
                'rejectionReasons': <String>[],
              });
            }),
          baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
        ),
        batteryService: DeviceBatteryService(
          reader: () async => const DeviceBatterySnapshot(batteryPct: 80),
        ),
        permissionChecker: () async => true,
        positionStreamFactory: (_) {
          final c = StreamController<GeoPosition>.broadcast();
          controllers.add(c);
          return c.stream;
        },
      );
      addTearDown(() async {
        for (final c in controllers) {
          if (!c.isClosed) await c.close();
        }
        await service.dispose();
      });

      await service.updateTechnicianContext(
        email: 'tech@switchfiber.ph',
        numericUserId: 7,
        environmentMode: AppEnvironmentMode.staging,
      );
      expect(controllers, hasLength(1));

      // onError drops the broken stream and sets error state.
      controllers.last.addError(StateError('GPS provider reset'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(service.status.value, GpsTrackingStatus.error);
      expect(service.lastError.value, contains('GPS provider reset'));

      // onAppResumed opens a fresh stream.
      await service.onAppResumed();
      expect(controllers, hasLength(2));
      expect(service.status.value, GpsTrackingStatus.waitingForFix);

      // onDone clears the closed stream so onAppResumed restarts it.
      await controllers.last.close();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await service.onAppResumed();
      expect(controllers, hasLength(3));

      // Changing movingIntervalSeconds / minDistanceMeters recreates the stream.
      cfgInterval = 45;
      cfgMinDist = 90;
      await service.refreshConfig();
      expect(controllers, hasLength(4));
    });

    test('flushQueue stops safely if accountScope changes mid-flush', () async {
      final store = GpsQueueStore.forTesting();
      final sentEmails = <String>[];
      late GpsTrackingService service;
      service = GpsTrackingService.forTesting(
        store: store,
        apiClient: GpsApiClient(
          dio: Dio()
            ..httpClientAdapter = _FakeAdapter((req) async {
              if (req.uri.path.endsWith('/v2/gps/config')) {
                return _json({
                  ...GpsTrackingConfig.defaults.toJson(),
                  'maxBatchSize': 1,
                });
              }
              sentEmails.add('${req.headers['X-Actor-Email']}');
              // Switch technician mid-flush after first batch.
              if (sentEmails.length == 1) {
                unawaited(service.updateTechnicianContext(
                  email: 'tech2@switchfiber.ph',
                  numericUserId: 8,
                  environmentMode: AppEnvironmentMode.staging,
                ));
              }
              return _json({
                'accepted': 1,
                'skippedDuplicates': 0,
                'rejected': 0,
                'liveUpdated': true,
                'serverTimeUtc': DateTime.now().toUtc().toIso8601String(),
                'recommendedIntervalSeconds': 20,
                'rejectionReasons': <String>[],
              });
            }),
          baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
        ),
        permissionChecker: () async => true,
        enablePlatformTracking: false,
      );
      addTearDown(service.dispose);

      await service.updateTechnicianContext(
        email: 'tech1@switchfiber.ph',
        numericUserId: 7,
        environmentMode: AppEnvironmentMode.staging,
      );
      await store.enqueue(GpsPingRecord(
        accountScope: 'staging:tech1@switchfiber.ph',
        recordedAtUtc: DateTime.utc(2026, 12, 19, 10, 0, 1),
        latitude: 14.4655,
        longitude: 121.1922,
        isMoving: true,
      ));
      await store.enqueue(GpsPingRecord(
        accountScope: 'staging:tech1@switchfiber.ph',
        recordedAtUtc: DateTime.utc(2026, 12, 19, 10, 0, 30),
        latitude: 14.4660,
        longitude: 121.1928,
        isMoving: true,
      ));

      await service.flushQueue();
      expect(sentEmails, ['tech1@switchfiber.ph']);
      expect(
        await store.countPending(accountScope: 'staging:tech1@switchfiber.ph'),
        1,
      );
    });

    test('flushPendingInBackground stops early when tracking disabled by policy',
        () async {
      final store = GpsQueueStore.forTesting();
      addTearDown(store.close);
      await store.initialize();
      FlutterSecureStorage.setMockInitialValues({
        'last_synced_user_email': 'tech1@switchfiber.ph',
        'powersync_numeric_user_id': '7',
        'app_environment_mode': 'staging',
      });
      await store.enqueue(GpsPingRecord(
        accountScope: 'staging:tech1@switchfiber.ph',
        recordedAtUtc: DateTime.utc(2026, 12, 19, 10, 0, 1),
        latitude: 14.4655,
        longitude: 121.1922,
        isMoving: true,
      ));
      await store.enqueue(GpsPingRecord(
        accountScope: 'staging:tech1@switchfiber.ph',
        recordedAtUtc: DateTime.utc(2026, 12, 19, 10, 0, 30),
        latitude: 14.4660,
        longitude: 121.1928,
        isMoving: true,
      ));

      var uploadCalls = 0;
      final apiClient = GpsApiClient(
        dio: Dio()
          ..httpClientAdapter = _FakeAdapter((req) async {
            if (req.uri.path.endsWith('/v2/gps/config')) {
              return _json({
                ...GpsTrackingConfig.defaults.toJson(),
                'maxBatchSize': 1,
              });
            }
            uploadCalls++;
            return _json({
              'accepted': 0,
              'skippedDuplicates': 0,
              'rejected': 1,
              'liveUpdated': false,
              'serverTimeUtc': DateTime.now().toUtc().toIso8601String(),
              'recommendedIntervalSeconds': 20,
              'rejectionReasons': ['GPS tracking is disabled by administrator'],
            });
          }),
        baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
      );

      await GpsTrackingService.flushPendingInBackground(
        store: store,
        apiClient: apiClient,
      );
      expect(uploadCalls, 1);
      expect(
        await store.countPending(accountScope: 'staging:tech1@switchfiber.ph'),
        1,
      );
    });
  });

  group('InventorySignals isolation & logout cleanup', () {
    test('does not query unfiltered stock when signed out and clears on reset',
        () async {
      final db = AppDatabase.forTesting();
      final auth = AuthSignals.forTesting();
      final signals = InventorySignals.create(database: db, authSignals: auth);
      addTearDown(() async {
        signals.dispose();
        await db.close();
      });

      await db.execute(
        'INSERT INTO inv_items '
        '(id, sku_code, item_name, display_name, tracking_mode, field_scope, stock_unit, consume_unit, conversion_factor, reorder_level_base, is_active) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          10,
          'DROP-1C',
          '1 CORE DROP CABLE',
          '1 CORE DROP CABLE',
          'CONSUMABLE',
          'FTTH',
          'DRUM',
          'METER',
          1000.0,
          200.0,
          1,
        ],
      );
      await db.execute(
        'INSERT INTO team_stock_balances '
        '(id, location_id, team_id, item_id, qty_on_hand_base, qty_reserved_base, total_stock_in_base) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        ['bal-a', 2, 5, 10, 500.0, 0.0, 1000.0],
      );

      // Signed out: stays empty.
      await signals.refresh();
      expect(signals.teamStock.value, isEmpty);

      // Sign in as Team 5 -> loads stock.
      auth.currentUser.value = UserModel(
        id: 7,
        username: 'tech1',
        email: 'tech1@switchfiber.ph',
        teams: const [
          UserTeamSummary(id: 5, code: 'TEAM_ALPHA', name: 'Team Alpha'),
        ],
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(signals.teamStock.value, hasLength(1));

      // Account change clears signals cleanly.
      signals.resetForAccountChange();
      expect(signals.teamStock.value, isEmpty);
      expect(signals.serializedUnits.value, isEmpty);
      expect(signals.borrowedLogs.value, isEmpty);
      expect(signals.transferForms.value, isEmpty);
    });
  });

  group('Compact 320px / 200% text-scale UI regressions', () {
    testWidgets('GpsDisclosureDialog renders without overflow at 320x568 200%',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);

      bool? outcome;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    outcome = await GpsDisclosureDialog.show(ctx);
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('gps_disclosure_dialog')), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('gps_disclosure_continue_button')),
      );
      await tester.tap(
        find.byKey(const ValueKey('gps_disclosure_continue_button')),
      );
      await tester.pumpAndSettle();
      expect(outcome, isTrue);
    });

    testWidgets(
        'SettingsScreen renders GPS recovery actions, error text, and GPON sheet at 200%',
        (tester) async {
      final db = AppDatabase.forTesting();
      final jobs = JobsSignals(JobRepository(db.jobOrdersDao));
      addTearDown(() async {
        await jobs.dispose();
        await db.close();
      });

      tester.view.devicePixelRatio = 2.625;
      tester.view.physicalSize = const Size(412 * 2.625, 915 * 2.625);
      addTearDown(tester.view.reset);

      for (final st in const [
        GpsTrackingStatus.disclosureRequired,
        GpsTrackingStatus.locationDisabled,
        GpsTrackingStatus.permissionDenied,
      ]) {
        GpsTrackingService.instance.status.value = st;
        GpsTrackingService.instance.lastError.value =
            'Sample GPS error message for layout check';
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: SettingsScreen(
                authSignals: AuthSignals.forTesting(),
                jobsSignals: jobs,
              ),
            ),
          ),
        );
        await tester.pump();
        final fixRow = find.byKey(const ValueKey('settings_gps_fix_action'));
        await tester.scrollUntilVisible(
          fixRow,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(fixRow, findsOneWidget);
        expect(
          find.byKey(const ValueKey('settings_gps_error_row')),
          findsOneWidget,
        );
      }

      // Open GPON Optical Power Standards sheet and verify Close tooltip.
      final gponRow = find.text('GPON Optical Power Standards');
      await tester.scrollUntilVisible(
        gponRow,
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(gponRow);
      await tester.pumpAndSettle();
      await tester.tap(gponRow);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'NetworkDiagnosticTool uses active environment host and renders at 375x812 200%',
        (tester) async {
      AppEnvironment.instance.configurePresetsForTesting(
        stagingApiUrl: 'https://staging-api.switchfiber.ph/api',
      );
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: NetworkDiagnosticTool(),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('staging-api.switchfiber.ph:443'), findsOneWidget);
    });

    testWidgets(
        'MyVanStockScreen renders 4 segments without overflow at 320x568 200%',
        (tester) async {
      late AppDatabase db;
      late InventorySignals signals;
      final auth = AuthSignals.forTesting();

      await tester.runAsync(() async {
        auth.currentUser.value = UserModel(
          id: 7,
          username: 'tech1',
          email: 'tech1@switchfiber.ph',
          teams: const [
            UserTeamSummary(id: 5, code: 'TEAM_ALPHA', name: 'Team Alpha'),
          ],
        );
        db = AppDatabase.forTesting();
        signals = InventorySignals.create(database: db, authSignals: auth);
      });
      addTearDown(() async {
        signals.dispose();
        await db.close();
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: MyVanStockScreen(signals: signals),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Stock (0)'), findsOneWidget);
      expect(find.text('MTF (0)'), findsOneWidget);
    });
  });

  // Gene - Dec, 19, 2026: tracelet migration, headless task, and Play background disclosure tests
  group('Tracelet migration & headless background tracking', () {
    test('GeoPosition.fromTraceletLocation maps fix fields accurately', () {
      final loc = tl.Location(
        coords: const tl.Coords(
          latitude: 14.469586,
          longitude: 121.195615,
          accuracy: 9.5,
          altitude: 42.0,
          altitudeAccuracy: 3.0,
          heading: 135.0,
          headingAccuracy: 4.0,
          speed: 8.5,
          speedAccuracy: 0.5,
        ),
        timestamp: '2026-12-19T12:00:00.000Z',
        isMoving: true,
        uuid: 'loc-1',
        odometer: 120.0,
        isMock: true,
        battery: const tl.LocationBattery(level: 0.78, isCharging: true),
      );

      final pos = GeoPosition.fromTraceletLocation(loc);
      expect(pos.latitude, 14.469586);
      expect(pos.longitude, 121.195615);
      expect(pos.accuracy, 9.5);
      expect(pos.altitude, 42.0);
      expect(pos.altitudeAccuracy, 3.0);
      expect(pos.heading, 135.0);
      expect(pos.headingAccuracy, 4.0);
      expect(pos.speed, 8.5);
      expect(pos.speedAccuracy, 0.5);
      expect(pos.isMocked, isTrue);
      expect(pos.timestamp, DateTime.utc(2026, 12, 19, 12, 0, 0));
    });

    test('LocationService.distanceBetween computes haversine distance', () {
      final dist = LocationService().distanceBetween(
        startLat: 14.469586,
        startLng: 121.195615,
        endLat: 14.479586,
        endLng: 121.195615,
      );
      expect(dist, inInclusiveRange(1100, 1125));
    });

    test('handleHeadlessEvent enqueues and uploads location with snapshot meta',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyLastSyncedUserEmail: 'tech@switchfiber.ph',
        AppConstants.keyPowerSyncNumericUserId: '7',
        AppConstants.keyAppEnvironmentMode: 'staging',
        AppConstants.keyGpsTrackingOnDuty: 'true',
        AppConstants.keyGpsContextSnapshot: jsonEncode({
          'teamId': 4,
          'workClockSessionId': 99,
          'entityType': 'JOB_ORDER',
          'entityId': 512,
          'maxAccuracyMeters': 80,
          'hasActiveClock': true,
        }),
      });
      final storage = SecureStorageService.instance;
      final store = GpsQueueStore.forTesting();
      addTearDown(store.close);
      final uploadedPayloads = <Map<String, dynamic>>[];
      final api = GpsApiClient(
        dio: Dio()
          ..httpClientAdapter = _FakeAdapter((req) async {
            if (req.uri.path.endsWith('/v2/gps/config')) {
              return _json(GpsTrackingConfig.defaults.toJson());
            }
            uploadedPayloads
                .add(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
            return _json({
              'accepted': 1,
              'skippedDuplicates': 0,
              'rejected': 0,
              'liveUpdated': true,
              'serverTimeUtc': DateTime.now().toUtc().toIso8601String(),
              'recommendedIntervalSeconds': 20,
              'rejectionReasons': <String>[],
            });
          }),
        baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
      );

      final handled = await GpsTrackingService.handleHeadlessEvent(
        const tl.HeadlessEvent(
          name: 'location',
          event: {
            'uuid': 'headless-1',
            'timestamp': '2026-12-19T12:30:00.000Z',
            'is_moving': true,
            'odometer': 50.0,
            'is_mock': false,
            'coords': {
              'latitude': 14.469586,
              'longitude': 121.195615,
              'accuracy': 12.0,
              'speed': 5.0,
              'heading': 90.0,
            },
            'battery': {
              'level': 0.64,
              'is_charging': true,
            },
          },
        ),
        storage: storage,
        store: store,
        apiClient: api,
        restoreApiEnvironment: false,
      );

      expect(handled, isTrue);
      expect(uploadedPayloads, hasLength(1));
      final pings = uploadedPayloads.single['pings'] as List;
      expect(pings, hasLength(1));
      final ping = Map<String, dynamic>.from(pings.single as Map);
      expect(ping['teamId'], 4);
      expect(ping['workClockSessionId'], 99);
      expect(ping['entityType'], 'JOB_ORDER');
      expect(ping['entityId'], 512);
      expect(ping['batteryPct'], 64);
      expect(ping['isCharging'], isTrue);
      expect(ping['activityState'], GpsActivityState.moving);
    });

    test('handleHeadlessEvent stops tracker when off duty without work clock',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyLastSyncedUserEmail: 'tech@switchfiber.ph',
        AppConstants.keyPowerSyncNumericUserId: '7',
        AppConstants.keyGpsTrackingOnDuty: 'false',
        AppConstants.keyGpsContextSnapshot: jsonEncode({
          'hasActiveClock': false,
        }),
      });
      final storage = SecureStorageService.instance;
      final store = GpsQueueStore.forTesting();
      addTearDown(store.close);
      var stopCalls = 0;

      final handled = await GpsTrackingService.handleHeadlessEvent(
        const tl.HeadlessEvent(
          name: 'location',
          event: {
            'uuid': 'headless-off',
            'timestamp': '2026-12-19T12:31:00.000Z',
            'is_moving': false,
            'odometer': 0.0,
            'coords': {
              'latitude': 14.469586,
              'longitude': 121.195615,
              'accuracy': 10.0,
            },
          },
        ),
        storage: storage,
        store: store,
        stopNativeTracker: () async {
          stopCalls++;
        },
        restoreApiEnvironment: false,
      );

      expect(handled, isFalse);
      expect(stopCalls, 1);
      expect(
        await store.countPending(accountScope: 'staging:tech@switchfiber.ph'),
        0,
      );
    });

    test('handleHeadlessEvent drops fixes failing the max accuracy noise gate',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyLastSyncedUserEmail: 'tech@switchfiber.ph',
        AppConstants.keyPowerSyncNumericUserId: '7',
        AppConstants.keyGpsTrackingOnDuty: 'true',
        AppConstants.keyGpsContextSnapshot: jsonEncode({
          'maxAccuracyMeters': 40,
          'hasActiveClock': false,
        }),
      });
      final storage = SecureStorageService.instance;
      final store = GpsQueueStore.forTesting();
      addTearDown(store.close);

      final handled = await GpsTrackingService.handleHeadlessEvent(
        const tl.HeadlessEvent(
          name: 'location',
          event: {
            'uuid': 'headless-noisy',
            'timestamp': '2026-12-19T12:32:00.000Z',
            'is_moving': false,
            'odometer': 0.0,
            'coords': {
              'latitude': 14.469586,
              'longitude': 121.195615,
              'accuracy': 120.0,
            },
          },
        ),
        storage: storage,
        store: store,
        restoreApiEnvironment: false,
      );

      expect(handled, isFalse);
      expect(
        await store.countPending(accountScope: 'staging:tech@switchfiber.ph'),
        0,
      );
    });

    testWidgets('GpsDisclosureDialog states closed-app background tracking',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: GpsDisclosureDialog()),
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('even when the app is closed or not in use'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Allow all the time'),
        findsOneWidget,
      );
    });

    // Gene - Dec, 19, 2026: test OEM battery warning, structured geofence headless event, and Doctor row
    test('refreshOemBatteryHealth flags aggressive unexempt OEM and clears when exempt',
        () async {
      final service = GpsTrackingService.forTesting(
        store: GpsQueueStore.forTesting(),
        apiClient: GpsApiClient(
          dio: Dio()..httpClientAdapter = _FakeAdapter((_) async => _json({})),
          baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
        ),
      );
      addTearDown(service.dispose);

      await service.refreshOemBatteryHealth(
        settingsHealthLoader: () async => {
          'manufacturer': 'Xiaomi',
          'isAggressiveOem': true,
        },
        batteryOptExemptLoader: () async => false,
      );
      expect(service.oemBatteryWarning.value, contains('Xiaomi'));

      await service.refreshOemBatteryHealth(
        settingsHealthLoader: () async => {
          'manufacturer': 'Xiaomi',
          'isAggressiveOem': true,
        },
        batteryOptExemptLoader: () async => true,
      );
      expect(service.oemBatteryWarning.value, isNull);
    });

    test('handleHeadlessEvent processes structured geofence ENTER with extras',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyLastSyncedUserEmail: 'tech@switchfiber.ph',
        AppConstants.keyPowerSyncNumericUserId: '7',
        AppConstants.keyAppEnvironmentMode: 'staging',
        AppConstants.keyGpsTrackingOnDuty: 'true',
        AppConstants.keyGpsContextSnapshot: jsonEncode({
          'teamId': 4,
          'maxAccuracyMeters': 80,
          'hasActiveClock': false,
        }),
      });
      final storage = SecureStorageService.instance;
      final store = GpsQueueStore.forTesting();
      addTearDown(store.close);
      final uploadedPayloads = <Map<String, dynamic>>[];
      final api = GpsApiClient(
        dio: Dio()
          ..httpClientAdapter = _FakeAdapter((req) async {
            if (req.uri.path.endsWith('/v2/gps/config')) {
              return _json(GpsTrackingConfig.defaults.toJson());
            }
            uploadedPayloads
                .add(Map<String, dynamic>.from(jsonDecode(req.body) as Map));
            return _json({
              'accepted': 1,
              'skippedDuplicates': 0,
              'rejected': 0,
              'liveUpdated': true,
              'serverTimeUtc': DateTime.now().toUtc().toIso8601String(),
              'recommendedIntervalSeconds': 20,
              'rejectionReasons': <String>[],
            });
          }),
        baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
      );

      final handled = await GpsTrackingService.handleHeadlessEvent(
        const tl.HeadlessEvent(
          name: 'geofence',
          event: {
            'geofence': {
              'identifier': 'jo-888',
              'action': 'ENTER',
              'extras': {
                'entityType': 'JOB_ORDER',
                'entityId': 888,
              },
            },
            'uuid': 'geo-1',
            'timestamp': '2026-12-19T13:00:00.000Z',
            'is_moving': false,
            'odometer': 0.0,
            'coords': {
              'latitude': 14.469586,
              'longitude': 121.195615,
              'accuracy': 15.0,
            },
            'battery': {'level': 0.72, 'is_charging': false},
          },
        ),
        storage: storage,
        store: store,
        apiClient: api,
        restoreApiEnvironment: false,
      );

      expect(handled, isTrue);
      expect(uploadedPayloads, hasLength(1));
      final ping = Map<String, dynamic>.from(
        (uploadedPayloads.single['pings'] as List).single as Map,
      );
      expect(ping['activityState'], GpsActivityState.onSite);
      expect(ping['entityType'], 'JOB_ORDER');
      expect(ping['entityId'], 888);
    });

    testWidgets(
        'SettingsScreen shows OEM battery warning row and debug Tracelet Doctor row',
        (tester) async {
      final db = AppDatabase.forTesting();
      final jobs = JobsSignals(JobRepository(db.jobOrdersDao));
      addTearDown(() async {
        await jobs.dispose();
        await db.close();
      });

      GpsTrackingService.instance.oemBatteryWarning.value =
          'Xiaomi battery saver may stop background GPS · Tap to whitelist';

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: SettingsScreen(
            authSignals: AuthSignals.forTesting(),
            jobsSignals: jobs,
          ),
        ),
      );
      await tester.pump();

      final oemRow = find.byKey(const ValueKey('settings_gps_oem_battery_row'));
      await tester.scrollUntilVisible(
        oemRow,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(oemRow, findsOneWidget);

      final doctorRow =
          find.byKey(const ValueKey('settings_gps_doctor_debug_row'));
      await tester.scrollUntilVisible(
        doctorRow,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(doctorRow, findsOneWidget);
    });

    // Gene - Dec, 20, 2026: ensureReady runs before LocationService.checkPermission queries provider state
    test('LocationService.checkPermission calls ensureReady before checking provider state',
        () async {
      final service = LocationService();
      var readyCalled = false;
      service.ensureReady = () async {
        readyCalled = true;
        throw StateError('stop before native channel in unit test');
      };

      final granted = await service.checkPermission();
      expect(readyCalled, isTrue);
      expect(granted, isFalse);
    });
  });
}
