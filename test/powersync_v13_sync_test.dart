// Gene - Nov, 28, 2026: Comprehensive verification suite for PowerSync v13 & hardened gateway (coalesced batches, 409 serverRecord + cleanup + non-blocking loop, ETag lookups + Manila timestamps, 403 NOT_ASSIGNED, 429 RATE_LIMITED cooldown, offline UUID -> local_id_map, 401 preservation, and paginated history).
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
// Gene - Dec, 13, 2026: import WorkClocks v2 models, repository, and signals for Test 7
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
import 'package:swithfiber_tech_ps/core/database/sql_values.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
// Gene - Dec, 14, 2026: isolate draft storage in tempDir during widget tests
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/lookups_sync_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/app_environment.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/screens/login_screen.dart';
import 'package:swithfiber_tech_ps/features/auth/services/auth_service.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/job_history_view.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/repositories/lcp_nap_repository.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_history_view.dart';
import 'package:swithfiber_tech_ps/features/work_clocks/repositories/work_clock_repository.dart';
import 'package:swithfiber_tech_ps/features/work_clocks/signals/work_clock_signals.dart';

// Gene - Dec, 13, 2026: bypass flutter_test mock HttpOverrides for real loopback gzip HTTP server testing
class _DirectHttpOverrides extends HttpOverrides {}

class _CapturedRequest {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String rawText;

  const _CapturedRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.rawText,
  });
}

