import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// Gene - Dec, 19, 2026: use app-owned GeoPosition instead of geolocator Position
// import 'package:geolocator/geolocator.dart';
import 'package:path/path.dart' as p;
import 'package:powersync/powersync.dart' hide Column;
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/services/location_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/app_environment.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/models/gps_models.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/services/device_battery_service.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/services/gps_api_client.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/services/gps_tracking_service.dart';
import 'package:swithfiber_tech_ps/features/gps_tracking/storage/gps_queue_store.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/settings/screens/settings_screen.dart';

class _CapturedGpsRequest {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String rawBody;

  const _CapturedGpsRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.rawBody,
  });

  Map<String, dynamic> get jsonBody => rawBody.trim().isEmpty
      ? const <String, dynamic>{}
      : Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
}

class _FakeGpsHttpAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedGpsRequest req) handler;
  final List<_CapturedGpsRequest> requests = [];

  _FakeGpsHttpAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final c in requestStream) {
        chunks.addAll(c);
      }
    }
    final rawBody =
        chunks.isEmpty ? '' : utf8.decode(chunks, allowMalformed: true);
    final captured = _CapturedGpsRequest(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: Map<String, dynamic>.from(options.headers),
      rawBody: rawBody,
    );
    requests.add(captured);
    return handler(captured);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(dynamic body, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

GeoPosition _pos({
  required double lat,
  required double lng,
  double accuracy = 8.0,
  double speedMps = 0.0,
  double heading = 0.0,
  bool isMocked = false,
  DateTime? timestamp,
}) =>
    GeoPosition(
      latitude: lat,
      longitude: lng,
      timestamp: timestamp ?? DateTime.utc(2026, 12, 17, 6, 0, 0),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 1,
      heading: heading,
      headingAccuracy: 1,
      speed: speedMps,
      speedAccuracy: 1,
      isMocked: isMocked,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    ApiClient.blockNetworkForTesting = true;
  });

  group('GpsTrackingConfig & GpsPingRecord contracts', () {
    test('GpsTrackingConfig.fromJson parses and clamps server bounds', () {
      final cfg = GpsTrackingConfig.fromJson({
        'schemaReady': true,
        'trackingEnabled': true,
        'shiftOnly': false,
        'movingIntervalSeconds': 2,
        'minDistanceMeters': 9999,
        'stationaryHeartbeatSeconds': 180,
        'maxAccuracyMeters': 75,
        'rawRetentionDays': 90,
        'liveStaleMinutes': 10,
        'maxBatchSize': 500,
        'updatedBy': 'admin@switchfiber.ph',
        'updatedAtUtc': '2026-12-17T04:00:00Z',
      });

      expect(cfg.schemaReady, isTrue);
      expect(cfg.trackingEnabled, isTrue);
      expect(cfg.shiftOnly, isFalse);
      expect(cfg.movingIntervalSeconds, 5);
      expect(cfg.minDistanceMeters, 500);
      expect(cfg.stationaryHeartbeatSeconds, 180);
      expect(cfg.maxAccuracyMeters, 75);
      expect(cfg.rawRetentionDays, 90);
      expect(cfg.liveStaleMinutes, 10);
      expect(cfg.maxBatchSize, 250);
      expect(cfg.updatedBy, 'admin@switchfiber.ph');
    });

    test('GpsPingRecord.toApiJson matches SwitchReadApi GpsPingInput schema',
        () {
      final recorded = DateTime.utc(2026, 12, 17, 4, 15, 22, 875);
      final now = DateTime.utc(2026, 12, 17, 4, 20, 0);
      final ping = GpsPingRecord(
        accountScope: 'staging:tech@switchfiber.ph',
        recordedAtUtc: recorded,
        latitude: 14.46551234,
        longitude: 121.19223456,
        accuracyMeters: 12,
        speedKmh: 28.44,
        headingDeg: -15,
        batteryPct: 82,
        isMoving: true,
        isMocked: false,
        isCharging: true,
        activityState: 'MOVING',
        teamId: 7,
        workClockSessionId: 108,
        entityType: 'JO',
        entityId: 5251,
      );

      final json = ping.toApiJson(nowUtc: now);
      expect(json['recordedAtUtc'], '2026-12-17T04:15:22.000Z');
      expect(json['latitude'], 14.465512);
      expect(json['longitude'], 121.192235);
      expect(json['accuracyMeters'], 12);
      expect(json['speedKmh'], 28.4);
      expect(json['headingDeg'], 345);
      expect(json['batteryPct'], 82);
      expect(json['isMoving'], isTrue);
      expect(json['isMocked'], isFalse);
      expect(json['isCharging'], isTrue);
      expect(json['isOfflineBackfill'], isTrue);
      expect(json['activityState'], 'MOVING');
      expect(json['teamId'], 7);
      expect(json['workClockSessionId'], 108);
      expect(json['entityType'], 'JOB_ORDER');
      expect(json['entityId'], 5251);
    });
  });

  group('GpsQueueStore isolation, deduplication, and pruning', () {
    test('deduplicates 1-second UTC per account_scope and prunes expired rows',
        () async {
      final store = GpsQueueStore.forTesting();
      addTearDown(store.close);
      await store.initialize();

      final t0 = DateTime.utc(2026, 12, 17, 5, 0, 10);
      await store.enqueue(GpsPingRecord(
        accountScope: 'staging:tech1@switchfiber.ph',
        recordedAtUtc: t0,
        latitude: 14.465,
        longitude: 121.192,
        isMoving: true,
      ));
      // Same second (with fractional ms) replaces previous row for same scope.
      await store.enqueue(GpsPingRecord(
        accountScope: 'staging:tech1@switchfiber.ph',
        recordedAtUtc: t0.add(const Duration(milliseconds: 600)),
        latitude: 14.466,
        longitude: 121.193,
        isMoving: true,
      ));
      // Different environment or technician stays isolated.
      await store.enqueue(GpsPingRecord(
        accountScope: 'live:tech1@switchfiber.ph',
        recordedAtUtc: t0,
        latitude: 14.470,
        longitude: 121.199,
        isMoving: false,
      ));
      // Expired 35-day-old row.
      await store.enqueue(GpsPingRecord(
        accountScope: 'staging:tech1@switchfiber.ph',
        recordedAtUtc: t0.subtract(const Duration(days: 35)),
        latitude: 14.461,
        longitude: 121.191,
        isMoving: false,
      ));

      expect(await store.countPending(accountScope: 'staging:tech1@switchfiber.ph'),
          2);
      expect(
          await store.countPending(accountScope: 'live:tech1@switchfiber.ph'), 1);

      final pruned = await store.pruneExpired(nowUtc: t0);
      expect(pruned, 1);

      final stagingBatch =
          await store.peekBatch(accountScope: 'staging:tech1@switchfiber.ph');
      expect(stagingBatch, hasLength(1));
      expect(stagingBatch.single.latitude, 14.466);

      await store.deleteByIds([stagingBatch.single.id!]);
      expect(await store.countPending(accountScope: 'staging:tech1@switchfiber.ph'),
          0);
      expect(
          await store.countPending(accountScope: 'live:tech1@switchfiber.ph'), 1);
    });
  });

  group('GpsTrackingService adaptive capture, WorkClock, and batch upload', () {
    test('enforces noise gate, moving interval, heading delta, and batch flush',
        () async {
      final store = GpsQueueStore.forTesting();
      addTearDown(store.close);

      var now = DateTime.utc(2026, 12, 17, 6, 0, 0);
      var returnServerError = false;
      late _FakeGpsHttpAdapter adapter;
      adapter = _FakeGpsHttpAdapter((req) async {
        if (req.uri.path.endsWith('/v2/gps/config')) {
          return _jsonResponse(GpsTrackingConfig.defaults.toJson());
        }
        if (returnServerError) {
          return _jsonResponse({'detail': 'Temporary outage'}, statusCode: 503);
        }
        final body = req.jsonBody;
        final count = (body['pings'] as List).length;
        return _jsonResponse({
          'accepted': count,
          'skippedDuplicates': 0,
          'rejected': 0,
          'liveUpdated': true,
          'serverTimeUtc': now.toIso8601String(),
          'recommendedIntervalSeconds': 20,
          'rejectionReasons': <String>[],
        });
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final apiClient = GpsApiClient(
        dio: dio,
        baseUrlResolver: () => 'https://staging-api.switchfiber.ph/api',
        clock: () => now,
      );
      final service = GpsTrackingService.forTesting(
        store: store,
        apiClient: apiClient,
        batteryService: DeviceBatteryService(
          reader: () async =>
              const DeviceBatterySnapshot(batteryPct: 88, isCharging: true),
        ),
        permissionChecker: () async => true,
        clock: () => now,
        enablePlatformTracking: false,
      );
      addTearDown(service.dispose);

      await service.updateTechnicianContext(
        email: 'tech@switchfiber.ph',
        numericUserId: 42,
        teamId: 5,
        environmentMode: AppEnvironmentMode.staging,
      );

      // 1. Noise gate rejects (0,0) and accuracy > 100m.
      expect(await service.handlePosition(_pos(lat: 0.0, lng: 0.0)), isFalse);
      expect(
        await service.handlePosition(
          _pos(lat: 14.4655, lng: 121.1922, accuracy: 150.0),
        ),
        isFalse,
      );
      expect(await store.countPending(), 0);

      // 2. First valid fix records immediately and triggers flush -> HTTP 200.
      expect(
        await service.handlePosition(
          _pos(lat: 14.4655, lng: 121.1922, speedMps: 0.0, heading: 90),
        ),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(service.pendingCount.value, 0);

      // 3. Simulate offline/503; stationary ping (<35m, <3km/h) is suppressed.
      returnServerError = true;
      now = now.add(const Duration(seconds: 10));
      expect(
        await service.handlePosition(
          _pos(lat: 14.46551, lng: 121.19221, speedMps: 0.2, heading: 92),
        ),
        isFalse,
      );

      // 4. Moving ping before 20s without 25deg heading change is skipped;
      //    heading change >= 25deg after >= 5s IS recorded.
      now = now.add(const Duration(seconds: 8));
      expect(
        await service.handlePosition(
          _pos(lat: 14.4657, lng: 121.1924, speedMps: 8.0, heading: 130),
        ),
        isTrue,
      );

      // 5. Another moving ping after >= 20s is recorded.
      now = now.add(const Duration(seconds: 21));
      expect(
        await service.handlePosition(
          _pos(lat: 14.4665, lng: 121.1930, speedMps: 9.0, heading: 132),
        ),
        isTrue,
      );
      expect(service.pendingCount.value, 2);

      // Flush while server still returning 503 preserves rows locally.
      final failedFlush = await service.flushQueue();
      expect(failedFlush, 0);
      expect(service.pendingCount.value, 2);

      // 6. Server recovers -> flushQueue uploads batch & clears local rows.
      returnServerError = false;
      final uploaded = await service.flushQueue();
      expect(uploaded, 2);
      expect(service.pendingCount.value, 0);

      final batchReqs = adapter.requests
          .where((r) => r.uri.path.endsWith('/v2/gps/pings/batch'))
          .toList();
      expect(batchReqs, isNotEmpty);
      expect(batchReqs.last.headers['X-App-Source'], 'MOBILE_TECH_APP');
      expect(batchReqs.last.headers['X-Actor-Email'], 'tech@switchfiber.ph');
      expect(batchReqs.last.headers['X-Actor-Id'], '42');
      expect(batchReqs.last.jsonBody['heartbeatOnly'], isFalse);
      final pingsPayload = batchReqs.last.jsonBody['pings'] as List;
      expect(pingsPayload, hasLength(2));
      expect(pingsPayload.first['batteryPct'], 88);
      expect(pingsPayload.first['isCharging'], isTrue);
      expect(pingsPayload.first['activityState'], 'MOVING');
    });

    test('stationary heartbeat sends heartbeatOnly: true without queueing rows',
        () async {
      final store = GpsQueueStore.forTesting();
      addTearDown(store.close);

      var now = DateTime.utc(2026, 12, 17, 7, 0, 0);
      late _FakeGpsHttpAdapter adapter;
      adapter = _FakeGpsHttpAdapter((req) async {
        if (req.uri.path.endsWith('/v2/gps/config')) {
          return _jsonResponse(GpsTrackingConfig.defaults.toJson());
        }
        return _jsonResponse({
          'accepted': 0,
          'skippedDuplicates': 0,
          'rejected': 0,
          'liveUpdated': true,
          'serverTimeUtc': now.toIso8601String(),
          'recommendedIntervalSeconds': 240,
          'rejectionReasons': <String>[],
        });
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final apiClient = GpsApiClient(
        dio: dio,
        baseUrlResolver: () => 'https://admin.switchfiber.ph/api',
        clock: () => now,
      );
      final service = GpsTrackingService.forTesting(
        store: store,
        apiClient: apiClient,
        batteryService: DeviceBatteryService(
          reader: () async =>
              const DeviceBatterySnapshot(batteryPct: 65, isCharging: false),
        ),
        currentPositionGetter: () async =>
            _pos(lat: 14.4701, lng: 121.1951, speedMps: 0.0),
        permissionChecker: () async => true,
        clock: () => now,
        enablePlatformTracking: false,
      );
      addTearDown(service.dispose);

      final runningClock = WorkClockSession(
        id: 'uid-1',
        serverId: 901,
        entityType: WorkClockEntityType.jobOrder,
        entityId: 5251,
        userId: 42,
        status: WorkClockStatus.running,
        startedAtUtc: now,
        createdAtUtc: now,
        modifiedAtUtc: now,
      );

      await service.updateTechnicianContext(
        email: 'tech@switchfiber.ph',
        numericUserId: 42,
        environmentMode: AppEnvironmentMode.live,
        activeClock: runningClock,
      );

      final sent = await service.sendStationaryHeartbeat(force: true);
      expect(sent, isTrue);
      expect(await store.countPending(), 0);

      final hbReq = adapter.requests
          .lastWhere((r) => r.uri.path.endsWith('/v2/gps/pings/batch'));
      expect(hbReq.jsonBody['heartbeatOnly'], isTrue);
      final ping = (hbReq.jsonBody['pings'] as List).single as Map;
      expect(ping['activityState'], 'ON_SITE');
      expect(ping['workClockSessionId'], 901);
      expect(ping['entityType'], 'JOB_ORDER');
      expect(ping['entityId'], 5251);
      expect(ping['batteryPct'], 65);

      // Event pin on WorkClock stop -> IDLE, then Off Duty -> OFF_DUTY.
      now = now.add(const Duration(seconds: 30));
      await service.updateTechnicianContext(
        email: 'tech@switchfiber.ph',
        numericUserId: 42,
        environmentMode: AppEnvironmentMode.live,
        activeClock: null,
      );
      await service.recordEventPin(activityState: GpsActivityState.idle);
      now = now.add(const Duration(seconds: 10));
      await service.setOnDuty(false);
      expect(service.isOnDuty.value, isFalse);
      expect(service.status.value, GpsTrackingStatus.pausedOffDuty);
    });
  });

  group('PowerSync isolation & Scheduled-only queue preservation', () {
    test(
        'GPS never writes to PowerSync ps_crud and Rescheduled JO/SO stay hidden without losing SQLite or sync data',
        () async {
      final dir = Directory.systemTemp.createTempSync('sf_gps_ps_iso_');
      final psDb = await Zone.root.run(
        () async => PowerSyncDatabase(
          schema: powerSyncReplicatedSchema,
          path: p.join(dir.path, 'ps_rep.db'),
        ),
      );
      await Zone.root.run(() => psDb.initialize());
      final appDb = AppDatabase(psDb);
      final gpsStore = GpsQueueStore.forTesting();

      addTearDown(() async {
        await gpsStore.close();
        await psDb.close();
        try {
          if (dir.existsSync()) {
            dir.deleteSync(recursive: true);
          }
        } catch (_) {}
      });

      final repo = JobRepository(appDb.jobOrdersDao, isReplicatedMode: () => true);
      final jobsSignals = JobsSignals(repo, isReplicatedMode: () => true);
      final soSignals = ServiceOrdersSignals(
        dao: appDb.serviceOrdersDao,
        isReplicatedMode: () => true,
      );
      addTearDown(() async {
        await jobsSignals.dispose();
        await soSignals.dispose();
      });

      await appDb.jobOrdersDao.insertAllJobs([
        JobOrderDto(
          id: 101,
          ticketNumber: 'JO-101',
          customerName: 'Scheduled JO Client',
          address: '101 Fiber St',
          status: 'Scheduled',
          assignedEmail: 'tech@switchfiber.ph',
        ),
        JobOrderDto(
          id: 102,
          ticketNumber: 'JO-102',
          customerName: 'Rescheduled JO Client',
          address: '102 Fiber St',
          status: 'Rescheduled',
          statusRemarks: 'Bad Weather',
          assignedEmail: 'tech@switchfiber.ph',
        ),
      ], synced: true);

      await appDb.serviceOrdersDao.insertAllOrders([
        const ServiceOrderDto(
          id: 201,
          accountNumber: 'SO-201',
          fullName: 'Scheduled SO Client',
          contactNumber: '09170000201',
          emailAddress: 's201@example.com',
          address: '201 Fiber St',
          concern: 'No Connection',
          supportStatus: 'Open',
          visitStatus: 'Scheduled',
          assignedEmail: 'tech@switchfiber.ph',
        ),
        const ServiceOrderDto(
          id: 202,
          accountNumber: 'SO-202',
          fullName: 'Rescheduled SO Client',
          contactNumber: '09170000202',
          emailAddress: 's202@example.com',
          address: '202 Fiber St',
          concern: 'No Connection',
          supportStatus: 'Resolved',
          visitStatus: 'Rescheduled',
          visitRemarks: 'Customer Unavailable',
          assignedEmail: 'tech@switchfiber.ph',
        ),
      ], synced: true);

      // Clear any initial seed entries in ps_crud before testing GPS isolation.
      await psDb.execute('DELETE FROM ps_crud');

      // Enqueue GPS ping in standalone gps_queue DB.
      await gpsStore.enqueue(GpsPingRecord(
        accountScope: 'staging:tech@switchfiber.ph',
        recordedAtUtc: DateTime.utc(2026, 12, 17, 6, 0, 0),
        latitude: 14.4655,
        longitude: 121.1922,
        isMoving: true,
      ));

      await Future<void>.delayed(const Duration(milliseconds: 120));

      // 1. Only Scheduled JO/SO appear in active queues.
      expect(jobsSignals.filteredJobs.value.map((j) => j.id).toList(), [101]);
      expect(jobsSignals.scheduledCount.value, 1);
      expect(soSignals.filteredOrders.value.map((o) => o.id).toList(), [201]);
      expect(soSignals.scheduledCount.value, 1);

      // 2. Rescheduled SO (even with supportStatus='Resolved') does NOT leak into History.
      final reschedSo = (await appDb.serviceOrdersDao.getOrderById(202))!;
      expect(reschedSo.isOpen, isFalse);
      expect(reschedSo.isHistory, isFalse);
      expect(soSignals.historyOrders.value, isEmpty);
      expect(jobsSignals.historyJobs.value, isEmpty);

      // 3. Local PowerSync SQLite still retains Rescheduled rows (zero missing data),
      //    and ps_crud has zero GPS rows.
      expect(await appDb.jobOrdersDao.getJobById(102), isNotNull);
      expect(await appDb.serviceOrdersDao.getOrderById(202), isNotNull);

      final crudBefore = await psDb.getAll('SELECT * FROM ps_crud');
      expect(crudBefore, isEmpty);

      // 4. Marking JO-101 Rescheduled writes into ps_crud for PowerSync upload and hides it locally.
      await repo.changeStatus(
        101,
        status: JobStatus.rescheduled,
        statusRemarks: 'No Available Slot',
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(jobsSignals.filteredJobs.value, isEmpty);
      expect(jobsSignals.unsyncedCount.value, 1);
      final crudAfter = await psDb.getAll('SELECT * FROM ps_crud');
      expect(crudAfter, isNotEmpty);
    });
  });

  group('SettingsScreen Field GPS Tracking UI', () {
    testWidgets('renders Field GPS Tracking controls without overflow at 200%',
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

      final overflows = <String>[];
      final origOnError = FlutterError.onError;
      FlutterError.onError = (d) {
        final msg = d.exceptionAsString();
        if (msg.contains('overflowed')) {
          overflows.add(msg);
        } else {
          origOnError?.call(d);
        }
      };
      addTearDown(() => FlutterError.onError = origOnError);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: SettingsScreen(
            authSignals: AuthSignals.forTesting(),
            jobsSignals: jobs,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final gpsRow = find.byKey(const ValueKey('settings_gps_tracking_row'));
      await tester.scrollUntilVisible(gpsRow, 250,
          scrollable: find.byType(Scrollable).first);
      expect(gpsRow, findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings_gps_on_duty_switch')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_gps_queue_row')),
        findsOneWidget,
      );
      expect(overflows, isEmpty, reason: overflows.join('\n'));
    });
  });
}
