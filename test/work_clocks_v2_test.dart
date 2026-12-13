// Gene - Dec, 13, 2026: Comprehensive verification suite for Work Clocks v2 & PowerSync v15 (DAO, team concurrency, connector coalescing/conflicts/401, Gateway v2 REST contracts, WorkClockCard/StopSheet/History UI, 200% text scale, and >= 48dp tap targets).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:powersync/powersync.dart' hide Column;
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/diagnostics/screens/work_timing_history_screen.dart';
import 'package:swithfiber_tech_ps/features/work_clocks/repositories/work_clock_repository.dart';
import 'package:swithfiber_tech_ps/features/work_clocks/signals/work_clock_signals.dart';
import 'package:swithfiber_tech_ps/features/work_clocks/widgets/work_clock_card.dart';

class _CapturedClockRequest {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final Map<String, dynamic> queryParameters;
  final String rawBody;

  const _CapturedClockRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.queryParameters,
    required this.rawBody,
  });

  Map<String, dynamic> get jsonBody => rawBody.trim().isEmpty
      ? const <String, dynamic>{}
      : Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
}

class _MockClockGatewayAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedClockRequest req) handler;
  final List<_CapturedClockRequest> requests = [];

  _MockClockGatewayAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        chunks.addAll(chunk);
      }
    }
    final rawBody =
        chunks.isEmpty ? '' : utf8.decode(chunks, allowMalformed: true);
    final req = _CapturedClockRequest(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: Map<String, dynamic>.from(options.headers),
      queryParameters: Map<String, dynamic>.from(options.queryParameters),
      rawBody: rawBody,
    );
    requests.add(req);
    return handler(req);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _clockJsonResp(
  dynamic data, {
  int statusCode = 200,
}) =>
    ResponseBody.fromString(
      data == null ? '' : jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final uuidV4Pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  late Directory tempDir;
  var dbSeq = 0;

  setUp(() async {
    ApiClient.blockNetworkForTesting = false;
    tempDir = Directory.systemTemp.createTempSync('sf_work_clocks_v2_');
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() async {
    ApiClient.blockNetworkForTesting = true;
    AuthSignals.instance.currentUser.value = null;
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<PowerSyncDatabase> openReplicatedDb() async {
    final db = Zone.root.run(
      () => PowerSyncDatabase(
        schema: powerSyncReplicatedSchema,
        path: p.join(tempDir.path, 'wc_v15_${++dbSeq}.db'),
      ),
    );
    await db.initialize();
    return db;
  }

  group('1. Schema v15 & WorkClockSessionsDao', () {
    test(
        'startSession writes UUID v4 UTC row, prevents same-user double-start, allows teammate concurrency, accumulates multi-sessions, and voids via CANCELLED',
        () async {
      final db = AppDatabase.forTesting();
      addTearDown(db.close);

      await db.execute(
        'INSERT INTO users (id, first_name, last_name, full_name, username, email, access_level_id, active) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          '7',
          'Juan',
          'Dela Cruz',
          'Juan Dela Cruz',
          'juan',
          'juan@switchfiber.ph',
          2,
          1,
          '8',
          'Maria',
          'Reyes',
          'Maria Reyes',
          'maria',
          'maria@switchfiber.ph',
          2,
          1,
        ],
      );
      await db.execute(
        'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) '
        'VALUES (?, ?, ?, ?, ?)',
        ['501', 'JO-2026-0501', 'Santos Residence', '10 Fiber Rd', 'Scheduled'],
      );

      final t0 = DateTime.utc(2026, 12, 13, 8, 0, 0);
      final s1 = await db.workClockSessionsDao.startSession(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 501,
        userId: 7,
        startNotes: 'On site at pole',
        startedAtUtc: t0,
      );

      expect(uuidV4Pattern.hasMatch(s1.id), isTrue);
      expect(s1.status, WorkClockStatus.running);
      expect(s1.source, workClockSourceMobile);
      expect(s1.startedAtUtc.isUtc, isTrue);
      expect(s1.startedAtUtc.toIso8601String(), endsWith('Z'));
      expect(s1.userFullName, 'Juan Dela Cruz');
      expect(s1.userEmail, 'juan@switchfiber.ph');
      expect(s1.orderReference, 'JO-2026-0501');
      expect(s1.customerName, 'Santos Residence');

      // Double-start by the same user on the same JO fails locally cleanly.
      await expectLater(
        () => db.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.jobOrder,
          entityId: 501,
          userId: 7,
        ),
        throwsA(
          isA<WorkClockAlreadyRunningException>()
              .having((e) => e.existingSessionUid, 'existingSessionUid', s1.id),
        ),
      );

      // A teammate (userId 8) can clock in simultaneously on JO 501.
      final teammateSession = await db.workClockSessionsDao.startSession(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 501,
        userId: 8,
        startedAtUtc: t0.add(const Duration(seconds: 30)),
      );
      expect(teammateSession.userId, 8);
      expect(teammateSession.userFullName, 'Maria Reyes');

      // Stop session 1 cleanly with pauseReason + stopNotes.
      final stopped1 = await db.workClockSessionsDao.stopSession(
        sessionUid: s1.id,
        stoppedAtUtc: t0.add(const Duration(minutes: 10)),
        pauseReason: WorkClockPauseReasons.breakTime,
        stopNotes: 'Lunch pause',
      );
      expect(stopped1.status, WorkClockStatus.completed);
      expect(stopped1.durationSeconds, 600);
      expect(stopped1.pauseReason, WorkClockPauseReasons.breakTime);
      expect(stopped1.stopNotes, 'Lunch pause');

      // Start and stop a 2nd session on JO 501 without overwriting session 1.
      final s2 = await db.workClockSessionsDao.startSession(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 501,
        userId: 7,
        startedAtUtc: t0.add(const Duration(minutes: 40)),
      );
      await db.workClockSessionsDao.stopSession(
        sessionUid: s2.id,
        stoppedAtUtc: t0.add(const Duration(minutes: 45)),
        pauseReason: WorkClockPauseReasons.completed,
        stopNotes: 'Line activated',
      );

      // Start an accidental 3rd session and void it via cancelSession (never DELETE).
      final accidental = await db.workClockSessionsDao.startSession(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 501,
        userId: 7,
        startedAtUtc: t0.add(const Duration(minutes: 50)),
      );
      final cancelled = await db.workClockSessionsDao.cancelSession(
        sessionUid: accidental.id,
        pauseReason: 'Cancelled',
        stopNotes: 'Tapped by mistake',
      );
      expect(cancelled.status, WorkClockStatus.cancelled);
      expect(cancelled.durationSeconds, 0);

      // Stop teammate session so all sessions are deterministic.
      await db.workClockSessionsDao.stopSession(
        sessionUid: teammateSession.id,
        stoppedAtUtc: t0.add(const Duration(minutes: 5, seconds: 30)),
        pauseReason: WorkClockPauseReasons.completed,
      );

      final allRows = await db.workClockSessionsDao.getOrderSessions(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 501,
      );
      expect(allRows, hasLength(4));

      // Verify OrderClockSummary accumulates COMPLETED sessions and excludes CANCELLED.
      final summary = OrderClockSummary.fromSessions(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 501,
        sessions: allRows,
        currentUserId: 7,
      );
      expect(summary.myActiveSession, isNull);
      expect(summary.totalCompletedSeconds, 1200);
      expect(summary.sessionCount, 3);
      expect(summary.cancelledCount, 1);
    });
  });

  group('2. PowerSyncBackendConnector uploadData for work_clock_sessions', () {
    test(
        'Coalesces offline PUT + PATCH into 1 PUT with Idempotency-Key & clientRequestId, uploads standalone PATCH, and skips DELETE',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      final adapter = _MockClockGatewayAdapter(
        (req) async => _clockJsonResp({'ok': true}),
      );
      final gwClient = PowerSyncGatewayClient(
        baseUrl: 'https://gateway.example.com',
        dio: Dio()..httpClientAdapter = adapter,
      );
      final connector = SwitchFiberBackendConnector(
        storage: SecureStorageService.instance,
        endpoint: 'https://powersync.example.com',
        gatewayClient: gwClient,
      );

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v15-token',
        });

        final t0 = DateTime.utc(2026, 12, 13, 9, 0);
        final offlineSession = await appDb.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 801,
          userId: 7,
          startNotes: 'Offline start',
          startedAtUtc: t0,
        );
        await appDb.workClockSessionsDao.stopSession(
          sessionUid: offlineSession.id,
          stoppedAtUtc: t0.add(const Duration(minutes: 12)),
          pauseReason: WorkClockPauseReasons.waitingForParts,
          stopNotes: 'Need connector',
        );

        await connector.uploadData(db);

        expect(adapter.requests, hasLength(1));
        final firstReq = adapter.requests.single;
        expect(firstReq.method, 'POST');
        expect(firstReq.uri.path, '/api/powersync/upload');
        expect(firstReq.headers['Authorization'], 'Bearer gw-v15-token');
        expect(firstReq.headers['Idempotency-Key'], isNotEmpty);

        final ops = (firstReq.jsonBody['operations'] as List)
            .cast<Map<String, dynamic>>();
        expect(ops, hasLength(1));
        expect(ops.single['op'], 'PUT');
        expect(ops.single['table'], 'work_clock_sessions');
        expect(ops.single['id'], offlineSession.id);
        expect(ops.single['clientRequestId'], firstReq.headers['Idempotency-Key']);
        final data = ops.single['data'] as Map<String, dynamic>;
        expect(data['status'], WorkClockStatus.completed);
        expect(data['duration_seconds'], 720);
        expect(data['pause_reason'], WorkClockPauseReasons.waitingForParts);
        expect(data['stop_notes'], 'Need connector');
        expect(await db.getCrudBatch(limit: 10), isNull);

        // Standalone PATCH (notes / cancel edit) uploads as PATCH.
        adapter.requests.clear();
        await appDb.workClockSessionsDao.cancelSession(
          sessionUid: offlineSession.id,
          pauseReason: 'Cancelled',
          stopNotes: 'Voided offline',
        );
        await connector.uploadData(db);
        expect(adapter.requests, hasLength(1));
        final patchOps = (adapter.requests.single.jsonBody['operations'] as List)
            .cast<Map<String, dynamic>>();
        expect(patchOps.single['op'], 'PATCH');
        expect(patchOps.single['id'], offlineSession.id);
        expect(
          (patchOps.single['data'] as Map<String, dynamic>)['status'],
          WorkClockStatus.cancelled,
        );

        // Direct local DELETE must NEVER hit Gateway /api/powersync/upload.
        adapter.requests.clear();
        await appDb.workClockSessionsDao.deleteRejectedLocalSession(
          offlineSession.id,
        );
        await connector.uploadData(db);
        expect(adapter.requests, isEmpty);
        expect(await db.getCrudBatch(limit: 10), isNull);
      } finally {
        await appDb.close();
      }
    });

    test(
        'Logs 409 ALREADY_RUNNING / SESSION_CANCELLED and 403 NOT_ASSIGNED / USER_MISMATCH to sync_conflicts, removes rejected local PUT, and never stalls ps_crud',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      var statusCodeToReturn = 409;
      var codeToReturn = 'ALREADY_RUNNING';

      final adapter = _MockClockGatewayAdapter((req) async {
        return _clockJsonResp(
          {
            'code': codeToReturn,
            'message': 'Conflict ($codeToReturn)',
            if (codeToReturn == 'ALREADY_RUNNING')
              'activeSession': {
                'id': 91,
                'sessionUid': 'server-active-uid',
                'entityType': 'JOB_ORDER',
                'entityId': 601,
                'userId': 7,
                'status': 'RUNNING',
                'startedAtUtc': '2026-12-13T08:00:00.000Z',
              },
          },
          statusCode: statusCodeToReturn,
        );
      });

      final gwClient = PowerSyncGatewayClient(
        baseUrl: 'https://gateway.example.com',
        dio: Dio()..httpClientAdapter = adapter,
      );
      final connector = SwitchFiberBackendConnector(
        storage: SecureStorageService.instance,
        endpoint: 'https://powersync.example.com',
        gatewayClient: gwClient,
        syncConflicts: appDb.syncConflictsDao,
        errorLog: appDb.syncErrorLogsDao,
      );

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v15-token',
        });

        for (final scenario in const [
          (409, 'ALREADY_RUNNING', 601),
          (409, 'SESSION_CANCELLED', 602),
          (403, 'NOT_ASSIGNED', 603),
          (403, 'USER_MISMATCH', 604),
        ]) {
          statusCodeToReturn = scenario.$1;
          codeToReturn = scenario.$2;

          final rejected = await appDb.workClockSessionsDao.startSession(
            entityType: WorkClockEntityType.jobOrder,
            entityId: scenario.$3,
            userId: 7,
          );

          await connector.uploadData(db);

          // Rejected local PUT row is deleted cleanly; cleanup DELETE drains without Gateway call.
          expect(
            await appDb.workClockSessionsDao.getSessionByUid(rejected.id),
            isNull,
          );
          adapter.requests.clear();
          await connector.uploadData(db);
          expect(adapter.requests, isEmpty);
          expect(await db.getCrudBatch(limit: 10), isNull);
        }

        final conflicts = await appDb.syncConflictsDao.getUnresolved();
        expect(conflicts, hasLength(4));
        expect(
          conflicts.map((c) => c.reason).toSet(),
          containsAll([
            'ALREADY_RUNNING',
            'SESSION_CANCELLED',
            'NOT_ASSIGNED',
            'USER_MISMATCH',
          ]),
        );
      } finally {
        await appDb.close();
      }
    });

    test('401 on work_clock_sessions upload refreshes session token once and retries',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      var uploadAttempts = 0;

      final adapter = _MockClockGatewayAdapter((req) async {
        if (req.uri.path == '/api/Auth/refresh') {
          return _clockJsonResp({
            'token': 'fresh-gw-token',
            'powersync': {
              'token': 'fresh-ps-token',
              'endpoint': 'https://powersync.example.com',
              'userId': 'tech@switchfiber.ph',
              'numericUserId': 7,
            },
          });
        }
        uploadAttempts++;
        if (uploadAttempts == 1) {
          return _clockJsonResp(
            {'code': 'UNAUTHORIZED', 'message': 'Expired session token'},
            statusCode: 401,
          );
        }
        expect(req.headers['Authorization'], 'Bearer fresh-gw-token');
        return _clockJsonResp({'ok': true});
      });

      final gwClient = PowerSyncGatewayClient(
        baseUrl: 'https://gateway.example.com',
        dio: Dio()..httpClientAdapter = adapter,
      );
      final connector = SwitchFiberBackendConnector(
        storage: SecureStorageService.instance,
        endpoint: 'https://powersync.example.com',
        gatewayClient: gwClient,
      );

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'stale-gw-token',
        });

        await appDb.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.jobOrder,
          entityId: 711,
          userId: 7,
        );

        await connector.uploadData(db);

        expect(uploadAttempts, 2);
        expect(
          adapter.requests.map((r) => r.uri.path).toList(),
          [
            '/api/powersync/upload',
            '/api/Auth/refresh',
            '/api/powersync/upload',
          ],
        );
        expect(await db.getCrudBatch(limit: 10), isNull);
      } finally {
        await appDb.close();
      }
    });
  });

  group('3. Gateway v2 REST Client Wire Contracts', () {
    test(
        'Calls all Work Clocks v2 routes with Bearer + Idempotency-Key and parses session, history, and order summaries',
        () async {
      final t0 = DateTime.utc(2026, 12, 13, 10, 0);
      final t1 = t0.add(const Duration(minutes: 15));

      final adapter = _MockClockGatewayAdapter((req) async {
        final path = req.uri.path;
        if (path == '/api/v2/WorkClocks/active') {
          return _clockJsonResp({
            'activeCount': 1,
            'items': [
              {
                'id': 11,
                'sessionUid': 'uid-active-1',
                'entityType': 'JOB_ORDER',
                'entityId': 101,
                'userId': 7,
                'status': 'RUNNING',
                'startedAtUtc': t0.toIso8601String(),
              },
            ],
          });
        }
        if (path == '/api/v2/WorkClocks/history') {
          return _clockJsonResp({
            'items': [
              {
                'id': 12,
                'sessionUid': 'uid-hist-1',
                'entityType': 'SERVICE_ORDER',
                'entityId': 202,
                'userId': 7,
                'status': 'COMPLETED',
                'startedAtUtc': t0.toIso8601String(),
                'stoppedAtUtc': t1.toIso8601String(),
                'durationSeconds': 900,
              },
            ],
            'totalCount': 1,
            'pageNumber': 2,
            'pageSize': 25,
            'totalPages': 3,
            'totalDurationSeconds': 900,
          });
        }
        if (path == '/api/v2/JobOrders/101/clocks' ||
            path == '/api/v2/ServiceOrders/202/clocks') {
          final isSo = path.contains('ServiceOrders');
          return _clockJsonResp({
            'hasActiveClock': !isSo,
            'totalCompletedSeconds': 900,
            'totalElapsedSeconds': 900,
            'sessionCount': 1,
            'sessions': [
              {
                'id': isSo ? 22 : 21,
                'sessionUid': isSo ? 'so-uid' : 'jo-uid',
                'entityType': isSo ? 'SERVICE_ORDER' : 'JOB_ORDER',
                'entityId': isSo ? 202 : 101,
                'userId': 7,
                'status': isSo ? 'COMPLETED' : 'RUNNING',
                'startedAtUtc': t0.toIso8601String(),
                if (isSo) 'stoppedAtUtc': t1.toIso8601String(),
                if (isSo) 'durationSeconds': 900,
              },
            ],
          });
        }
        return _clockJsonResp({
          'session': {
            'id': 99,
            'sessionUid': 'uid-99',
            'entityType': 'JOB_ORDER',
            'entityId': 101,
            'userId': 7,
            'status': path.endsWith('/cancel')
                ? 'CANCELLED'
                : (path.endsWith('/stop') ? 'COMPLETED' : 'RUNNING'),
            'startedAtUtc': t0.toIso8601String(),
            if (path.endsWith('/stop') || path.endsWith('/cancel'))
              'stoppedAtUtc': t1.toIso8601String(),
            if (path.endsWith('/stop')) 'durationSeconds': 900,
            if (path.endsWith('/cancel')) 'durationSeconds': 0,
          },
        });
      });

      final client = PowerSyncGatewayClient(
        baseUrl: 'https://gateway.example.com',
        dio: Dio()..httpClientAdapter = adapter,
      );

      final started = await client.startWorkClock(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 101,
        sessionUid: 'uid-start',
        startedAtUtc: t0,
        startNotes: 'Begin install',
        bearerToken: 'token-v2',
        idempotencyKey: 'idem-start',
      );
      expect(started?.serverId, 99);
      expect(adapter.requests.last.uri.path, '/api/v2/WorkClocks/start');
      expect(adapter.requests.last.headers['Idempotency-Key'], 'idem-start');

      await client.stopWorkClock(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 101,
        stoppedAtUtc: t1,
        pauseReason: 'Completed',
        stopNotes: 'Done',
        bearerToken: 'token-v2',
        idempotencyKey: 'idem-stop',
      );
      expect(adapter.requests.last.uri.path, '/api/v2/WorkClocks/stop');

      await client.stopWorkClockById(
        serverId: 99,
        stoppedAtUtc: t1,
        bearerToken: 'token-v2',
        idempotencyKey: 'idem-stop-id',
      );
      expect(adapter.requests.last.uri.path, '/api/v2/WorkClocks/99/stop');

      await client.stopWorkClockByUid(
        sessionUid: 'uid-start',
        stoppedAtUtc: t1,
        pauseReason: 'Break',
        bearerToken: 'token-v2',
        idempotencyKey: 'idem-stop-uid',
      );
      expect(
        adapter.requests.last.uri.path,
        '/api/v2/WorkClocks/by-uid/uid-start/stop',
      );

      await client.syncWorkClock(
        session: WorkClockSession(
          id: 'uid-sync',
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 202,
          userId: 7,
          status: WorkClockStatus.completed,
          startedAtUtc: t0,
          stoppedAtUtc: t1,
          durationSeconds: 900,
          source: workClockSourceMobile,
          createdAtUtc: t0,
          modifiedAtUtc: t1,
        ),
        bearerToken: 'token-v2',
        idempotencyKey: 'idem-sync',
      );
      expect(adapter.requests.last.uri.path, '/api/v2/WorkClocks/sync');

      final cancelled = await client.cancelWorkClockByUid(
        sessionUid: 'uid-cancel',
        stopNotes: 'Void',
        pauseReason: 'Cancelled',
        bearerToken: 'token-v2',
        idempotencyKey: 'idem-cancel',
      );
      expect(cancelled?.status, WorkClockStatus.cancelled);
      expect(
        adapter.requests.last.uri.path,
        '/api/v2/WorkClocks/by-uid/uid-cancel/cancel',
      );

      await client.patchWorkClock(
        serverId: 99,
        stopNotes: 'Updated note',
        bearerToken: 'token-v2',
        idempotencyKey: 'idem-patch',
      );
      expect(adapter.requests.last.method, 'PATCH');
      expect(adapter.requests.last.uri.path, '/api/v2/WorkClocks/99');

      final active = await client.fetchActiveWorkClocks(bearerToken: 'token-v2');
      expect(active, hasLength(1));
      expect(active.single.id, 'uid-active-1');
      expect(adapter.requests.last.uri.path, '/api/v2/WorkClocks/active');

      final history = await client.fetchWorkClockHistory(
        bearerToken: 'token-v2',
        entityType: WorkClockEntityType.serviceOrder,
        entityId: 202,
        status: WorkClockStatus.completed,
        fromUtc: t0,
        toUtc: t1,
        search: '202',
        pageNumber: 2,
        pageSize: 25,
      );
      expect(history.items, hasLength(1));
      expect(history.totalPages, 3);
      expect(history.totalDurationSeconds, 900);
      expect(adapter.requests.last.queryParameters['pageNumber'], 2);

      final joSummary = await client.fetchOrderWorkClocks(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 101,
        currentUserId: 7,
        bearerToken: 'token-v2',
      );
      expect(joSummary.myActiveSession?.id, 'jo-uid');
      expect(adapter.requests.last.uri.path, '/api/v2/JobOrders/101/clocks');

      final soSummary = await client.fetchOrderWorkClocks(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: 202,
        currentUserId: 7,
        bearerToken: 'token-v2',
      );
      expect(soSummary.totalCompletedSeconds, 900);
      expect(
        adapter.requests.last.uri.path,
        '/api/v2/ServiceOrders/202/clocks',
      );
    });
  });

  group('4. WorkClockCard, StopSheet, HistoryScreen & Accessibility', () {
    testWidgets(
        'WorkClockCard starts with note, ticks live timer, stops with pauseReason + stopNotes, cancels with CANCELLED chip, and renders teammate chips cleanly',
        (tester) async {
      final db = AppDatabase.forTesting();
      final repo = WorkClockRepository(
        db.workClockSessionsDao,
        isReplicatedMode: () => false,
      );
      final signals = WorkClockSignals(repo);
      AuthSignals.instance.currentUser.value = UserModel(
        id: 7,
        username: 'tech7',
        fname: 'Juan',
        lname: 'Tech',
        email: 'juan@switchfiber.ph',
      );
      addTearDown(() async {
        signals.dispose();
        await db.close();
      });

      // Seed a teammate actively running on the same JO to verify concurrency UI.
      final nowUtc = DateTime.now().toUtc();
      await tester.runAsync(() async {
        await db.execute(
          'INSERT INTO users (id, first_name, last_name, full_name, username, email, access_level_id, active) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          ['8', 'Maria', 'Reyes', 'Maria Reyes', 'maria', 'm@switchfiber.ph', 2, 1],
        );
        await db.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.jobOrder,
          entityId: 901,
          userId: 8,
          startedAtUtc: nowUtc.subtract(const Duration(seconds: 15)),
        );
        await signals.reloadFromLocal();
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(402, 900);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: WorkClockCard(
                entityType: WorkClockEntityType.jobOrder,
                entityId: 901,
                orderLabel: 'JO-901 · Subscriber A',
                workClockSignals: signals,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Teammate chip shows while current user's Start Clock remains enabled.
      expect(find.textContaining('Maria Reyes · Running'), findsOneWidget);
      final startBtnFinder =
          find.byKey(const ValueKey('work_clock_start_JOB_ORDER_901'));
      expect(startBtnFinder, findsOneWidget);
      final startSize = tester.getSize(startBtnFinder);
      expect(startSize.height, greaterThanOrEqualTo(AppTheme.minTarget));

      // Toggle start note & start clock.
      await tester.tap(find.text('Add start note'));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('work_clock_start_notes_JOB_ORDER_901')),
        'Checking splice tray',
      );
      await tester.tap(startBtnFinder);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump();

      final stopBtnFinder =
          find.byKey(const ValueKey('work_clock_stop_JOB_ORDER_901'));
      final cancelBtnFinder =
          find.byKey(const ValueKey('work_clock_cancel_JOB_ORDER_901'));
      expect(stopBtnFinder, findsOneWidget);
      expect(cancelBtnFinder, findsOneWidget);
      expect(
        tester.getSize(stopBtnFinder).height,
        greaterThanOrEqualTo(AppTheme.minTarget),
      );
      expect(
        tester.getSize(cancelBtnFinder).height,
        greaterThanOrEqualTo(AppTheme.minTarget),
      );

      // Verify live counter updates after > 1 second.
      final liveFinder = find.descendant(
        of: find.byKey(const ValueKey('work_clock_live_JOB_ORDER_901')),
        matching: find.byType(Text),
      );
      final tBefore = tester.widget<Text>(liveFinder).data!;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1200)),
      );
      await tester.pump(const Duration(seconds: 1));
      final tAfter = tester.widget<Text>(liveFinder).data!;
      expect(tAfter, isNot(equals(tBefore)));

      // Tap Finish / Stop Clock -> select pauseReason chip & stopNotes -> confirm.
      await tester.tap(stopBtnFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(
        find.byKey(const ValueKey('work_clock_reason_chip_Waiting for Parts')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('work_clock_stop_notes_field')),
        'Need 10m SC/APC drop',
      );
      final confirmStopBtn =
          find.byKey(const ValueKey('work_clock_confirm_stop_button'));
      await tester.ensureVisible(confirmStopBtn);
      await tester.tap(confirmStopBtn);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pump(const Duration(milliseconds: 350));

      await tester.scrollUntilVisible(
        find.text('COMPLETED'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('COMPLETED'), findsOneWidget);
      expect(find.text('Waiting for Parts'), findsOneWidget);
      expect(find.text('Start: Checking splice tray'), findsOneWidget);
      expect(find.text('Stop: Need 10m SC/APC drop'), findsOneWidget);

      // Start 2nd session & void via Cancel Clock dialog -> excluded by default, shown on toggle.
      await tester.tap(startBtnFinder);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump();
      await tester.tap(cancelBtnFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.enterText(
        find.byKey(const ValueKey('work_clock_cancel_notes_field')),
        'Accidental tap',
      );
      final confirmCancelBtn =
          find.byKey(const ValueKey('work_clock_confirm_cancel_button'));
      await tester.ensureVisible(confirmCancelBtn);
      await tester.tap(confirmCancelBtn);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pump(const Duration(milliseconds: 350));

      final showCancelledChip = find.byKey(
        const ValueKey('work_clock_show_cancelled_JOB_ORDER_901'),
      );
      expect(showCancelledChip, findsOneWidget);
      expect(find.text('CANCELLED'), findsNothing);
      await tester.ensureVisible(showCancelledChip);
      await tester.tap(showCancelledChip);
      await tester.pump();
      expect(find.text('CANCELLED'), findsOneWidget);

      // Tear down running peer timer cleanly.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets(
        'WorkClockCard & WorkTimingHistoryScreen pass 200% text scale on 360x740 and exclude CANCELLED from history total',
        (tester) async {
      final db = AppDatabase.forTesting();
      final repo = WorkClockRepository(
        db.workClockSessionsDao,
        isReplicatedMode: () => false,
      );
      final signals = WorkClockSignals(repo);
      AuthSignals.instance.currentUser.value = UserModel(
        id: 7,
        username: 'tech7',
        fname: 'Juan',
        lname: 'Tech',
        email: 'juan@switchfiber.ph',
      );
      addTearDown(() async {
        signals.dispose();
        await db.close();
      });

      final nowUtc = DateTime.now().toUtc();
      await tester.runAsync(() async {
        await db.workClockSessionsDao.upsertLocalSession(
          WorkClockSession(
            id: 'h-jo-1',
            entityType: WorkClockEntityType.jobOrder,
            entityId: 301,
            userId: 7,
            status: WorkClockStatus.completed,
            startedAtUtc: nowUtc.subtract(const Duration(minutes: 10)),
            stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 5)),
            durationSeconds: 300,
            pauseReason: WorkClockPauseReasons.completed,
            source: workClockSourceMobile,
            createdAtUtc: nowUtc.subtract(const Duration(minutes: 10)),
            modifiedAtUtc: nowUtc.subtract(const Duration(minutes: 5)),
            orderReference: 'JO-301',
            customerName: 'Customer Three',
          ),
        );
        await db.workClockSessionsDao.upsertLocalSession(
          WorkClockSession(
            id: 'h-so-2',
            entityType: WorkClockEntityType.serviceOrder,
            entityId: 402,
            userId: 7,
            status: WorkClockStatus.cancelled,
            startedAtUtc: nowUtc.subtract(const Duration(minutes: 2)),
            stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 1)),
            durationSeconds: 0,
            pauseReason: 'Cancelled',
            source: workClockSourceMobile,
            createdAtUtc: nowUtc.subtract(const Duration(minutes: 2)),
            modifiedAtUtc: nowUtc.subtract(const Duration(minutes: 1)),
            orderReference: 'SO-0402',
            customerName: 'Customer Four',
          ),
        );
        await signals.reloadFromLocal();
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.reset);

      // 200% text scale check on WorkClockCard at narrow 360dp width.
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: WorkClockCard(
                  entityType: WorkClockEntityType.jobOrder,
                  entityId: 301,
                  orderLabel: 'JO-301 · Customer Three',
                  workClockSignals: signals,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 200% text scale check & totals on WorkTimingHistoryScreen (My Clock History).
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: WorkTimingHistoryScreen(
              dao: db.workTimingHistoryDao,
              workClockSignals: signals,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 1 counted session (CANCELLED row excluded from session count & Total 00:05:00).
      final summaryFinder =
          find.textContaining('1 session · Total 00:05:00');
      await tester.scrollUntilVisible(
        summaryFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(summaryFinder, findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('JO-301'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('JO-301'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('SO-0402'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('SO-0402'), findsOneWidget);

      final cancelledChip =
          find.byKey(const ValueKey('clock_history_status_CANCELLED'));
      await tester.scrollUntilVisible(
        cancelledChip,
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(cancelledChip);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('SO-0402'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('SO-0402'), findsOneWidget);
      expect(find.text('JO-301'), findsNothing);
      await tester.scrollUntilVisible(
        find.textContaining('0 sessions · Total 00:00:00'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('0 sessions · Total 00:00:00'), findsOneWidget);
    });
  });
}