class _MockV13Adapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedRequest req) handler;
  final List<_CapturedRequest> requests = [];

  _MockV13Adapter(this.handler);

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
    final rawText =
        chunks.isEmpty ? '' : utf8.decode(chunks, allowMalformed: true);
    final req = _CapturedRequest(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: options.headers,
      rawText: rawText,
    );
    requests.add(req);
    return handler(req);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResp(
  dynamic data, {
  int statusCode = 200,
  Map<String, List<String>> headers = const {},
}) {
  return ResponseBody.fromString(
    data == null ? '' : jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
      ...headers,
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  var dbSeq = 0;

  setUp(() async {
    ApiClient.blockNetworkForTesting = true;
    tempDir = Directory.systemTemp.createTempSync('sf_v13_sync_test_');
    FlutterSecureStorage.setMockInitialValues({});
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
    // Gene - Dec, 14, 2026: keep draft files inside tempDir so tests stay isolated
    DraftStorageService.instance.resetForTesting(baseDir: tempDir);
  });

  tearDown(() async {
    ApiClient.blockNetworkForTesting = false;
    PhotoStorageService.instance.setDirectoryForTesting(null);
    DraftStorageService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    AuthSignals.instance.clearReauthPrompt();
    AuthSignals.instance.rateLimitUntil.value = null;
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<PowerSyncDatabase> openReplicatedDb() async {
    final db = Zone.root.run(
      () => PowerSyncDatabase(
        schema: powerSyncReplicatedSchema,
        path: p.join(tempDir.path, 'v13_replicated_${++dbSeq}.db'),
      ),
    );
    await db.initialize();
    return db;
  }

  // Gene - Dec, 14, 2026: poll real isolate work until a widget condition holds instead of fixed sleeps
  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 5),
    Duration pollInterval = const Duration(milliseconds: 25),
    Duration pumpStep = Duration.zero,
  }) async {
    final deadline = DateTime.now().add(timeout);
    await tester.pump();
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await tester.runAsync(() => Future<void>.delayed(pollInterval));
      await tester.pump(pumpStep);
    }
  }

  group('PowerSync v13 & Hardened Gateway Verification', () {
    test(
        '1. Coalesces multiple ps_crud writes + pending_attachments into 1 multipart PATCH and enforces v13 TEXT/INTEGER column types',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      final adapter = _MockV13Adapter((req) async => _jsonResp({'ok': true}));

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v13-rs256',
        });

        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, plan_id, lcp_id, nap_id, vlan_id, status) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            '401',
            'JO-401',
            'Elena Cruz',
            'Main Ave',
            '3',
            '1',
            '2',
            '100',
            'Scheduled'
          ],
        );

        final repo = JobRepository(
          appDb.jobOrdersDao,
          pendingAttachments: appDb.pendingAttachmentsDao,
          runInTransaction: appDb.writeTransaction,
          isReplicatedMode: () => true,
        );

        final photo1 =
            base64Encode(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1]));
        final photo2 =
            base64Encode(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 2]));

        /*
        await repo.saveCompletionReport(
          id: 401,
          onsiteStatus: 'Done',
          onsiteRemarks: 'First edit',
          modemRouterSN: 'SN-FIRST',
          routerModel: 'HG8145V5',
          lcp: 'LCP-01',
          port: 'P03',
          vlan: '120',
          vlanId: 120,
          planId: 7,
          speedtestImage: 'https://speed.example.com/401',
          setupImage: 'data:image/jpeg;base64,$photo1',
        );

        await repo.saveCompletionReport(
          id: 401,
          onsiteStatus: 'Done',
          onsiteRemarks: 'Final coalesced edit',
          modemRouterSN: 'SN-FINAL',
          routerModel: 'HG8145V5',
          lcp: 'LCP-02',
          port: 'P08',
          vlan: '1000',
          vlanId: 1000,
          planId: 9,
          speedtestImage: 'https://speed.example.com/401-v2',
          setupImage: 'data:image/jpeg;base64,$photo2',
          materialsUsed: {'Drop Cable (m)': 85},
        );
        */
        // Gene - Dec, 15, 2026: send captured speedtestImage as multipart attachment on JO completion
        await repo.saveCompletionReport(
          id: 401,
          onsiteStatus: 'Done',
          onsiteRemarks: 'First edit',
          modemRouterSN: 'SN-FIRST',
          routerModel: 'HG8145V5',
          lcp: 'LCP-01',
          port: 'P03',
          vlan: '120',
          vlanId: 120,
          planId: 7,
          speedtestImage: 'data:image/jpeg;base64,$photo1',
          setupImage: 'data:image/jpeg;base64,$photo1',
        );

        await repo.saveCompletionReport(
          id: 401,
          onsiteStatus: 'Done',
          onsiteRemarks: 'Final coalesced edit',
          modemRouterSN: 'SN-FINAL',
          routerModel: 'HG8145V5',
          lcp: 'LCP-02',
          port: 'P08',
          vlan: '1000',
          vlanId: 1000,
          planId: 9,
          speedtestImage: 'data:image/jpeg;base64,$photo2',
          setupImage: 'data:image/jpeg;base64,$photo2',
          materialsUsed: {'Drop Cable (m)': 85},
        );

        // Verify service_orders v13 integer quantities round-trip cleanly.
        await appDb.serviceOrdersDao.insertOrUpdateOrder(
          ServiceOrderDto(
            id: 701,
            accountNumber: 'ACC-701',
            fullName: 'Mario Luna',
            contactNumber: '09170001122',
            emailAddress: 'mario@example.com',
            address: 'Oak St',
            materialsUsed: const {'Patch Cord': 3},
            serviceCharge: 250.5,
          ),
          synced: false,
        );
        final soRawRow = await appDb
            .getOptional('SELECT * FROM service_orders WHERE id = ?', ['701']);
        expect(soRawRow?['item_quantity_1'], 3);
        expect(soRawRow?['service_charge'], 250.5);

        final connector = SwitchFiberBackendConnector(
          endpoint: 'https://powersync.example.com',
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
          pendingAttachments: appDb.pendingAttachmentsDao,
          syncConflicts: appDb.syncConflictsDao,
          localIdMap: appDb.localIdMapDao,
        );

        await connector.uploadData(db);

        final joReqs = adapter.requests
            .where((r) => r.uri.path == '/api/JobOrders/401')
            .toList();
        expect(joReqs.length, 1);
        expect(joReqs.single.method, 'PATCH');
        expect(joReqs.single.headers['Authorization'], 'Bearer gw-v13-rs256');
        expect(joReqs.single.headers['Idempotency-Key'], isNotEmpty);
        expect(joReqs.single.rawText, contains('Final coalesced edit'));
        expect(joReqs.single.rawText, contains('LCP-02'));
        expect(joReqs.single.rawText, contains('P08'));
        expect(joReqs.single.rawText, contains('1000'));
        expect(joReqs.single.rawText, contains('name="speedtest_image"'));
        expect(joReqs.single.rawText, contains('name="setup_image"'));
        expect(await appDb.pendingAttachmentsDao.countPending(), 0);
        expect(await db.getNextCrudTransaction(), isNull);
      } finally {
        await appDb.close();
      }
    });

    test(
        '2. Batch [Order A (409 REASSIGNED), Order B (200)] logs Order A serverRecord, cleans up attachments, still uploads Order B, and completes batch once at end',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      final adapter = _MockV13Adapter((req) async {
        if (req.uri.path == '/api/JobOrders/101') {
          return _jsonResp({
            'error': 'Job order reassigned to another technician.',
            'code': 'REASSIGNED',
            'assignedEmail': 'other.tech@switchfiber.ph',
            'serverRecord': {
              'id': 101,
              'assigned_email': 'other.tech@switchfiber.ph',
              'status': 'Scheduled',
            },
          }, statusCode: 409);
        }
        return _jsonResp({'ok': true});
      });

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v13-rs256',
        });

        final blockedPhoto =
            await PhotoStorageService.instance.savePendingMediaBytes(
          Uint8List.fromList([9, 8, 7, 6]),
          extension: 'jpg',
        );

        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) '
          'VALUES (?, ?, ?, ?, ?)',
          ['101', 'JO-101', 'Order A', 'Addr A', 'In Progress'],
        );
        await appDb.pendingAttachmentsDao.upsert(
          entityType: 'job_orders',
          entityId: '101',
          slotName: 'setup_image',
          filePath: blockedPhoto,
        );
        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) '
          'VALUES (?, ?, ?, ?, ?)',
          ['102', 'JO-102', 'Order B', 'Addr B', 'In Progress'],
        );

        final connector = SwitchFiberBackendConnector(
          endpoint: 'https://powersync.example.com',
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
          pendingAttachments: appDb.pendingAttachmentsDao,
          syncConflicts: appDb.syncConflictsDao,
          errorLog: appDb.syncErrorLogsDao,
        );

        await expectLater(connector.uploadData(db), completes);

        expect(
          adapter.requests.map((r) => r.uri.path).toList(),
          ['/api/JobOrders/101', '/api/JobOrders/102'],
        );
        expect(await db.getNextCrudTransaction(), isNull);
        expect(await appDb.pendingAttachmentsDao.countPending(), 0);
        expect(
          await appDb.pendingAttachmentsDao
              .getAllForEntity('job_orders', '101'),
          isEmpty,
        );
        expect(File(blockedPhoto).existsSync(), isFalse);

        final conflicts = await appDb.syncConflictsDao.getUnresolved();
        expect(conflicts.length, 1);
        expect(conflicts.single.entityId, '101');
        expect(conflicts.single.reason, 'REASSIGNED');
        expect(
          conflicts.single.decodedServerSnapshot['assigned_email'],
          'other.tech@switchfiber.ph',
        );
      } finally {
        await appDb.close();
      }
    });

    test(
        '3. GET /api/sync/lookups parses tables[name] on 200, respects 304 Not Modified, and preserves Manila timestamps without +8h shift',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      var callCount = 0;

      final adapter = _MockV13Adapter((req) async {
        expect(req.uri.path, '/api/sync/lookups');
        callCount++;
        if (callCount == 1) {
          return _jsonResp({
            'etag': '"lookups-v13-etag"',
            'fetchedAt': '2026-11-28T14:30:00.000',
            'tableEtags': {'ports': 'p1'},
            'tables': {
              'inventory_items': [],
              'inventory_categories': [],
              'inventory_logs': [],
              'plans': [
                {
                  'id': 10,
                  'name': 'Fiber 150',
                  'description': '150 Mbps',
                  'amount': 1499.0,
                }
              ],
              'lcp': [
                {'id': 1, 'name': 'LCP-North', 'description': 'North'}
              ],
              'nap': [
                {
                  'id': 2,
                  'name': 'NAP-09',
                  'description': 'Pole 9',
                  'created_date': '2026-11-28T14:30:00.000',
                }
              ],
              'vlans': [],
              'lcpnap': [],
              'ports': [
                {
                  'id': 5,
                  'name': 'PORT 05',
                  'description': 'Splitter',
                  'created_by_user_id': 'admin@switchfiber.ph',
                  'created_date': '2026-11-28T09:15:22.500',
                }
              ],
              'lcpnap_ports': [],
              'routers': [],
            },
          });
        }
        expect(req.headers['If-None-Match'], '"lookups-v13-etag"');
        return _jsonResp(null, statusCode: 304);
      });

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v13-rs256',
        });

        final gw = PowerSyncGatewayClient(
          baseUrl: 'https://gateway.example.com',
          dio: Dio()..httpClientAdapter = adapter,
        );

        final parsedManila = parseManilaLocalDate('2026-11-28T14:30:00.000');
        expect(parsedManila, isNotNull);
        expect(parsedManila!.isUtc, isFalse);
        expect(parsedManila.hour, 14);
        expect(parsedManila.minute, 30);

        final lookups = LookupsSyncService(
          gatewayClient: gw,
          lookupsDao: appDb.lookupsDao,
        );

        expect(await lookups.sync(), isTrue);
        expect(lookups.lastSyncedAt?.hour, 14);
        expect(lookups.lastSyncedAt?.minute, 30);
        expect(lookups.lastSyncedAt?.isUtc, isFalse);

        final naps = await appDb.lookupsDao.getNaps();
        expect(naps.single.name, 'NAP-09');
        expect(naps.single.createdDate?.hour, 14);
        expect(naps.single.createdDate?.minute, 30);
        expect(naps.single.createdDate?.isUtc, isFalse);

        final rawPorts = await appDb.getAll('SELECT * FROM ports');
        expect(rawPorts.single['created_by_user_id'], 'admin@switchfiber.ph');

        expect(await lookups.sync(), isFalse);
        expect(callCount, 2);
      } finally {
        await appDb.close();
      }
    });

    testWidgets(
        '4. 403 NOT_ASSIGNED halts GET retries cleanly and 429 RATE_LIMITED activates login cooldown without /Users/login fallback',
        (tester) async {
      final db = await tester.runAsync(() async => openReplicatedDb());
      final appDb = AppDatabase(db!);

      final prevAdapter = ApiClient.instance.dio.httpClientAdapter;
      final prevBaseUrl = ApiClient.instance.dio.options.baseUrl;
      var jobGetCalls = 0;
      var soGetCalls = 0;

      final apiMockAdapter = _MockV13Adapter((req) async {
        if (req.uri.path.contains('/JobOrders/')) {
          jobGetCalls++;
        } else if (req.uri.path.contains('/ServiceOrders/')) {
          soGetCalls++;
        }
        return _jsonResp({
          'error': 'Order is not assigned to your account.',
          'code': 'NOT_ASSIGNED',
        }, statusCode: 403);
      });

      final loginMockAdapter = _MockV13Adapter((req) async {
        expect(req.uri.path, '/api/Auth/login');
        return _jsonResp(
          {
            'error': 'Too many login attempts.',
            'code': 'RATE_LIMITED',
            'retryAfterSeconds': 45,
          },
          statusCode: 429,
          headers: {
            'Retry-After': ['45']
          },
        );
      });

      try {
        ApiClient.blockNetworkForTesting = false;
        ApiClient.instance.dio.httpClientAdapter = apiMockAdapter;
        ApiClient.instance.dio.options.baseUrl =
            'https://gateway.example.com/api';

        final repo = JobRepository(
          appDb.jobOrdersDao,
          api: DioJobOrdersApi(ApiClient.instance),
          isReplicatedMode: () => false,
        );
        final jobsSignals = JobsSignals(repo);
        final soSignals = ServiceOrdersSignals(
          api: ServiceOrdersApi(ApiClient.instance),
          dao: appDb.serviceOrdersDao,
          isReplicatedMode: () => false,
        );

        await tester.runAsync(() async {
          expect(await repo.fetchRemoteJobById(888), isNull);
          expect(await repo.fetchRemoteJobById(888), isNull);
          expect(await repo.getJobOrderImages(888), isNull);
          expect(jobGetCalls, 1);
          expect(jobsSignals.isJobNotAssigned(888), isTrue);

          expect(await soSignals.fetchRemoteOrderById(999), isNull);
          expect(await soSignals.fetchRemoteOrderById(999), isNull);
          expect(await soSignals.getServiceOrderImages(999), isNull);
          expect(soGetCalls, 1);
          expect(soSignals.isOrderNotAssigned(999), isTrue);
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: JobOrderDetailScreen(
              jobId: 888,
              jobsSignals: jobsSignals,
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Order Reassigned'), findsOneWidget);

        // Now test 429 RATE_LIMITED -> no /Users/login fallback + countdown UI
        final authService = AuthService(
          api: ApiClient.instance,
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = loginMockAdapter,
          ),
        );
        RateLimitedAuthException? rateErr;
        await tester.runAsync(() async {
          try {
            await authService.login(username: 'tech', password: 'bad');
          } on RateLimitedAuthException catch (e) {
            rateErr = e;
          }
        });
        expect(rateErr, isNotNull);
        expect(rateErr!.retryAfterSeconds, 45);
        expect(loginMockAdapter.requests.single.uri.path, '/api/Auth/login');

        AuthSignals.instance.rateLimitUntil.value =
            DateTime.now().add(const Duration(seconds: 30));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: const LoginScreen(),
          ),
        );
        await tester.pump();
        expect(find.textContaining('Wait '), findsOneWidget);

        AuthSignals.instance.rateLimitUntil.value = null;
        await tester.pump();
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          soSignals.dispose();
        });
      } finally {
        ApiClient.blockNetworkForTesting = true;
        ApiClient.instance.dio.httpClientAdapter = prevAdapter;
        ApiClient.instance.dio.options.baseUrl = prevBaseUrl;
        await tester.runAsync(() => appDb.close());
      }
    });

    test(
        '5. Offline LCPNapLocation UUID -> POST with Idempotency-Key -> local_id_map -> subsequent PATCH uses numeric server ID',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);

      final adapter = _MockV13Adapter((req) async {
        if (req.method == 'POST' && req.uri.path == '/api/LCPNapLocations') {
          return _jsonResp({'id': 9104});
        }
        if (req.method == 'PATCH' &&
            req.uri.path == '/api/LCPNapLocations/9104') {
          return _jsonResp({'ok': true});
        }
        return _jsonResp({'error': 'Unexpected ${req.method} ${req.uri.path}'},
            statusCode: 400);
      });

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v13-rs256',
        });

        final plantRepo = LcpNapRepository(
          appDb.lcpNapLocationsDao,
          null,
          () => true,
          appDb.pendingAttachmentsDao,
          db.writeTransaction,
        );

        final created = await plantRepo.createLocation(
          lcp: 'LCP-88',
          nap: 'NAP-88',
          portTotal: 16,
          coordinates: '14.60, 121.02',
          city: 'Pasig',
        );
        expect(created, isNotNull);
        final localUuid = created!.rowId;
        expect(int.tryParse(localUuid), isNull);

        final connector = SwitchFiberBackendConnector(
          endpoint: 'https://powersync.example.com',
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
          pendingAttachments: appDb.pendingAttachmentsDao,
          syncConflicts: appDb.syncConflictsDao,
          localIdMap: appDb.localIdMapDao,
        );

        await connector.uploadData(db);
        expect(adapter.requests.first.headers['Idempotency-Key'], localUuid);
        expect(
          await appDb.localIdMapDao.resolveServerId(
            entityType: 'lcp_nap_locations',
            localId: localUuid,
          ),
          '9104',
        );

        await db.execute(
          'UPDATE lcp_nap_locations SET street = ?, port_total = ? WHERE id = ?',
          ['42 Fiber Ave', 32, localUuid],
        );

        await connector.uploadData(db);
        expect(
          adapter.requests.map((r) => '${r.method} ${r.uri.path}').toList(),
          ['POST /api/LCPNapLocations', 'PATCH /api/LCPNapLocations/9104'],
        );
        expect(adapter.requests[1].rawText, contains('42 Fiber Ave'));
      } finally {
        await appDb.close();
      }
    });

    testWidgets(
        '6. Auth 401 preserves ps_crud/pending_attachments, History paginates SQLite LIMIT 50 OFFSET ?, and JobOrderDetailScreen pops on Complete',
        (tester) async {
      final db = await tester.runAsync(() async => openReplicatedDb());
      final appDb = AppDatabase(db!);

      try {
        await tester.runAsync(() async {
          FlutterSecureStorage.setMockInitialValues({
            AppConstants.keyPowerSyncGatewayToken: 'expired-gw',
            AppConstants.keyUserSession:
                '{"id":7,"username":"tech7","email":"juan@example.com"}',
          });

          await db.execute(
            'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) '
            'VALUES (?, ?, ?, ?, ?)',
            ['550', 'JO-550', 'Offline Auth Test', 'Addr 550', 'In Progress'],
          );

          final photoPath =
              await PhotoStorageService.instance.savePendingMediaBytes(
            Uint8List.fromList([7, 7, 7]),
            extension: 'jpg',
          );
          await appDb.pendingAttachmentsDao.upsert(
            entityType: 'job_orders',
            entityId: '550',
            slotName: 'setup_image',
            filePath: photoPath,
          );

          var unauthorizedCalled = false;
          final adapter401 = _MockV13Adapter(
            (_) async => _jsonResp({'error': 'Expired'}, statusCode: 401),
          );
          final connector = SwitchFiberBackendConnector(
            endpoint: 'https://powersync.example.com',
            gatewayClient: PowerSyncGatewayClient(
              baseUrl: 'https://gateway.example.com',
              dio: Dio()..httpClientAdapter = adapter401,
            ),
            pendingAttachments: appDb.pendingAttachmentsDao,
            onUnauthorized: () => unauthorizedCalled = true,
          );

          await expectLater(
            connector.uploadData(db),
            throwsA(isA<PowerSyncUploadException>()),
          );
          expect(unauthorizedCalled, isTrue);
          expect(await db.getNextCrudTransaction(), isNotNull);
          expect(await appDb.pendingAttachmentsDao.countPending(), 1);
          await db.execute('DELETE FROM ps_crud');
          await appDb.pendingAttachmentsDao
              .deleteForEntity('job_orders', '550');

          // Seed 55 completed jobs for pagination check + 1 open job with filed report for Complete pop test.
          for (var i = 1; i <= 55; i++) {
            final day = (i % 28) + 1;
            final iso = '2026-10-${day.toString().padLeft(2, '0')}T10:00:00';
            await appDb.jobOrdersDao.insertOrUpdateJob(
              JobOrderDto(
                id: 2000 + i,
                ticketNumber: 'JO-${2000 + i}',
                customerName: 'History Tech $i',
                address: 'Street $i',
                status: 'Completed',
                onsiteStatus: 'Done',
                assignedEmail: 'juan@example.com',
                modifiedDate: DateTime(2026, 10, day, 10),
                dateInstalled: DateTime.parse(iso),
              ),
              synced: true,
            );
          }

          /*
          await appDb.jobOrdersDao.insertOrUpdateJob(
            JobOrderDto(
              id: 3001,
              ticketNumber: 'JO-3001',
              customerName: 'Pop On Complete',
              address: 'First St',
              status: 'Scheduled',
              onsiteStatus: 'Done',
              modemRouterSN: 'SN-3001',
              clientSignature: 'data:image/png;base64,abc',
              startTimeStamp: DateTime.now().toUtc(),
              // Gene - Dec, 13, 2026: include finished timing so Complete job CTA is unlocked
              endTimeStamp:
                  DateTime.now().toUtc().add(const Duration(minutes: 10)),
              assignedEmail: 'juan@example.com',
            ),
            synced: true,
          );
          */
          // Gene - Dec, 14, 2026: include required plant and router model on JO-3001 pop test
          await appDb.jobOrdersDao.insertOrUpdateJob(
            JobOrderDto(
              id: 3001,
              ticketNumber: 'JO-3001',
              customerName: 'Pop On Complete',
              address: 'First St',
              status: 'Scheduled',
              onsiteStatus: 'Done',
              lcp: 'LCP 001',
              nap: 'NAP 001',
              port: 'PORT 001',
              vlan: 'VLAN 100',
              connectionType: 'PPPoE',
              routerModel: 'Huawei 5v5',
              modemRouterSN: 'SN-3001',
              clientSignature: 'data:image/png;base64,abc',
              startTimeStamp: DateTime.now().toUtc(),
              // Gene - Dec, 13, 2026: include finished timing so Complete job CTA is unlocked
              endTimeStamp:
                  DateTime.now().toUtc().add(const Duration(minutes: 10)),
              assignedEmail: 'juan@example.com',
            ),
            synced: true,
          );
        });

        final repo = JobRepository(appDb.jobOrdersDao);
        final jobsSignals = JobsSignals(repo);
        jobsSignals.setTechnicianEmail('juan@example.com');

        final page1 = await tester.runAsync(
          () => jobsSignals.getHistoryJobsPage(limit: 50, offset: 0),
        );
        final page2 = await tester.runAsync(
          () => jobsSignals.getHistoryJobsPage(limit: 50, offset: 50),
        );
        expect(page1!.length, 50);
        expect(page2!.length, 5);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: JobHistoryView(jobsSignals: jobsSignals)),
          ),
        );
        /*
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
        */
        // Gene - Dec, 14, 2026: wait for history rows and ListView instead of a fixed 160ms sleep
        await pumpUntil(
          tester,
          () =>
              jobsSignals.allJobs.value.isNotEmpty &&
              find.byType(ListView).evaluate().isNotEmpty,
        );
        final listScroll = tester.state<ScrollableState>(
          find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        listScroll.position.jumpTo(listScroll.position.maxScrollExtent - 250);
        await tester.pump();
        final loadMoreBtn = find.byKey(const ValueKey('job_history_load_more'));
        await tester.scrollUntilVisible(
          loadMoreBtn,
          100,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        if (loadMoreBtn.evaluate().isNotEmpty) {
          await tester.tap(loadMoreBtn);
        }
        /*
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump();
        }
        */
        // Gene - Dec, 14, 2026: wait for page 2 to finish loading and remove the Load more button
        await pumpUntil(tester, () => loadMoreBtn.evaluate().isEmpty);
        await tester.scrollUntilVisible(
          find.text('History Tech 28'),
          200,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        expect(find.text('History Tech 28'), findsOneWidget);

        // Verify JobOrderDetailScreen pops cleanly when Complete job succeeds.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute(
                      builder: (_) => JobOrderDetailScreen(
                        jobId: 3001,
                        jobsSignals: jobsSignals,
                      ),
                    ),
                  ),
                  child: const Text('Open 3001'),
                ),
              ),
            ),
          ),
        );
        /*
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        */
        // Gene - Dec, 14, 2026: wait until job 3001 is present in signals before opening detail screen
        await pumpUntil(
          tester,
          () => jobsSignals.allJobs.value.any((j) => j.id == 3001),
        );
        await tester.tap(find.text('Open 3001'));
        await tester.pumpAndSettle();
        expect(find.byType(JobOrderDetailScreen), findsOneWidget);

        await tester.tap(find.text('Complete job'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Complete'));
        /*
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }
        */
        // Gene - Dec, 14, 2026: wait for completeJob, reloadFromLocal, and route pop instead of 200ms fixed wait
        await pumpUntil(
          tester,
          () => find.byType(JobOrderDetailScreen).evaluate().isEmpty,
          pumpStep: const Duration(milliseconds: 100),
        );
        await tester.pumpAndSettle();
        expect(find.byType(JobOrderDetailScreen), findsNothing);
        expect(find.text('Open 3001'), findsOneWidget);

        await tester.runAsync(() => jobsSignals.dispose());
      } finally {
        await tester.runAsync(() => appDb.close());
      }
    });

    // Gene - Dec, 13, 2026: verify timing ownership validation, bearer/idempotency headers, and 400/403/404 handling without logout or DB clear
    test(
        '7. Timing APIs enforce positive order IDs, Bearer + Idempotency-Key headers, and handle 400/403 NOT_ASSIGNED/404 without logout or DB wipe',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      final prevAdapter = ApiClient.instance.dio.httpClientAdapter;
      final prevBaseUrl = ApiClient.instance.dio.options.baseUrl;
      final prevOnUnauthorized = ApiClient.instance.onUnauthorized;
      var unauthorizedTriggered = false;
      var nextTimingStatus = 403;

      final adapter = _MockV13Adapter((req) async {
        expect(req.headers['Authorization'], 'Bearer timing-session-token');
        expect(req.headers['Idempotency-Key'], isNotEmpty);
        if (nextTimingStatus == 403) {
          return _jsonResp({
            'error': 'Order is not assigned to you.',
            'code': 'NOT_ASSIGNED',
          }, statusCode: 403);
        }
        if (nextTimingStatus == 404) {
          return _jsonResp({'error': 'Order not found.'}, statusCode: 404);
        }
        return _jsonResp({'error': 'Invalid order ID.'}, statusCode: 400);
      });

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'timing-session-token',
        });
        ApiClient.blockNetworkForTesting = false;
        ApiClient.instance.dio.httpClientAdapter = adapter;
        ApiClient.instance.dio.options.baseUrl =
            'https://gateway.example.com/api';
        ApiClient.instance.onUnauthorized = () => unauthorizedTriggered = true;

        final jobApi = DioJobOrdersApi(ApiClient.instance);
        final soApi = ServiceOrdersApi(ApiClient.instance);
        final gwClient = PowerSyncGatewayClient(
          baseUrl: 'https://gateway.example.com',
          dio: Dio()..httpClientAdapter = adapter,
        );
        /*
        final start = DateTime.utc(2026, 12, 13, 8, 0);
        final end = DateTime.utc(2026, 12, 13, 9, 0);

        await expectLater(
          () => jobApi.createTiming(joId: 0, techId: '7', startTime: start),
          throwsArgumentError,
        );
        await expectLater(
          () => jobApi.updateTiming(
            joId: -1,
            techId: '7',
            startTime: start,
            endTime: end,
          ),
          throwsArgumentError,
        );
        await expectLater(
          () => soApi.createTiming(joId: 0, techId: '7', startTime: start),
          throwsArgumentError,
        );
        await expectLater(
          () => gwClient.sendTiming(
            method: 'POST',
            apiPath: '/api/JobOrders/createtiming',
            body: {'joId': 0, 'techId': '7'},
            bearerToken: 'timing-session-token',
          ),
          throwsArgumentError,
        );
        expect(adapter.requests, isEmpty);

        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          ['401', 'JO-401', 'Timing Sub', 'Main St', 'Scheduled', 'tech@example.com'],
        );
        await db.execute(
          'INSERT INTO service_orders (id, account_number, full_name, contact_number, email_address, address, support_status, visit_status, concern, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            '501',
            'SO-501',
            'Repair Sub',
            '09170000000',
            'sub@example.com',
            '2nd St',
            'Open',
            'Scheduled',
            'LOS',
            'tech@example.com',
          ],
        );

        final repo = JobRepository(
          appDb.jobOrdersDao,
          api: jobApi,
          isReplicatedMode: () => false,
        );
        final jobsSignals = JobsSignals(repo);
        final soSignals = ServiceOrdersSignals(
          api: soApi,
          dao: appDb.serviceOrdersDao,
          isReplicatedMode: () => false,
        );

        // 403 NOT_ASSIGNED marks order reassigned and never logs out.
        nextTimingStatus = 403;
        final jo403Msg = await jobsSignals.startJob(
          (await appDb.jobOrdersDao.getJobById(401))!,
          techId: '7',
        );
        expect(jo403Msg, contains('no longer assigned'));
        expect(jobsSignals.isJobNotAssigned(401), isTrue);

        final so403Msg = await soSignals.startOrder(
          (await appDb.serviceOrdersDao.getOrderById(501))!,
          techId: '7',
        );
        expect(so403Msg, contains('no longer assigned'));
        expect(soSignals.isOrderNotAssigned(501), isTrue);

        // 404 and 400 return clean messages without clearing DB or triggering logout.
        nextTimingStatus = 404;
        final jo404Msg = await jobsSignals.finishJob(
          (await appDb.jobOrdersDao.getJobById(401))!,
          techId: '7',
        );
        expect(jo404Msg, contains('not found'));

        nextTimingStatus = 400;
        final so400Msg = await soSignals.finishOrder(
          (await appDb.serviceOrdersDao.getOrderById(501))!,
          techId: '7',
        );
        expect(so400Msg, contains('Could not sync timing'));

        expect(unauthorizedTriggered, isFalse);
        expect(await appDb.jobOrdersDao.getJobById(401), isNotNull);
        expect(await appDb.serviceOrdersDao.getOrderById(501), isNotNull);

        // PUT updatetiming via gateway client succeeds with timing row id.
        adapter.requests.clear();
        await expectLater(
          gwClient.sendTiming(
            method: 'PUT',
            apiPath: '/api/JobOrders/updatetiming',
            body: {
              'id': 88,
              'joId': 401,
              'techId': '7',
              'startTime': start.toIso8601String(),
              'endTime': end.toIso8601String(),
            },
            bearerToken: 'timing-session-token',
          ),
          throwsA(isA<PowerSyncUploadException>()),
        );
        expect(adapter.requests.single.headers['Idempotency-Key'], isNotEmpty);
        */
        // Gene - Dec, 13, 2026: verify Work Clocks v2 ID validation, Bearer + Idempotency-Key headers, and 400/403 NOT_ASSIGNED/404 handling
        final start = DateTime.utc(2026, 12, 13, 8, 0);

        await expectLater(
          () => gwClient.startWorkClock(
            entityType: WorkClockEntityType.jobOrder,
            entityId: 0,
            bearerToken: 'timing-session-token',
          ),
          throwsArgumentError,
        );
        await expectLater(
          () => gwClient.stopWorkClock(
            entityType: WorkClockEntityType.serviceOrder,
            entityId: -1,
            bearerToken: 'timing-session-token',
          ),
          throwsArgumentError,
        );
        await expectLater(
          () => gwClient.syncWorkClock(
            session: WorkClockSession(
              id: 'invalid-order-uid',
              entityType: WorkClockEntityType.jobOrder,
              entityId: 0,
              userId: 7,
              status: WorkClockStatus.running,
              startedAtUtc: start,
              createdAtUtc: start,
              modifiedAtUtc: start,
            ),
            bearerToken: 'timing-session-token',
          ),
          throwsArgumentError,
        );
        await expectLater(
          () => gwClient.startWorkClock(
            entityType: WorkClockEntityType.jobOrder,
            entityId: 401,
            bearerToken: '',
          ),
          throwsA(
            isA<PowerSyncUploadException>()
                .having((e) => e.statusCode, 'code', 401),
          ),
        );
        expect(adapter.requests, isEmpty);

        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          [
            '401',
            'JO-401',
            'Timing Sub',
            'Main St',
            'Scheduled',
            'tech@example.com'
          ],
        );
        await db.execute(
          'INSERT INTO service_orders (id, account_number, full_name, contact_number, email_address, address, support_status, visit_status, concern, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            '501',
            'SO-501',
            'Repair Sub',
            '09170000000',
            'sub@example.com',
            '2nd St',
            'Open',
            'Scheduled',
            'LOS',
            'tech@example.com',
          ],
        );

        final clockRepo = WorkClockRepository(
          appDb.workClockSessionsDao,
          gatewayClient: gwClient,
          isReplicatedMode: () => false,
        );
        final repo = JobRepository(
          appDb.jobOrdersDao,
          api: jobApi,
          workClocks: clockRepo,
          isReplicatedMode: () => false,
        );
        final jobsSignals = JobsSignals(repo, isReplicatedMode: () => false);
        final soSignals = ServiceOrdersSignals(
          api: soApi,
          dao: appDb.serviceOrdersDao,
          workClockSignals: WorkClockSignals(clockRepo),
          isReplicatedMode: () => false,
        );

        // 403 NOT_ASSIGNED marks order reassigned, removes rejected local clock, and never logs out.
        nextTimingStatus = 403;
        final jo403Msg = await jobsSignals.startJob(
          (await appDb.jobOrdersDao.getJobById(401))!,
          techId: '7',
        );
        expect(jo403Msg, contains('no longer assigned'));
        expect(jobsSignals.isJobNotAssigned(401), isTrue);
        expect(
          await appDb.workClockSessionsDao.getOrderSessions(
            entityType: WorkClockEntityType.jobOrder,
            entityId: 401,
          ),
          isEmpty,
        );

        final so403Msg = await soSignals.startOrder(
          (await appDb.serviceOrdersDao.getOrderById(501))!,
          techId: '7',
        );
        expect(so403Msg, contains('no longer assigned'));
        expect(soSignals.isOrderNotAssigned(501), isTrue);
        expect(
          await appDb.workClockSessionsDao.getOrderSessions(
            entityType: WorkClockEntityType.serviceOrder,
            entityId: 501,
          ),
          isEmpty,
        );

        // 404 and 400 return clean messages without clearing DB or triggering logout.
        await appDb.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.jobOrder,
          entityId: 401,
          userId: 7,
        );
        nextTimingStatus = 404;
        final jo404Msg = await jobsSignals.finishJob(
          (await appDb.jobOrdersDao.getJobById(401))!,
          techId: '7',
        );
        expect(jo404Msg?.toLowerCase(), contains('not found'));

        await appDb.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 501,
          userId: 7,
        );
        nextTimingStatus = 400;
        final so400Msg = await soSignals.finishOrder(
          (await appDb.serviceOrdersDao.getOrderById(501))!,
          techId: '7',
        );
        expect(so400Msg, contains('Invalid order ID'));

        expect(unauthorizedTriggered, isFalse);
        expect(await appDb.jobOrdersDao.getJobById(401), isNotNull);
        expect(await appDb.serviceOrdersDao.getOrderById(501), isNotNull);

        adapter.requests.clear();
        await expectLater(
          gwClient.stopWorkClockByUid(
            sessionUid: 'test-uid-401',
            stoppedAtUtc: start.add(const Duration(hours: 1)),
            pauseReason: WorkClockPauseReasons.completed,
            bearerToken: 'timing-session-token',
            idempotencyKey: 'wcs-stop-401',
          ),
          throwsA(isA<PowerSyncUploadException>()),
        );
        expect(
            adapter.requests.single.headers['Idempotency-Key'], 'wcs-stop-401');

        await jobsSignals.dispose();
        soSignals.dispose();
      } finally {
        ApiClient.blockNetworkForTesting = true;
        ApiClient.instance.dio.httpClientAdapter = prevAdapter;
        ApiClient.instance.dio.options.baseUrl = prevBaseUrl;
        ApiClient.instance.onUnauthorized = prevOnUnauthorized;
        await appDb.close();
      }
    });

    // Gene - Dec, 13, 2026: test real HTTP gzip decompression, ETag If-None-Match, 304 no-op, and 11-table writeTransaction replacement
    test(
        '8. GET /api/sync/lookups sends Accept-Encoding: gzip, decompresses real gzip response, writes 11 tables in one transaction, and handles 304',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      HttpServer? server;
      var requestCount = 0;

      try {
        await HttpOverrides.runWithHttpOverrides(() async {
          server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          server!.listen((HttpRequest req) async {
            requestCount++;
            final acceptEnc =
                req.headers.value(HttpHeaders.acceptEncodingHeader) ?? '';
            expect(acceptEnc.toLowerCase(), contains('gzip'));

            if (requestCount == 1) {
              final payload = {
                'fetchedAt': '2026-12-13T10:15:00.000',
                'tables': {
                  'inventory_items': [
                    {
                      'id': 1,
                      'item_id': 'ITEM-1',
                      'name': 'Cable',
                      'quantity': 5
                    }
                  ],
                  'inventory_categories': [
                    {'id': 2, 'name': 'Fiber'}
                  ],
                  'inventory_logs': [
                    {
                      'id': 3,
                      'item_id': 'ITEM-1',
                      'quantity': 1,
                      'status': 'Approved'
                    }
                  ],
                  'plans': [
                    {'id': 4, 'name': 'Fiber 200', 'amount': 1699.0}
                  ],
                  'lcp': [
                    {'id': 5, 'name': 'LCP-Gzip'}
                  ],
                  'nap': [
                    {'id': 6, 'name': 'NAP-Gzip'}
                  ],
                  'vlans': [
                    {'id': 7, 'name': '100'}
                  ],
                  'lcpnap': [
                    {'id': 8, 'name': 'LCP-Gzip-NAP-Gzip'}
                  ],
                  'ports': [
                    {
                      'id': 9,
                      'name': 'P01',
                      'created_by_user_id': 'tech@example.com'
                    }
                  ],
                  'lcpnap_ports': [
                    {
                      'id': 10,
                      'name': 'P02',
                      'created_by_user_id': 'tech@example.com'
                    }
                  ],
                  'routers': [
                    {
                      'id': 11,
                      'name': 'HG8145V5',
                      'brand': 'Huawei',
                      'model': 'HG8145V5'
                    }
                  ],
                },
              };
              final compressed = gzip.encode(utf8.encode(jsonEncode(payload)));
              req.response.statusCode = HttpStatus.ok;
              req.response.headers
                  .set(HttpHeaders.contentTypeHeader, 'application/json');
              req.response.headers
                  .set(HttpHeaders.contentEncodingHeader, 'gzip');
              req.response.headers
                  .set(HttpHeaders.varyHeader, 'Accept-Encoding');
              req.response.headers.set(HttpHeaders.etagHeader, '"gz-etag-v13"');
              req.response.add(compressed);
              await req.response.close();
              return;
            }

            expect(
              req.headers.value(HttpHeaders.ifNoneMatchHeader),
              '"gz-etag-v13"',
            );
            req.response.statusCode = HttpStatus.notModified;
            req.response.headers.set(HttpHeaders.etagHeader, '"gz-etag-v13"');
            await req.response.close();
          });

          FlutterSecureStorage.setMockInitialValues({
            AppConstants.keyPowerSyncGatewayToken: 'gw-gzip-token',
          });
          ApiClient.blockNetworkForTesting = false;

          final gw = PowerSyncGatewayClient(
            baseUrl: 'http://127.0.0.1:${server!.port}',
          );
          final lookups = LookupsSyncService(
            gatewayClient: gw,
            lookupsDao: appDb.lookupsDao,
          );

          expect(await lookups.sync(), isTrue);
          expect(
            await SecureStorageService.instance
                .read(AppConstants.keyLookupsEtag),
            '"gz-etag-v13"',
          );

          for (final table in const [
            'inventory_items',
            'inventory_categories',
            'inventory_logs',
            'plans',
            'lcp',
            'nap',
            'vlans',
            'lcpnap',
            'ports',
            'lcpnap_ports',
            'routers',
          ]) {
            final rows = await appDb.getAll('SELECT * FROM $table');
            expect(rows.length, 1, reason: 'Expected 1 row in $table');
          }

          expect(await lookups.sync(), isFalse);
          expect(requestCount, 2);
          final plansAfter304 = await appDb.lookupsDao.getPlans();
          expect(plansAfter304.single.name, 'Fiber 200');
        }, _DirectHttpOverrides());
      } finally {
        ApiClient.blockNetworkForTesting = true;
        await server?.close(force: true);
        await appDb.close();
      }
    });

    // Gene - Dec, 13, 2026: verify 409 REASSIGNED/CANCELLED complete without stalling ps_crud and sanitized 502/503 keep ps_crud queued
    test(
        '9. 409 REASSIGNED and CANCELLED complete batch cleanly while sanitized 502 (no detail) and 503 throw transient errors without calling batch.complete',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      var statusFor303 = 502;

      final adapter = _MockV13Adapter((req) async {
        if (req.uri.path == '/api/JobOrders/301') {
          return _jsonResp({
            'error': 'Job reassigned.',
            'code': 'REASSIGNED',
            'assignedEmail': 'other@example.com',
          }, statusCode: 409);
        }
        if (req.uri.path == '/api/JobOrders/302') {
          return _jsonResp({
            'error': 'Job cancelled by dispatch.',
            'code': 'CANCELLED',
            'serverStatus': 'Cancelled',
          }, statusCode: 409);
        }
        if (req.uri.path == '/api/JobOrders/303') {
          if (statusFor303 == 502) {
            return _jsonResp({'error': 'Upstream gateway error'},
                statusCode: 502);
          }
          if (statusFor303 == 503) {
            return _jsonResp({'error': 'Service unavailable'}, statusCode: 503);
          }
        }
        return _jsonResp({'ok': true});
      });

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v13-rs256',
        });

        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) '
          'VALUES (?, ?, ?, ?, ?), (?, ?, ?, ?, ?), (?, ?, ?, ?, ?)',
          [
            '301',
            'JO-301',
            'Sub 1',
            'Addr 1',
            'In Progress',
            '302',
            'JO-302',
            'Sub 2',
            'Addr 2',
            'In Progress',
            '304',
            'JO-304',
            'Sub 4',
            'Addr 4',
            'In Progress',
          ],
        );

        final connector = SwitchFiberBackendConnector(
          endpoint: 'https://powersync.example.com',
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
          pendingAttachments: appDb.pendingAttachmentsDao,
          syncConflicts: appDb.syncConflictsDao,
          errorLog: appDb.syncErrorLogsDao,
        );

        await connector.uploadData(db);
        expect(await db.getNextCrudTransaction(), isNull);
        final conflicts = await appDb.syncConflictsDao.getUnresolved();
        expect(conflicts.map((c) => c.reason).toSet(),
            {'REASSIGNED', 'CANCELLED'});

        // Now verify sanitized 502 (no detail field) and 503 throw transient errors and do NOT complete ps_crud.
        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) '
          'VALUES (?, ?, ?, ?, ?)',
          ['303', 'JO-303', 'Sub 3', 'Addr 3', 'In Progress'],
        );

        statusFor303 = 502;
        await expectLater(
          connector.uploadData(db),
          throwsA(
            predicate<PowerSyncUploadException>(
              (e) =>
                  e.statusCode == 502 &&
                  e.isTransient &&
                  !e.isPermanent &&
                  e.message == 'Upstream gateway error',
            ),
          ),
        );
        expect(await db.getNextCrudTransaction(), isNotNull);

        statusFor303 = 503;
        await expectLater(
          connector.uploadData(db),
          throwsA(
            predicate<PowerSyncUploadException>(
              (e) => e.statusCode == 503 && e.isTransient && !e.isPermanent,
            ),
          ),
        );
        expect(await db.getNextCrudTransaction(), isNotNull);

        // Once upstream recovers, the preserved ps_crud mutation uploads cleanly.
        statusFor303 = 200;
        await connector.uploadData(db);
        expect(await db.getNextCrudTransaction(), isNull);
      } finally {
        await appDb.close();
      }
    });

    // Gene - Dec, 13, 2026: verify single gateway login call per attempt and 429 cooldown UI blocking
    testWidgets(
        '10. AuthService.login hits POST /api/Auth/login at most once on 502/503 and 429 blocks LoginScreen submit with cooldown',
        (tester) async {
      var gwCalls = 0;
      var legacyCalls = 0;
      var gwStatus = 502;

      final gwAdapter = _MockV13Adapter((req) async {
        gwCalls++;
        if (gwStatus == 429) {
          return _jsonResp(
            {'error': 'Rate limit exceeded.', 'code': 'RATE_LIMITED'},
            statusCode: 429,
            headers: {
              'Retry-After': ['25'],
            },
          );
        }
        return _jsonResp({'error': 'Bad gateway'}, statusCode: 502);
      });

      final prevAdapter = ApiClient.instance.dio.httpClientAdapter;
      final apiAdapter = _MockV13Adapter((req) async {
        legacyCalls++;
        return _jsonResp({
          'token': 'legacy-token',
          'user': {
            'id': 5,
            'username': 'tech5',
            'fname': 'Tech',
            'lname': 'Five',
            'email': 'tech5@example.com',
            'active': true,
          },
        });
      });

      try {
        ApiClient.blockNetworkForTesting = false;
        ApiClient.instance.dio.httpClientAdapter = apiAdapter;

        final authService = AuthService(
          api: ApiClient.instance,
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = gwAdapter,
          ),
        );

        // Even when gateway answers 502 and legacy login answers, gateway is NOT hit a second time.
        await tester.runAsync(() async {
          final user =
              await authService.login(username: 'tech5', password: 'pw');
          expect(user.username, 'tech5');
          expect(gwCalls, 1);
          expect(legacyCalls, 1);

          // Now test 429 with Retry-After header -> RateLimitedAuthException + LoginScreen cooldown UI.
          gwCalls = 0;
          legacyCalls = 0;
          gwStatus = 429;
          final authSignals = AuthSignals.forTesting(authService: authService);
          final ok =
              await authSignals.login(username: 'tech5', password: 'bad');
          expect(ok, isFalse);
          expect(gwCalls, 1);
          expect(legacyCalls, 0);
          expect(authSignals.rateLimitUntil.value, isNotNull);
        });

        AuthSignals.instance.rateLimitUntil.value =
            DateTime.now().add(const Duration(seconds: 25));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: const LoginScreen(),
          ),
        );
        await tester.pump();
        final waitBtn = find.textContaining('Wait ');
        expect(waitBtn, findsOneWidget);

        // Tapping submit during cooldown must not fire any login call.
        await tester.ensureVisible(waitBtn);
        await tester.tap(waitBtn, warnIfMissed: false);
        await tester.pump();
        expect(gwCalls, 1);

        AuthSignals.instance.rateLimitUntil.value = null;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      } finally {
        ApiClient.blockNetworkForTesting = true;
        ApiClient.instance.dio.httpClientAdapter = prevAdapter;
      }
    });

    // Gene - Dec, 13, 2026: verify dynamic powersync.endpoint priority, <15m proactive refresh, and offline 401 restart safety
    test(
        '11. fetchCredentials prefers dynamic powersync.endpoint, proactively refreshes <15m tokens, and offline 401 cold restart keeps ps_crud',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      final env = AppEnvironment.instance;
      var refreshCalls = 0;

      final adapter = _MockV13Adapter((req) async {
        if (req.uri.path == '/api/Auth/refresh') {
          refreshCalls++;
          return _jsonResp({
            'email': 'tech@example.com',
            'token': 'gw-refreshed',
            'tokenExpiresAt': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 2))
                .toIso8601String(),
            'powersync': {
              'token': 'ps-refreshed',
              'userId': 'tech@example.com',
              'endpoint': 'https://sync-https.example.com',
              'expiresAt': DateTime.now()
                  .toUtc()
                  .add(const Duration(minutes: 55))
                  .toIso8601String(),
            },
          });
        }
        return _jsonResp({'error': 'Offline'}, statusCode: 503);
      });

      try {
        env.configurePresetsForTesting(
          liveApiUrl: 'https://admin.switchfiber.ph/api',
          livePowerSyncEndpoint: 'https://compiled-fallback.example.com',
          livePowerSyncGatewayUrl: 'https://gateway.example.com',
        );
        await env.switchMode(AppEnvironmentMode.live,
            disconnectPowerSync: false);

        final storage = SecureStorageService.instance;
        await storage.write(AppConstants.keyPowerSyncGatewayToken, 'gw-old');
        await storage.write(
          AppConstants.keyPowerSyncGatewayTokenExpiresAt,
          DateTime.now()
              .toUtc()
              .add(const Duration(minutes: 10))
              .toIso8601String(),
        );
        await storage.write(AppConstants.keyPowerSyncToken, 'ps-old');
        await storage.write(
          AppConstants.keyPowerSyncTokenExpiresAt,
          DateTime.now()
              .toUtc()
              .add(const Duration(minutes: 40))
              .toIso8601String(),
        );
        await storage.write(
            AppConstants.keyPowerSyncUserId, 'tech@example.com');
        await storage.write(
          AppConstants.keyPowerSyncEndpoint,
          'https://dynamic-login.example.com',
        );
        env.setStoredPowerSyncEndpoint('https://dynamic-login.example.com');
        expect(
            env.activePowerSyncEndpoint, 'https://dynamic-login.example.com');

        final connector = SwitchFiberBackendConnector(
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
        );

        final creds = await connector.fetchCredentials();
        expect(refreshCalls, 1);
        expect(creds?.token, 'ps-refreshed');
        expect(creds?.endpoint, 'https://sync-https.example.com');

        // Seed unsynced job + pending attachment, simulate 401 token clear, then cold restart restoreSession() offline.
        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          [
            '777',
            'JO-777',
            'Offline 401 Sub',
            '777 Pine St',
            'Completed',
            'tech@example.com'
          ],
        );
        final photoPath = await PhotoStorageService.instance
            .savePendingMediaBytes(Uint8List.fromList([1, 2, 3]),
                extension: 'jpg');
        await appDb.pendingAttachmentsDao.upsert(
          entityType: 'job_orders',
          entityId: '777',
          slotName: 'setup_image',
          filePath: photoPath,
        );
        await storage.saveUserSession(jsonEncode(
          UserModel(
            id: 77,
            username: 'tech77',
            fname: 'Tech',
            lname: 'SeventySeven',
            email: 'tech@example.com',
            accessLevelId: 11,
            active: true,
          ).toJson(),
        ));
        await storage.write(
            AppConstants.keyLastSyncedUserEmail, 'tech@example.com');

        // Simulate 401 handler clearing bearer tokens while marking reauth_pending.
        await storage.clearTokensOnly(markReauthPending: true);

        PowerSyncService.instance.attachForTesting(
          db,
          connector: connector,
          replicatedMode: true,
        );
        final authSignals = AuthSignals.forTesting(
          authService: AuthService(
            gatewayClient: PowerSyncGatewayClient(
              baseUrl: 'https://gateway.example.com',
              dio: Dio()..httpClientAdapter = adapter,
            ),
          ),
          storage: storage,
          powerSync: PowerSyncService.instance,
        );

        await authSignals.restoreSession();
        expect(authSignals.currentUser.value?.username, 'tech77');
        expect(authSignals.reauthRequired.value, isTrue);
        expect(await db.getNextCrudTransaction(), isNotNull);
        expect(await appDb.pendingAttachmentsDao.countPending(), 1);
        expect(await authSignals.logout(), isFalse);
      } finally {
        await PowerSyncService.instance.resetForTesting(closeDb: false);
        env.resetForTesting();
        await appDb.close();
      }
    });

    /*
    // Gene - Dec, 13, 2026: verify assigned_service_orders_history subscribes on demand with TTL and unsubscribes on exit
    testWidgets(
        '12. ServiceOrderHistoryView subscribes assigned_service_orders_history on demand with 15m TTL only while open',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late ServiceOrdersSignals soSignals;

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: SwitchFiberBackendConnector(
            endpoint: 'https://sync.example.com',
            gatewayUrl: 'https://gateway.example.com',
          ),
          replicatedMode: true,
        );
        soSignals = ServiceOrdersSignals(
          dao: appDb.serviceOrdersDao,
          isReplicatedMode: () => true,
        );
        soSignals.setTechnicianEmail('tech@example.com');

        // Not subscribed before opening history view.
        final initialStreams = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(
            initialStreams, isNot(contains('assigned_service_orders_history')));
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ServiceOrderHistoryView(signals: soSignals),
          ),
        ),
      );
      await tester.pump();

      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        var found = false;
        while (DateTime.now().isBefore(deadline)) {
          final match = repDb.currentStatus.syncStreams?.where(
            (s) => s.subscription.name == 'assigned_service_orders_history',
          );
          if (match != null && match.isNotEmpty) {
            found = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(found, isTrue);
        final soHistory = repDb.currentStatus.syncStreams!.firstWhere(
          (s) => s.subscription.name == 'assigned_service_orders_history',
        );
        expect(soHistory.subscription.hasExplicitSubscription, isTrue);
        expect(soHistory.subscription.expiresAt, isNotNull);
        final ttlRemaining =
            soHistory.subscription.expiresAt!.difference(DateTime.now());
        expect(ttlRemaining.inMinutes, greaterThanOrEqualTo(14));
      });

      // Exiting history view disposes cleanly and calls unsubscribe() without keeping a permanent session subscription.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await PowerSyncService.instance.disconnectAndClear();
        soSignals.dispose();
        await PowerSyncService.instance.resetForTesting();
      });
    });
    */
    // Gene - Dec, 15, 2026: verify assigned_service_orders_history subscribes on connect and keeps full TTL across history view open/close
    testWidgets(
        '12. ServiceOrderHistoryView keeps assigned_service_orders_history subscribed for session across open/close and reconnect',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late ServiceOrdersSignals soSignals;

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: _NullCredentialsV13Connector(),
          replicatedMode: true,
        );
        await PowerSyncService.instance.connectIfConfigured();

        soSignals = ServiceOrdersSignals(
          dao: appDb.serviceOrdersDao,
          isReplicatedMode: () => true,
        );
        soSignals.setTechnicianEmail('tech@example.com');

        final initialStreams = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(initialStreams, contains('assigned_service_orders_history'));

        await PowerSyncService.instance.disconnect();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ServiceOrderHistoryView(signals: soSignals),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      await tester.runAsync(() async {
        final soHistory = repDb.currentStatus.syncStreams!.firstWhere(
          (s) => s.subscription.name == 'assigned_service_orders_history',
        );
        expect(soHistory.subscription.hasExplicitSubscription, isTrue);
        final expiresAt = soHistory.subscription.expiresAt;
        expect(
          expiresAt == null || expiresAt.difference(DateTime.now()).inMinutes > 30,
          isTrue,
        );

        await PowerSyncService.instance.disconnectAndClear();
        await PowerSyncService.instance.reconnect();

        final reconnectedStreams = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(
            reconnectedStreams, contains('assigned_service_orders_history'));

        soSignals.dispose();
        await PowerSyncService.instance.resetForTesting();
      });
    });
  });
}

// Gene - Dec, 15, 2026: offline connector stub for session stream subscription tests
class _NullCredentialsV13Connector extends SwitchFiberBackendConnector {
  _NullCredentialsV13Connector()
      : super(
          endpoint: 'https://sync.example.com',
          gatewayUrl: 'https://gateway.example.com',
        );

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async => null;
}
