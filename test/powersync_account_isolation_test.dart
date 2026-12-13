// Gene - Dec, 5, 2026: verify cross-account job isolation, token mismatch rejection, clean DB wipes on logout/switch, and sync diagnostics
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
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/services/auth_service.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/repositories/lcp_nap_repository.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/signals/lcp_nap_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/settings/screens/settings_screen.dart';

class _CapturedHttp {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String bodyText;

  const _CapturedHttp({
    required this.method,
    required this.uri,
    required this.headers,
    required this.bodyText,
  });
}

class _StubAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedHttp req) onRequest;
  final List<_CapturedHttp> requests = [];

  _StubAdapter(this.onRequest);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final part in requestStream) {
        chunks.addAll(part);
      }
    }
    final rec = _CapturedHttp(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: Map<String, dynamic>.from(options.headers),
      bodyText: chunks.isEmpty ? '' : utf8.decode(chunks, allowMalformed: true),
    );
    requests.add(rec);
    return onRequest(rec);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(dynamic payload, {int statusCode = 200}) {
  return ResponseBody.fromString(
    payload == null ? '' : jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

class _ThrowingJobsApi extends JobOrdersApi {
  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async {
    throw StateError('REST should not run in replicated mode');
  }

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) async {
    throw StateError('REST should not run in replicated mode');
  }

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async => null;

  @override
  Future<void> update(int id, Map<String, dynamic> body) async {}
}

class _ThrowingServiceApi extends ServiceOrdersApi {
  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async {
    throw StateError('REST should not run in replicated mode');
  }
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const techAEmail = 'tech.a@example.com';
  const guestEmail = 'guest.test@example.com';
  const syncUrl = 'https://sync.example.com';
  const gatewayUrl = 'https://gateway.example.com';

  late Directory tempDir;
  var dbSeq = 0;

  setUp(() async {
    ApiClient.blockNetworkForTesting = true;
    FlutterSecureStorage.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('sf_acct_iso_');
    await PowerSyncService.instance.resetForTesting();
  });

  tearDown(() async {
    await PowerSyncService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    AuthSignals.instance.clearReauthPrompt();
    AuthSignals.instance.rateLimitUntil.value = null;
    ApiClient.blockNetworkForTesting = false;
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<PowerSyncDatabase> openReplicatedDb() async {
    final db = Zone.root.run(
      () => PowerSyncDatabase(
        schema: powerSyncReplicatedSchema,
        path: p.join(tempDir.path, 'rep_${++dbSeq}.db'),
      ),
    );
    await db.initialize();
    return db;
  }

  group('PowerSync account isolation and auth hardening', () {
    test(
        '1. JobsSignals and ServiceOrdersSignals isolate Rescheduled, Scheduled, badges, and unsynced counts by technicianEmail',
        () async {
      final db = AppDatabase.forTesting();
      final jobsRepo = JobRepository(db.jobOrdersDao, api: _ThrowingJobsApi());
      final jobsSignals = JobsSignals(jobsRepo);
      final soSignals = ServiceOrdersSignals(
        dao: db.serviceOrdersDao,
        api: _ThrowingServiceApi(),
      );

      try {
        await db.jobOrdersDao.insertAllJobs([
          JobOrderDto(
            id: 101,
            ticketNumber: 'JO-101',
            customerName: 'Tech A Rescheduled',
            address: '101 Tech St',
            status: 'Rescheduled',
            assignedEmail: techAEmail,
            isSynced: false,
          ),
          JobOrderDto(
            id: 102,
            ticketNumber: 'JO-102',
            customerName: 'Tech A Started',
            address: '102 Tech St',
            status: 'Scheduled',
            assignedEmail: techAEmail,
            startTimeStamp: DateTime(2026, 12, 5, 9, 0),
          ),
          JobOrderDto(
            id: 103,
            ticketNumber: 'JO-103',
            customerName: 'Unassigned Open',
            address: '103 Open St',
            status: 'Scheduled',
            onsiteStatus: 'Failed',
            assignedEmail: '',
            isSynced: false,
          ),
          JobOrderDto(
            id: 201,
            ticketNumber: 'JO-201',
            customerName: 'Guest Scheduled',
            address: '201 Guest Ave',
            status: 'Scheduled',
            assignedEmail: guestEmail,
            isSynced: true,
          ),
          JobOrderDto(
            id: 202,
            ticketNumber: 'JO-202',
            customerName: 'Guest Activated',
            address: '202 Guest Ave',
            status: 'Activated',
            assignedEmail: guestEmail,
            dateInstalled: DateTime(2026, 12, 5),
          ),
          JobOrderDto(
            id: 203,
            ticketNumber: 'JO-203',
            customerName: 'Tech A Activated',
            address: '203 Tech St',
            status: 'Activated',
            assignedEmail: techAEmail,
            dateInstalled: DateTime(2026, 12, 5),
          ),
        ], synced: true);

        await db.jobOrdersDao.updateJobStatus(101, 'Rescheduled', isSynced: false);
        await db.jobOrdersDao.updateJobStatus(103, 'Scheduled', isSynced: false);

        await db.serviceOrdersDao.insertAllOrders([
          const ServiceOrderDto(
            id: 301,
            accountNumber: 'SO-301',
            fullName: 'Tech A Unsynced Repair',
            contactNumber: '09170000301',
            emailAddress: 'sub301@example.com',
            address: 'Addr 301',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            concern: 'LOS',
            assignedEmail: techAEmail,
            isSynced: false,
          ),
          const ServiceOrderDto(
            id: 302,
            accountNumber: 'SO-302',
            fullName: 'Guest Synced Repair',
            contactNumber: '09170000302',
            emailAddress: 'sub302@example.com',
            address: 'Addr 302',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            concern: 'Slow',
            assignedEmail: guestEmail,
            isSynced: true,
          ),
        ], synced: true);
        await db.execute(
          'UPDATE service_orders SET is_synced = 0 WHERE id = ?',
          ['301'],
        );

        /*
        await _waitUntil(() =>
            jobsSignals.allJobs.value.length == 6 &&
            soSignals.allOrders.value.length == 2);
        */
        // Gene - Dec, 6, 2026: wait for the unsynced status updates too so slow CI runners don't read pre-update snapshots
        await _waitUntil(() =>
            jobsSignals.allJobs.value.length == 6 &&
            jobsSignals.allJobs.value.where((j) => !j.isSynced).length == 2 &&
            soSignals.allOrders.value.length == 2 &&
            soSignals.allOrders.value.where((o) => !o.isSynced).length == 1);

        // Scope to guest account: no Tech A Rescheduled/started/unsynced jobs or unassigned rows appear.
        jobsSignals.setTechnicianEmail(guestEmail);
        soSignals.setTechnicianEmail(guestEmail);

        expect(jobsSignals.filteredJobs.value.map((j) => j.id).toList(), [201]);
        expect(jobsSignals.scheduledCount.value, 1);
        expect(jobsSignals.rescheduledCount.value, 0);
        expect(jobsSignals.unreadScheduledCount.value, 1);
        expect(jobsSignals.totalCount.value, 2);
        expect(jobsSignals.siteExceptionCount.value, 0);
        expect(jobsSignals.unsyncedCount.value, 0);
        expect(jobsSignals.activeStartedJob.value, isNull);
        expect(jobsSignals.historyJobs.value.map((j) => j.id).toList(), [202]);
        expect(soSignals.unsyncedCount.value, 0);

        // Switch scope to Tech A: only Tech A jobs and counts show up.
        jobsSignals.setTechnicianEmail(techAEmail);
        soSignals.setTechnicianEmail(techAEmail);

        expect(
          jobsSignals.filteredJobs.value.map((j) => j.id).toSet(),
          {101, 102},
        );
        expect(jobsSignals.scheduledCount.value, 1);
        expect(jobsSignals.rescheduledCount.value, 1);
        expect(jobsSignals.unreadScheduledCount.value, 1);
        expect(jobsSignals.totalCount.value, 3);
        expect(jobsSignals.unsyncedCount.value, 1);
        expect(jobsSignals.activeStartedJob.value?.id, 102);
        expect(jobsSignals.historyJobs.value.map((j) => j.id).toList(), [203]);
        expect(soSignals.unsyncedCount.value, 1);
      } finally {
        await jobsSignals.dispose();
        soSignals.dispose();
        await db.close();
      }
    });

    test(
        '2. SwitchFiberBackendConnector rejects mismatched cached, minted, refreshed, and non-gateway user tokens',
        () async {
      final futureExp = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 6))
          .toIso8601String();
      final storage = SecureStorageService.instance;

      // Case A: stored keyPowerSyncUserId belongs to Tech A while session is Guest -> 0 HTTP requests.
      var unauthCalls = 0;
      final adapterA = _StubAdapter((_) async => _jsonBody({'ok': true}));
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyUserSession: jsonEncode({
          'id': 24,
          'username': 'guest',
          'email': guestEmail,
        }),
        AppConstants.keyPowerSyncUserId: techAEmail,
        AppConstants.keyPowerSyncGatewayToken: 'gw-token-tech-a',
        AppConstants.keyPowerSyncGatewayTokenExpiresAt: futureExp,
        AppConstants.keyPowerSyncToken: 'ps-token-tech-a',
        AppConstants.keyPowerSyncTokenExpiresAt: futureExp,
        AppConstants.keyJwtToken: 'jwt-tech-a',
      });

      final connectorA = SwitchFiberBackendConnector(
        endpoint: syncUrl,
        gatewayClient: PowerSyncGatewayClient(
          baseUrl: gatewayUrl,
          dio: Dio()..httpClientAdapter = adapterA,
        ),
        onUnauthorized: () => unauthCalls++,
      );
      expect(await connectorA.fetchCredentials(), isNull);
      expect(adapterA.requests, isEmpty);
      expect(unauthCalls, 1);
      expect(await storage.read(AppConstants.keyPowerSyncGatewayToken), isNull);
      expect(await storage.read(AppConstants.keyPowerSyncToken), isNull);
      expect(await storage.read(AppConstants.keyPowerSyncUserId), isNull);
      expect(await storage.getToken(), isNull);

      // Case B: keyPowerSyncUserId unset, but Gateway mints a token for Tech A -> rejected & cleared.
      unauthCalls = 0;
      final adapterB = _StubAdapter((req) async {
        if (req.uri.path == '/api/Auth/powersync-token') {
          return _jsonBody({
            'token': 'ps-for-tech-a',
            'expiresAt': futureExp,
            'userId': techAEmail,
            'endpoint': syncUrl,
          });
        }
        return _jsonBody({'ok': true});
      });
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyUserSession: jsonEncode({
          'id': 24,
          'username': 'guest',
          'email': guestEmail,
        }),
        AppConstants.keyPowerSyncGatewayToken: 'gw-from-tech-a',
      });

      final connectorB = SwitchFiberBackendConnector(
        endpoint: syncUrl,
        gatewayClient: PowerSyncGatewayClient(
          baseUrl: gatewayUrl,
          dio: Dio()..httpClientAdapter = adapterB,
        ),
        onUnauthorized: () => unauthCalls++,
      );
      expect(await connectorB.fetchCredentials(), isNull);
      expect(unauthCalls, 1);
      expect(await storage.read(AppConstants.keyPowerSyncGatewayToken), isNull);
      expect(await storage.read(AppConstants.keyPowerSyncToken), isNull);
      expect(await storage.read(AppConstants.keyPowerSyncUserId), isNull);

      // Case C: Proactive refresh returns a session belonging to Tech A -> rejected & cleared.
      unauthCalls = 0;
      final soonExp = DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 2))
          .toIso8601String();
      final adapterC = _StubAdapter((req) async {
        return _jsonBody({
          'email': techAEmail,
          'token': 'refreshed-gw-tech-a',
          'tokenExpiresAt': futureExp,
          'powersync': {
            'token': 'refreshed-ps-tech-a',
            'expiresAt': futureExp,
            'userId': techAEmail,
            'endpoint': syncUrl,
          },
        });
      });
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyUserSession: jsonEncode({
          'id': 24,
          'username': 'guest',
          'email': guestEmail,
        }),
        AppConstants.keyPowerSyncGatewayToken: 'gw-expiring',
        AppConstants.keyPowerSyncGatewayTokenExpiresAt: soonExp,
      });

      final connectorC = SwitchFiberBackendConnector(
        endpoint: syncUrl,
        gatewayClient: PowerSyncGatewayClient(
          baseUrl: gatewayUrl,
          dio: Dio()..httpClientAdapter = adapterC,
        ),
        onUnauthorized: () => unauthCalls++,
      );
      expect(await connectorC.fetchCredentials(), isNull);
      expect(unauthCalls, 1);
      expect(await storage.read(AppConstants.keyPowerSyncGatewayToken), isNull);
      expect(await storage.read(AppConstants.keyPowerSyncToken), isNull);

      // Case D: Non-gateway mode rejects cached token tagged with Tech A's userId.
      unauthCalls = 0;
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyUserSession: jsonEncode({
          'id': 24,
          'username': 'guest',
          'email': guestEmail,
        }),
        AppConstants.keyPowerSyncUserId: techAEmail,
        AppConstants.keyPowerSyncToken: 'static-ps-tech-a',
      });
      final connectorD = SwitchFiberBackendConnector(
        endpoint: syncUrl,
        gatewayUrl: '',
        onUnauthorized: () => unauthCalls++,
      );
      expect(await connectorD.fetchCredentials(), isNull);
      expect(unauthCalls, 1);
      expect(await storage.read(AppConstants.keyPowerSyncToken), isNull);
      expect(await storage.read(AppConstants.keyPowerSyncUserId), isNull);
    });

    test(
        '3. AuthService.login wipes stale account tokens and refuses tokenless fallback in Gateway mode',
        () async {
      final prevAdapter = ApiClient.instance.dio.httpClientAdapter;
      final prevBlock = ApiClient.blockNetworkForTesting;
      final storage = SecureStorageService.instance;

      try {
        // Case A: Gateway login succeeds with omitted endpoint/expiresAt -> wipes old Tech A metadata.
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'old-gw-tech-a',
          AppConstants.keyPowerSyncGatewayTokenExpiresAt:
              '2026-12-06T00:00:00Z',
          AppConstants.keyPowerSyncToken: 'old-ps-tech-a',
          AppConstants.keyPowerSyncTokenExpiresAt: '2026-12-06T00:00:00Z',
          AppConstants.keyPowerSyncUserId: techAEmail,
          AppConstants.keyPowerSyncEndpoint: 'https://old.example.com',
          AppConstants.keyJwtToken: 'old-jwt-tech-a',
        });

        ApiClient.blockNetworkForTesting = false;
        ApiClient.instance.dio.httpClientAdapter = _StubAdapter((req) async {
          return _jsonBody({
            'id': 24,
            'username': 'guest',
            'fname': 'Guest',
            'lname': 'Test',
            'email': guestEmail,
            'active': true,
          });
        });

        final gwSuccessAdapter = _StubAdapter((req) async {
          return _jsonBody({
            'user': {
              'id': 24,
              'username': 'guest',
              'fname': 'Guest',
              'lname': 'Test',
              'email': guestEmail,
              'active': true,
            },
            'token': 'gw-guest-jwt',
            'powersync': {
              'token': 'ps-guest-rs256',
              'userId': '  $guestEmail  ',
              'endpoint': '',
            },
          });
        });

        final authOk = AuthService(
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: gatewayUrl,
            dio: Dio()..httpClientAdapter = gwSuccessAdapter,
          ),
        );
        final loggedIn = await authOk.login(
          username: 'guest',
          password: 'demo-password',
        );
        expect(loggedIn.email, guestEmail);
        expect(
          await storage.read(AppConstants.keyPowerSyncUserId),
          guestEmail,
        );
        expect(
          await storage.read(AppConstants.keyPowerSyncGatewayToken),
          'gw-guest-jwt',
        );
        expect(
          await storage.read(AppConstants.keyPowerSyncToken),
          'ps-guest-rs256',
        );
        expect(await storage.read(AppConstants.keyPowerSyncEndpoint), isNull);
        expect(
          await storage.read(AppConstants.keyPowerSyncTokenExpiresAt),
          isNull,
        );
        expect(
          await storage.read(AppConstants.keyPowerSyncGatewayTokenExpiresAt),
          isNull,
        );

        // Case B: Gateway 503 + tokenless /Users/login must throw and clear stale tokens.
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'stale-gw-tech-a',
          AppConstants.keyPowerSyncToken: 'stale-ps-tech-a',
          AppConstants.keyPowerSyncUserId: techAEmail,
          AppConstants.keyJwtToken: 'stale-jwt-tech-a',
        });

        final gwFailAdapter = _StubAdapter(
          (_) async => _jsonBody({'message': 'Gateway down'}, statusCode: 503),
        );
        final authFail = AuthService(
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: gatewayUrl,
            dio: Dio()..httpClientAdapter = gwFailAdapter,
          ),
        );

        await expectLater(
          () => authFail.login(username: 'guest', password: 'demo-password'),
          throwsA(
            isA<Exception>().having(
              (e) => e.toString(),
              'message',
              contains('Could not connect to sync server'),
            ),
          ),
        );
        expect(await storage.getUserSession(), isNull);
        expect(await storage.getToken(), isNull);
        expect(await storage.read(AppConstants.keyPowerSyncGatewayToken), isNull);
        expect(await storage.read(AppConstants.keyPowerSyncToken), isNull);
        expect(await storage.read(AppConstants.keyPowerSyncUserId), isNull);
      } finally {
        ApiClient.instance.dio.httpClientAdapter = prevAdapter;
        ApiClient.blockNetworkForTesting = prevBlock;
      }
    });

    test(
        '4. PowerSyncService.disconnectAndClear and AuthSignals isolate DB across logout and account switches while preserving same-user 401 reauth',
        () async {
      final repDb = await openReplicatedDb();
      final storage = SecureStorageService.instance;
      PowerSyncService.instance.attachForTesting(
        repDb,
        connector: SwitchFiberBackendConnector(endpoint: '', gatewayUrl: ''),
        replicatedMode: true,
      );

      final prevAdapter = ApiClient.instance.dio.httpClientAdapter;
      final prevBlock = ApiClient.blockNetworkForTesting;

      Future<void> seedOperationalRows(String ticket, String attachId) async {
        await repDb.execute(
          'INSERT OR REPLACE INTO job_orders (id, ticket_number, customer_name, address, status, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          ['501', ticket, 'Seed Sub', '1 Fiber Way', 'Scheduled', techAEmail],
        );
        await repDb.execute(
          'INSERT OR REPLACE INTO service_orders (id, account_number, full_name, contact_number, email_address, address, support_status, visit_status, concern, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            '601',
            'SO-601',
            'Repair Sub',
            '0917',
            'sub@example.com',
            '2 Fiber Way',
            'Open',
            'Scheduled',
            'LOS',
            techAEmail,
          ],
        );
        await repDb.execute(
          'INSERT OR REPLACE INTO lcp_nap_locations (id, lcp, nap, lcp_nap, port_total) '
          'VALUES (?, ?, ?, ?, ?)',
          ['701', 'LCP 1', 'NAP 1', 'LCP 1 - NAP 1', 8],
        );
        await repDb.execute(
          'INSERT OR REPLACE INTO pending_attachments (id, entity_type, entity_id, slot_name, file_path, delete_flag, status) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          [attachId, 'job_orders', '501', 'setup_image', '/tmp/a.jpg', 0, 'PENDING'],
        );
        await repDb.execute(
          'INSERT OR REPLACE INTO sync_conflicts (id, entity_type, entity_id, reason, status_code, message, resolved) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          ['c-1', 'job_orders', '501', 'REASSIGNED', 409, 'conflict', 0],
        );
        await repDb.execute(
          'INSERT OR REPLACE INTO local_id_map (id, entity_type, local_id, server_id) '
          'VALUES (?, ?, ?, ?)',
          ['m-1', 'lcp_nap_locations', 'uuid-1', '701'],
        );
        await repDb.execute(
          'INSERT OR REPLACE INTO sync_error_logs (id, seq, entity_type, entity_id, operation, status_code, message, resolved) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          ['e-1', 1, 'JOB_ORDER', 501, 'UPDATE', 400, 'err', 0],
        );
      }

      Future<int> countTable(String table) async {
        final row = await repDb.get('SELECT count(*) AS c FROM $table');
        return (row['c'] as num).toInt();
      }

      try {
        ApiClient.blockNetworkForTesting = false;
        var activeUsername = 'tech_a';
        var activeEmail = techAEmail;
        ApiClient.instance.dio.httpClientAdapter = _StubAdapter((_) async {
          return _jsonBody({
            'id': 9,
            'username': activeUsername,
            'fname': 'Test',
            'lname': 'User',
            'email': activeEmail,
            'active': true,
          });
        });

        final gwClient = PowerSyncGatewayClient(
          baseUrl: gatewayUrl,
          dio: Dio()
            ..httpClientAdapter = _StubAdapter((_) async {
              return _jsonBody({
                'email': activeEmail,
                'token': 'gw-$activeUsername',
                'powersync': {
                  'token': 'ps-$activeUsername',
                  'userId': activeEmail,
                  'endpoint': syncUrl,
                },
              });
            }),
        );

        final authSignals = AuthSignals.forTesting(
          authService: AuthService(gatewayClient: gwClient),
          storage: storage,
          powerSync: PowerSyncService.instance,
        );

        // Preserve timing history and lookup tables across disconnectAndClear().
        await repDb.execute(
          'INSERT INTO work_timing_history (id, order_type, order_id, user_id, work_date, start_time, created_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          [
            'w-1',
            'JOB_ORDER',
            501,
            '9',
            '2026-12-05',
            '2026-12-05T09:00:00Z',
            '2026-12-05T09:00:00Z',
          ],
        );
        await repDb.execute(
          'INSERT INTO plans (id, name, description, amount) VALUES (?, ?, ?, ?)',
          ['1', 'Fiber 1500', '1500 plan', 1500.0],
        );

        await seedOperationalRows('JO-TECH-A', 'att-1');
        await storage.write(AppConstants.keyLastSyncedUserEmail, techAEmail);

        await PowerSyncService.instance.disconnectAndClear(storage: storage);

        expect(await countTable('job_orders'), 0);
        expect(await countTable('service_orders'), 0);
        expect(await countTable('lcp_nap_locations'), 0);
        expect(await countTable('ps_crud'), 0);
        expect(await countTable('pending_attachments'), 0);
        expect(await countTable('sync_conflicts'), 0);
        expect(await countTable('local_id_map'), 0);
        expect(await countTable('sync_error_logs'), 0);
        expect(await countTable('work_timing_history'), 1);
        expect(await countTable('plans'), 1);
        expect(await storage.read(AppConstants.keyLastSyncedUserEmail), isNull);

        // Login as Tech A, populate local rows, then switch to Guest via login() -> must wipe Tech A rows before setting Guest.
        expect(
          await authSignals.login(username: 'tech_a', password: 'pw'),
          isTrue,
        );
        expect(
          await storage.read(AppConstants.keyLastSyncedUserEmail),
          techAEmail,
        );
        await seedOperationalRows('JO-LEFTOVER-A', 'att-2');

        activeUsername = 'guest';
        activeEmail = guestEmail;
        expect(
          await authSignals.login(username: 'guest', password: 'pw'),
          isTrue,
        );
        expect(await countTable('job_orders'), 0);
        expect(await countTable('pending_attachments'), 0);
        expect(
          await storage.read(AppConstants.keyLastSyncedUserEmail),
          guestEmail,
        );

        // Same-user 401 reauthenticate() must keep offline edits and ps_crud intact.
        await repDb.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          ['502', 'JO-GUEST-OFFLINE', 'Guest Offline', '2 Ave', 'Completed', guestEmail],
        );
        expect(await countTable('ps_crud'), greaterThanOrEqualTo(1));
        expect(
          await authSignals.reauthenticate(username: 'guest', password: 'pw'),
          isTrue,
        );
        expect(await countTable('job_orders'), 1);
        expect(await countTable('ps_crud'), greaterThanOrEqualTo(1));

        /*
        // Explicit logout() must await DB wipe before completing.
        await authSignals.logout();
        expect(authSignals.currentUser.value, isNull);
        expect(await countTable('job_orders'), 0);
        expect(await countTable('ps_crud'), 0);
        expect(await storage.read(AppConstants.keyLastSyncedUserEmail), isNull);
        */
        // Gene - Dec, 13, 2026: block logout while ps_crud has pending offline rows, then allow logout once drained
        expect(await authSignals.logout(), isFalse);
        expect(authSignals.currentUser.value?.email, guestEmail);
        expect(await countTable('job_orders'), 1);
        expect(await countTable('ps_crud'), greaterThanOrEqualTo(1));

        await repDb.execute('DELETE FROM ps_crud');
        expect(await authSignals.logout(), isTrue);
        expect(authSignals.currentUser.value, isNull);
        expect(await countTable('job_orders'), 0);
        expect(await countTable('ps_crud'), 0);
        expect(await storage.read(AppConstants.keyLastSyncedUserEmail), isNull);

        // Mismatched restoreSession() owner must clear old DB rows before restoring Guest.
        await seedOperationalRows('JO-STALE-A', 'att-3');
        await storage.write(AppConstants.keyLastSyncedUserEmail, techAEmail);
        await storage.saveUserSession(jsonEncode({
          'id': 24,
          'username': 'guest',
          'fname': 'Guest',
          'lname': 'Test',
          'email': guestEmail,
          'active': true,
        }));
        await storage.write(AppConstants.keyPowerSyncGatewayToken, 'gw-guest');

        await authSignals.restoreSession();
        expect(authSignals.currentUser.value?.email, guestEmail);
        expect(await countTable('job_orders'), 0);
        expect(
          await storage.read(AppConstants.keyLastSyncedUserEmail),
          guestEmail,
        );

        // Clean disconnect so any reconnect call above finishes/stops before DB close.
        await PowerSyncService.instance.disconnect();
      } finally {
        ApiClient.instance.dio.httpClientAdapter = prevAdapter;
        ApiClient.blockNetworkForTesting = prevBlock;
      }
    });

    test('5. Replicated fetchRemote skips REST calls for Jobs, Repairs, and Plant',
        () async {
      final repDb = await openReplicatedDb();
      final appDb = AppDatabase(repDb);
      PowerSyncService.instance.attachForTesting(
        repDb,
        connector: SwitchFiberBackendConnector(endpoint: '', gatewayUrl: ''),
        replicatedMode: true,
      );

      final jobsSignals = JobsSignals(
        JobRepository(
          appDb.jobOrdersDao,
          api: _ThrowingJobsApi(),
          isReplicatedMode: () => true,
        ),
      );
      final soSignals = ServiceOrdersSignals(
        dao: appDb.serviceOrdersDao,
        api: _ThrowingServiceApi(),
        isReplicatedMode: () => true,
      );
      final lcpSignals = LcpNapSignals(
        LcpNapRepository(
          appDb.lcpNapLocationsDao,
          null,
          () => true,
        ),
      );

      try {
        await jobsSignals.fetchRemote(initial: true);
        await jobsSignals.fetchRemote(initial: false);
        await soSignals.fetchRemote(technicianEmail: guestEmail, initial: true);
        await soSignals.fetchRemote(technicianEmail: guestEmail);
        await lcpSignals.fetchRemote(initial: true);
        await lcpSignals.fetchRemote(initial: false);
      } finally {
        await jobsSignals.dispose();
        soSignals.dispose();
        await lcpSignals.dispose();
        await PowerSyncService.instance.resetForTesting(closeDb: false);
        await appDb.close();
      }
    });

    testWidgets(
        '6. SettingsScreen renders sanitized Sync Diagnostic cleanly at 200% text scale',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late JobsSignals jobsSignals;
      late ServiceOrdersSignals soSignals;
      late LcpNapSignals lcpSignals;

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: SwitchFiberBackendConnector(endpoint: '', gatewayUrl: ''),
          replicatedMode: true,
        );
        PowerSyncService.instance.statusOverrideForTesting =
            repDb.currentStatus.copyWith(
          downloadError: const SocketException(
            'Failed host lookup: sync.example.com',
          ),
        );

        jobsSignals = JobsSignals(
          JobRepository(
            appDb.jobOrdersDao,
            api: _ThrowingJobsApi(),
            isReplicatedMode: () => true,
          ),
        );
        soSignals = ServiceOrdersSignals(
          dao: appDb.serviceOrdersDao,
          api: _ThrowingServiceApi(),
          isReplicatedMode: () => true,
        );
        lcpSignals = LcpNapSignals(
          LcpNapRepository(
            appDb.lcpNapLocationsDao,
            null,
            () => true,
          ),
        );
      });

      AuthSignals.instance.currentUser.value = UserModel(
        id: 24,
        username: 'guest',
        fname: 'Guest',
        lname: 'Test',
        email: guestEmail,
        accessLevelId: 11,
        active: true,
      );

      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1.0;

      try {
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: SettingsScreen(
                authSignals: AuthSignals.instance,
                jobsSignals: jobsSignals,
                serviceOrdersSignals: soSignals,
                lcpNapSignals: lcpSignals,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Sync Diagnostic'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Connecting to PowerSync…'), findsOneWidget);
        expect(find.text('Sync Diagnostic'), findsOneWidget);
        expect(find.text('Cannot reach sync server'), findsOneWidget);
        expect(find.textContaining('sync.example.com'), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          soSignals.dispose();
          await lcpSignals.dispose();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await PowerSyncService.instance.resetForTesting(closeDb: false);
          await appDb.close();
        });
      }
    });

    test(
        '7. getCredentialsCached invalidates stale RAM credentials when switching accounts',
        () async {
      final futureExp = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 1))
          .toIso8601String();
      final storage = SecureStorageService.instance;
      final connector = SwitchFiberBackendConnector(
        storage: storage,
        endpoint: syncUrl,
        gatewayClient: PowerSyncGatewayClient(
          baseUrl: gatewayUrl,
          dio: Dio()
            ..httpClientAdapter = _StubAdapter(
              (_) async => _jsonBody({'error': 'unexpected network call'},
                  statusCode: 500),
            ),
        ),
      );

      AuthSignals.instance.currentUser.value = UserModel(
        id: 10,
        username: 'tech_a',
        fname: 'Tech',
        lname: 'A',
        email: techAEmail,
        accessLevelId: 11,
        active: true,
      );
      await storage.write(AppConstants.keyPowerSyncToken, 'token-a');
      await storage.write(AppConstants.keyPowerSyncTokenExpiresAt, futureExp);
      await storage.write(AppConstants.keyPowerSyncUserId, techAEmail);
      await storage.write(AppConstants.keyPowerSyncEndpoint, syncUrl);

      final credsA = await connector.getCredentialsCached();
      expect(credsA?.userId, techAEmail);
      expect(credsA?.token, 'token-a');

      // Switch active user + storage to Guest WITHOUT manually calling invalidateCredentials().
      AuthSignals.instance.currentUser.value = UserModel(
        id: 24,
        username: 'guest',
        fname: 'Guest',
        lname: 'Test',
        email: guestEmail,
        accessLevelId: 11,
        active: true,
      );
      await storage.write(AppConstants.keyPowerSyncToken, 'token-b');
      await storage.write(AppConstants.keyPowerSyncTokenExpiresAt, futureExp);
      await storage.write(AppConstants.keyPowerSyncUserId, guestEmail);
      await storage.write(AppConstants.keyPowerSyncEndpoint, syncUrl);

      final credsB = await connector.getCredentialsCached();
      expect(credsB?.userId, guestEmail);
      expect(credsB?.token, 'token-b');

      // Simulate logout -> unauthenticated state never returns cached credentials.
      AuthSignals.instance.currentUser.value = null;
      await storage.clearCredentials();
      expect(await connector.getCredentialsCached(), isNull);
    });

    test(
        '8. stale in-flight refreshProfile cannot overwrite a newly switched account',
        () async {
      final storage = SecureStorageService.instance;
      final prevAdapter = ApiClient.instance.dio.httpClientAdapter;
      final prevBlock = ApiClient.blockNetworkForTesting;
      final profileCompleter = Completer<ResponseBody>();

      try {
        ApiClient.blockNetworkForTesting = false;
        ApiClient.instance.dio.httpClientAdapter = _StubAdapter((req) async {
          if (req.uri.path.endsWith('/Users/10')) {
            return profileCompleter.future;
          }
          if (req.uri.path.endsWith('/Users/login')) {
            return _jsonBody({
              'token': 'legacy-guest',
              'user': {
                'id': 24,
                'username': 'guest',
                'fname': 'Guest',
                'lname': 'Test',
                'email': guestEmail,
                'active': true,
              },
            });
          }
          return _jsonBody({});
        });

        final gwClient = PowerSyncGatewayClient(
          baseUrl: gatewayUrl,
          dio: Dio()
            ..httpClientAdapter = _StubAdapter((_) async {
              return _jsonBody({
                'id': 24,
                'username': 'guest',
                'firstName': 'Guest',
                'lastName': 'Test',
                'email': guestEmail,
                'token': 'gw-guest',
                'powersync': {
                  'token': 'ps-guest',
                  'userId': guestEmail,
                  'endpoint': syncUrl,
                },
              });
            }),
        );

        final authSignals = AuthSignals.forTesting(
          authService: AuthService(gatewayClient: gwClient),
          storage: storage,
          powerSync: PowerSyncService.instance,
        );

        authSignals.currentUser.value = UserModel(
          id: 10,
          username: 'tech_a',
          fname: 'Tech',
          lname: 'A',
          email: techAEmail,
          accessLevelId: 11,
          active: true,
        );

        // Start refreshProfile for Tech A (stays in-flight on /Users/10).
        final staleRefresh = authSignals.refreshProfile();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // User signs out and switches to Guest before Tech A's GET /Users/10 finishes.
        await authSignals.logout();
        final ok = await authSignals.login(username: 'guest', password: 'pw');
        expect(ok, isTrue);
        expect(authSignals.currentUser.value?.id, 24);
        expect(authSignals.currentUser.value?.email, guestEmail);

        // Complete the stale Tech A profile response now.
        profileCompleter.complete(
          _jsonBody({
            'id': 10,
            'username': 'tech_a',
            'fname': 'Tech',
            'lname': 'A',
            'email': techAEmail,
            'active': true,
          }),
        );
        await staleRefresh;

        expect(authSignals.currentUser.value?.id, 24);
        expect(authSignals.currentUser.value?.email, guestEmail);

        final storedSessionJson = await storage.getUserSession();
        expect(storedSessionJson, isNotNull);
        final storedUser = UserModel.fromRawJson(storedSessionJson!);
        expect(storedUser.id, 24);
        expect(storedUser.email, guestEmail);
      } finally {
        if (!profileCompleter.isCompleted) {
          profileCompleter.complete(_jsonBody({}));
        }
        ApiClient.instance.dio.httpClientAdapter = prevAdapter;
        ApiClient.blockNetworkForTesting = prevBlock;
      }
    });
  });
}
