// Gene - Dec, 13, 2026: Regression tests covering JO report port locking, post-save job list visibility, and Finish-before-Complete workflow.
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
// Gene - Dec, 13, 2026: import WorkClock v2 constants for JO-41 running clock seed
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/port_availability_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/data_url.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/models/lcp_nap_model.dart';
import 'package:swithfiber_tech_ps/features/reports/screens/create_report_screen.dart';
import 'package:swithfiber_tech_ps/features/reports/signals/report_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';

class _CapturedGatewayRequest {
  final String method;
  final Uri uri;

  const _CapturedGatewayRequest({
    required this.method,
    required this.uri,
  });
}

class _MockPortGatewayAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedGatewayRequest req) handler;

  _MockPortGatewayAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(
      _CapturedGatewayRequest(
        method: options.method.toUpperCase(),
        uri: options.uri,
      ),
    );
  }

  @override
  void close({bool force = false}) {}
}

class _SilentJobOrdersApi extends JobOrdersApi {
  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) async =>
      [];

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusDate({
    String? status,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async =>
      [];

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async => null;

  @override
  Future<void> update(int id, Map<String, dynamic> body) async {}

  /*
  @override
  Future<void> createTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    DateTime? endTime,
    String? idempotencyKey,
  }) async {}

  @override
  Future<void> updateTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    required DateTime endTime,
    String? idempotencyKey,
  }) async {}
  */
  // Gene - Dec, 13, 2026: legacy timing overrides removed after Work Clocks v2 migration
}

final _pngSignature = DataUrl.encode(
  Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
    0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
    0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ]),
  mimeType: 'image/png',
);

ResponseBody _jsonBody(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  var dbSeq = 0;

  setUp(() {
    ApiClient.blockNetworkForTesting = true;
    tempDir = Directory.systemTemp.createTempSync('sf_obs_test_');
    FlutterSecureStorage.setMockInitialValues({
      AppConstants.keyPowerSyncGatewayToken: 'test-gw-token',
    });
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
    DraftStorageService.instance.resetForTesting(baseDir: tempDir);
  });

  tearDown(() {
    ApiClient.blockNetworkForTesting = false;
    PhotoStorageService.instance.setDirectoryForTesting(null);
    DraftStorageService.instance.resetForTesting();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<AppDatabase> openDb({bool replicated = false}) async {
    final psDb = Zone.root.run(
      () => PowerSyncDatabase(
        schema: activePowerSyncSchema(replicated: replicated),
        path: p.join(tempDir.path, 'obs_${++dbSeq}.db'),
      ),
    );
    await psDb.initialize();
    return AppDatabase(psDb);
  }

  Future<void> seedCatalog(AppDatabase db) async {
    await db.lookupsDao.replaceAllLookups({
      'plans': [
        {'id': 1, 'name': 'SwitchLite - P699', 'amount': 699},
      ],
      'lcp': [
        {'id': 14, 'name': 'LCP 014'},
        {'id': 15, 'name': 'LCP 015'},
      ],
      'nap': [
        {'id': 4, 'name': 'NAP 004'},
        {'id': 5, 'name': 'NAP 005'},
      ],
      'ports': [
        for (var i = 1; i <= 16; i++)
          {'id': i, 'name': 'PORT ${i.toString().padLeft(3, '0')}'},
      ],
      'used_ports': const [],
    });
    await db.lcpNapLocationsDao.insertAllLocations([
      LcpNapDto(
        id: 400,
        lcpNap: 'LCP 014 NAP 004',
        lcp: 'LCP 014',
        nap: 'NAP 004',
        portTotal: 8,
      ),
    ]);
  }

  // Gene - Dec, 14, 2026: poll real DB/file work until ready instead of short fixed sleeps
  Future<void> waitForReal(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 6),
    Duration pollInterval = const Duration(milliseconds: 25),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(pollInterval);
    }
    expect(condition(), isTrue,
        reason: 'waitForReal timed out after ${timeout.inMilliseconds}ms');
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 8),
    Duration pollInterval = const Duration(milliseconds: 25),
    Duration pumpStep = Duration.zero,
  }) async {
    final deadline = DateTime.now().add(timeout);
    await tester.pump();
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await tester.runAsync(() => Future<void>.delayed(pollInterval));
      await tester.pump(pumpStep);
    }
    expect(condition(), isTrue,
        reason: 'pumpUntil timed out after ${timeout.inMilliseconds}ms');
  }

  group('Observation 1: Ports used in saved JO/SO reports stay disabled', () {
    test(
        'PortAvailabilityService merges saved job_orders & service_orders into both offline and live gateway checks while ignoring cancelled/other LCP',
        () async {
      final db = await openDb();
      try {
        await seedCatalog(db);
        await db.jobOrdersDao.insertAllJobs([
          JobOrderDto(
            id: 1,
            ticketNumber: 'JO-1',
            customerName: 'Subscriber One',
            address: '10 Fiber Rd',
            status: 'Scheduled',
            onsiteStatus: 'Done',
            lcp: 'LCP 014',
            nap: 'NAP 004',
            port: 'PORT 003',
            assignedEmail: 'tech@example.com',
          ),
          JobOrderDto(
            id: 2,
            ticketNumber: 'JO-2',
            customerName: 'Subscriber Two',
            address: '11 Fiber Rd',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            lcp: 'LCP 014',
            nap: 'NAP 004',
            assignedEmail: 'tech@example.com',
          ),
          JobOrderDto(
            id: 3,
            ticketNumber: 'JO-3',
            customerName: 'Cancelled Sub',
            address: '12 Fiber Rd',
            status: 'Cancelled',
            lcp: 'LCP 014',
            nap: 'NAP 004',
            port: 'PORT 004',
            assignedEmail: 'tech@example.com',
          ),
          JobOrderDto(
            id: 4,
            ticketNumber: 'JO-4',
            customerName: 'Other LCP Sub',
            address: '13 Fiber Rd',
            status: 'Completed',
            lcp: 'LCP 015',
            nap: 'NAP 004',
            port: 'PORT 005',
            assignedEmail: 'tech@example.com',
          ),
        ]);
        await db.serviceOrdersDao.insertOrUpdateOrder(
          const ServiceOrderDto(
            id: 9,
            accountNumber: 'ACC-9',
            fullName: 'Relocated Sub',
            contactNumber: '09170000009',
            emailAddress: 'sub9@example.com',
            address: '14 Fiber Rd',
            concern: 'Relocation',
            supportStatus: 'Resolved',
            visitStatus: 'Done',
            newLCP: 'LCP 014',
            newNAP: 'NAP 004',
            newPORT: 'PORT 006',
          ),
        );

        // Offline check for JO #2 sees PORT 003 (JO #1) & PORT 006 (SO #9) disabled.
        final offlineService = PortAvailabilityService.custom(
          database: db,
          gatewayClient: PowerSyncGatewayClient(baseUrl: ''),
          isOnline: () => false,
        );
        final offlineBox = await offlineService.getPortsForBox(
          lcp: 'LCP 014',
          nap: 'NAP 004',
          excludeJobOrderId: 2,
        );
        expect(offlineBox, isNotNull);
        expect(offlineBox!.portTotal, 8);
        expect(offlineBox.usedCount, 2);
        expect(offlineBox.availableCount, 6);
        expect(offlineBox.isPortDisabled('PORT 003'), isTrue);
        expect(offlineBox.findPort('PORT 003')?.billingStatus,
            'Assigned in Job Order');
        expect(offlineBox.isPortDisabled('PORT 006'), isTrue);
        expect(offlineBox.findPort('PORT 006')?.billingStatus,
            'Assigned in Service Order');
        expect(offlineBox.isPortDisabled('PORT 004'), isFalse);
        expect(offlineBox.isPortDisabled('PORT 005'), isFalse);

        // Editing JO #1 itself excludes JO #1's local claim (while billing used_ports still never self-excludes).
        final selfBox = await offlineService.getPortsForBox(
          lcp: 'LCP 014',
          nap: 'NAP 004',
          excludeJobOrderId: 1,
        );
        expect(selfBox!.isPortDisabled('PORT 003'), isFalse);
        expect(selfBox.isPortDisabled('PORT 006'), isTrue);

        // Online check even when live gateway says all billing ports are free must STILL disable PORT 003 & PORT 006.
        final adapter = _MockPortGatewayAdapter((req) async {
          if (req.uri.path.endsWith('/api/ports/check')) {
            return _jsonBody({
              'lcp': 'LCP 014',
              'nap': 'NAP 004',
              'port': req.uri.queryParameters['port'] ?? 'PORT 003',
              'lcpNap': 'LCP 014 NAP 004',
              'lcpNapPort':
                  'LCP 014 NAP 004 ${req.uri.queryParameters['port'] ?? 'PORT 003'}',
              'isUsed': false,
              'isAvailable': true,
              'disabled': false,
            });
          }
          return _jsonBody({
            'lcp': 'LCP 014',
            'nap': 'NAP 004',
            'lcpNap': 'LCP 014 NAP 004',
            'boxPortTotal': 8,
            'portTotal': 8,
            'usedCount': 0,
            'availableCount': 8,
            'isFull': false,
            'ports': [
              for (var i = 1; i <= 8; i++)
                {
                  'port': 'PORT ${i.toString().padLeft(3, '0')}',
                  'lcpNapPort':
                      'LCP 014 NAP 004 PORT ${i.toString().padLeft(3, '0')}',
                  'isUsed': false,
                  'isAvailable': true,
                  'disabled': false,
                },
            ],
          });
        });
        final gateway = PowerSyncGatewayClient(
          baseUrl: 'https://gw.example.com',
          dio: Dio(BaseOptions(baseUrl: 'https://gw.example.com'))
            ..httpClientAdapter = adapter,
        );
        final onlineService = PortAvailabilityService.custom(
          database: db,
          gatewayClient: gateway,
          storage: SecureStorageService.instance,
          isOnline: () => true,
        );

        final liveBox = await onlineService.getPortsForBox(
          lcp: 'LCP 014',
          nap: 'NAP 004',
          excludeJobOrderId: 2,
        );
        expect(liveBox!.fromLiveGateway, isTrue);
        expect(liveBox.isPortDisabled('PORT 003'), isTrue);
        expect(liveBox.isPortDisabled('PORT 006'), isTrue);
        expect(liveBox.availableCount, 6);

        final preSubmitCheck = await onlineService.checkPortAvailable(
          lcp: 'LCP 014',
          nap: 'NAP 004',
          port: 'PORT 003',
          excludeJobOrderId: 2,
        );
        expect(preSubmitCheck!.disabled, isTrue);
        expect(preSubmitCheck.isUsed, isTrue);
      } finally {
        await db.close();
      }
    });

    testWidgets(
        'CreateReportScreen clears defaulted PORT 001 when used by earlier JO report and disables it in PortTileGrid',
        (tester) async {
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(402 * 2.0, 900 * 2.0);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late JobsSignals jobsSignals;
      late PortAvailabilityService portService;

      await tester.runAsync(() async {
        db = await openDb();
        await seedCatalog(db);
        await db.jobOrdersDao.insertAllJobs([
          JobOrderDto(
            id: 11,
            ticketNumber: 'JO-11',
            customerName: 'First Sub',
            address: '10 Fiber Rd',
            status: 'Scheduled',
            onsiteStatus: 'Done',
            lcp: 'LCP 014',
            nap: 'NAP 004',
            port: 'PORT 001',
            modemRouterSN: 'SN-11',
            assignedEmail: 'tech@example.com',
          ),
          JobOrderDto(
            id: 12,
            ticketNumber: 'JO-12',
            customerName: 'Second Sub',
            address: '11 Fiber Rd',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            lcp: 'LCP 014',
            nap: 'NAP 004',
            startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
            assignedEmail: 'tech@example.com',
          ),
        ]);
        portService = PortAvailabilityService.custom(
          database: db,
          gatewayClient: PowerSyncGatewayClient(baseUrl: ''),
          isOnline: () => false,
        );
        jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao));
        /*
        await Future<void>.delayed(const Duration(milliseconds: 100));
        */
        // Gene - Dec, 14, 2026: wait for initial DB snapshot instead of a fixed 100ms delay
        await waitForReal(() => jobsSignals.allJobs.value.any((j) => j.id == 12));
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          await db.close();
        });
      });

      final jo12 = jobsSignals.allJobs.value.firstWhere((j) => j.id == 12);
      final rep = ReportSignals()
        ..setJobOrder(jo12)
        ..routerSerial.value = 'SN-12'
        ..setSignature(_pngSignature);

      // Gene - Dec, 18, 2026: NAP port stays blank on open (no PORT 001 default); used port 01 still shows disabled.
      expect(rep.napPort.value, '');

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: CreateReportScreen(
            jobsSignals: jobsSignals,
            reportSignals: rep,
            portAvailabilityService: portService,
            pickImage: (_) async => null,
          ),
        ),
      );
      /*
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      */
      // Gene - Dec, 14, 2026: wait for async port availability check to clear PORT 001
      await pumpUntil(
        tester,
        () =>
            rep.napPort.value.isEmpty &&
            find.text('7 of 8 ports available').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      // Auto-cleared default because JO-11 already used LCP 014 + NAP 004 + PORT 001.
      expect(rep.napPort.value, '');
      expect(find.text('7 of 8 ports available'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('nap_port_toggle')));
      await tester.tap(find.byKey(const ValueKey('nap_port_toggle')));
      await tester.pumpAndSettle();

      expect(find.text('In Use'), findsOneWidget);
      await tester.tap(find.text('01'));
      await tester.pump();
      expect(rep.napPort.value, '',
          reason: 'Disabled occupied tile 01 must not be selectable');

      await tester.tap(find.text('02'));
      await tester.pump();
      expect(rep.napPort.value, 'PORT 002');
    });
  });

  group('Observation 2: Job list stays visible immediately after Save Report', () {
    testWidgets(
        'saving completion report pops cleanly without Leave draft dialog and keeps job visible in replicated mode on compact phone',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late JobsSignals jobsSignals;

      await tester.runAsync(() async {
        db = await openDb(replicated: true);
        await seedCatalog(db);
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 21,
            ticketNumber: 'JO-21',
            customerName: 'Visible After Save',
            address: '21 Fiber Rd',
            barangay: 'San Roque',
            city: 'Binangonan',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            lcp: 'LCP 014',
            nap: 'NAP 004',
            port: 'PORT 002',
            startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
            assignedEmail: 'tech@example.com',
          ),
          synced: true,
        );
        final repo = JobRepository(
          db.jobOrdersDao,
          api: _SilentJobOrdersApi(),
          pendingAttachments: db.pendingAttachmentsDao,
          runInTransaction: db.writeTransaction,
          isReplicatedMode: () => true,
        );
        jobsSignals = JobsSignals(
          repo,
          isReplicatedMode: () => true,
        )..setTechnicianEmail('tech@example.com');
        /*
        await Future<void>.delayed(const Duration(milliseconds: 120));
        */
        // Gene - Dec, 14, 2026: wait for initial replicated job snapshot before pumping UI
        await waitForReal(() => jobsSignals.allJobs.value.any((j) => j.id == 21));
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          await db.close();
        });
      });

      final portService = PortAvailabilityService.custom(
        database: db,
        gatewayClient: PowerSyncGatewayClient(baseUrl: ''),
        isOnline: () => false,
      );

      // Gene - Dec, 14, 2026: track onReportSubmitted callback so save test waits reliably
      var reportSubmitted = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (ctx) => JobOrdersScreen(
              jobsSignals: jobsSignals,
              onSelectJobForReport: (job) {
                /*
                final rep = ReportSignals()
                  ..setJobOrder(job)
                  ..routerSerial.value = 'HWTC21'
                  ..setSignature(_pngSignature);
                */
                // Gene - Dec, 15, 2026: attach 4 required photos (including Port Label) so Save report completes
                final rep = ReportSignals()
                  ..setJobOrder(job)
                  ..routerModel.value = 'Huawei 5v5'
                  ..routerSerial.value = 'HWTC21'
                  ..setPhoto(JobPhoto.setup, _pngSignature)
                  ..setPhoto(JobPhoto.boxReading, _pngSignature)
                  ..setPhoto(JobPhoto.routerReading, _pngSignature)
                  ..setPhoto(JobPhoto.portLabel, _pngSignature)
                  ..setSignature(_pngSignature);
                Navigator.of(ctx).push(
                  MaterialPageRoute(
                    builder: (_) => CreateReportScreen(
                      jobsSignals: jobsSignals,
                      reportSignals: rep,
                      portAvailabilityService: portService,
                      pickImage: (_) async => null,
                      /*
                      onReportSubmitted: () => Navigator.of(ctx).maybePop(),
                      */
                      // Gene - Dec, 14, 2026: mark reportSubmitted before popping route
                      onReportSubmitted: () {
                        reportSubmitted = true;
                        Navigator.of(ctx).maybePop();
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('job_row_21')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('job_report_shortcut_21')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CreateReportScreen), findsOneWidget);

      // Edit serial via TextField so _hasUnsavedChanges becomes true.
      final serialField = find.widgetWithText(TextFormField, 'HWTC21');
      await tester.enterText(serialField, 'HWTC21-UPDATED');
      await tester.pump();

      await tester.tap(find.text('Save report'));
      /*
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        if (find.byType(CreateReportScreen).evaluate().isEmpty) break;
      }
      */
      // Gene - Dec, 14, 2026: wait for Save report callback to fire before settling the pop transition
      await pumpUntil(tester, () => reportSubmitted);
      await tester.pumpAndSettle();

      // Returned cleanly to JobOrdersScreen without "Leave report?" prompt, and JO-21 stays visible.
      expect(find.text('Leave report?'), findsNothing);
      expect(find.byType(CreateReportScreen), findsNothing);
      expect(find.byKey(const ValueKey('job_row_21')), findsOneWidget);
      expect(find.text('Visible After Save'), findsOneWidget);

      final updated = jobsSignals.allJobs.value.firstWhere((j) => j.id == 21);
      expect(updated.onsiteStatus, 'Done');
      expect(updated.modemRouterSN, 'HWTC21-UPDATED');
      expect(updated.hasCompletedReport, isTrue);
      // Not finished yet -> Complete button stays hidden until Finish.
      expect(find.byKey(const ValueKey('job_complete_button_21')), findsNothing);
    });
  });

  group('Observation 3: Complete button appears only after Save report and Finish',
      () {
    test('hasCompletedReport and isReadyToComplete handle replicated rows without local signature column',
        () {
      /*
      final replicatedReportedInProgress = JobOrderDto(
        id: 30,
        ticketNumber: 'JO-30',
        customerName: 'Tech Test',
        address: '30 Fiber Rd',
        status: 'Scheduled',
        onsiteStatus: 'Done',
        modemRouterSN: 'ONT-30',
        startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
      );
      expect(replicatedReportedInProgress.hasCompletedReport, isTrue);
      expect(replicatedReportedInProgress.isReadyToComplete, isFalse);

      final replicatedFinished = JobOrderDto(
        id: 30,
        ticketNumber: 'JO-30',
        customerName: 'Tech Test',
        address: '30 Fiber Rd',
        status: 'Scheduled',
        onsiteStatus: 'Done',
        modemRouterSN: 'ONT-30',
        startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
        endTimeStamp: DateTime.utc(2026, 12, 13, 8, 30),
      );
      expect(replicatedFinished.isReadyToComplete, isTrue);

      final serialOnlyScheduled = JobOrderDto(
        id: 31,
        ticketNumber: 'JO-31',
        customerName: 'Unreported',
        address: '31 Fiber Rd',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        modemRouterSN: 'ONT-31',
        startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
        endTimeStamp: DateTime.utc(2026, 12, 13, 8, 30),
      );
      */
      // Gene - Dec, 14, 2026: include required plant and router model on replicated test DTOs
      final replicatedReportedInProgress = JobOrderDto(
        id: 30,
        ticketNumber: 'JO-30',
        customerName: 'Tech Test',
        address: '30 Fiber Rd',
        status: 'Scheduled',
        onsiteStatus: 'Done',
        lcp: 'LCP 001',
        nap: 'NAP 001',
        port: 'PORT 001',
        vlan: 'VLAN 100',
        connectionType: 'PPPoE',
        routerModel: 'Huawei 5v5',
        modemRouterSN: 'ONT-30',
        startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
      );
      expect(replicatedReportedInProgress.hasCompletedReport, isTrue);
      expect(replicatedReportedInProgress.isReadyToComplete, isFalse);

      final replicatedFinished = JobOrderDto(
        id: 30,
        ticketNumber: 'JO-30',
        customerName: 'Tech Test',
        address: '30 Fiber Rd',
        status: 'Scheduled',
        onsiteStatus: 'Done',
        lcp: 'LCP 001',
        nap: 'NAP 001',
        port: 'PORT 001',
        vlan: 'VLAN 100',
        connectionType: 'PPPoE',
        routerModel: 'Huawei 5v5',
        modemRouterSN: 'ONT-30',
        startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
        endTimeStamp: DateTime.utc(2026, 12, 13, 8, 30),
      );
      expect(replicatedFinished.isReadyToComplete, isTrue);

      final serialOnlyScheduled = JobOrderDto(
        id: 31,
        ticketNumber: 'JO-31',
        customerName: 'Unreported',
        address: '31 Fiber Rd',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        lcp: 'LCP 001',
        nap: 'NAP 001',
        port: 'PORT 001',
        vlan: 'VLAN 100',
        connectionType: 'PPPoE',
        routerModel: 'Huawei 5v5',
        modemRouterSN: 'ONT-31',
        startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
        endTimeStamp: DateTime.utc(2026, 12, 13, 8, 30),
      );
      expect(serialOnlyScheduled.hasCompletedReport, isFalse);
      expect(serialOnlyScheduled.isReadyToComplete, isFalse);
    });

    testWidgets(
        'Save report -> Finish unlocks Complete on list card & Completed in StatusChangeSheet -> completing hides JO into History',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(420, 960);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late JobsSignals jobsSignals;

      await tester.runAsync(() async {
        db = await openDb();
        /*
        await db.jobOrdersDao.insertAllJobs([
          JobOrderDto(
            id: 41,
            ticketNumber: 'JO-41',
            customerName: 'List Complete Flow',
            address: '41 Fiber St',
            barangay: 'San Roque',
            city: 'Binangonan',
            status: 'Scheduled',
            onsiteStatus: 'Done',
            modemRouterSN: 'HWTC41',
            clientSignature: _pngSignature,
            startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
            assignedEmail: 'tech@example.com',
          ),
          JobOrderDto(
            id: 42,
            ticketNumber: 'JO-42',
            customerName: 'Status Sheet Flow',
            address: '42 Fiber St',
            barangay: 'San Roque',
            city: 'Binangonan',
            status: 'Scheduled',
            onsiteStatus: 'Done',
            modemRouterSN: 'HWTC42',
            clientSignature: _pngSignature,
            startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
            endTimeStamp: DateTime.utc(2026, 12, 13, 9, 0),
            assignedEmail: 'tech@example.com',
          ),
        ]);
        */
        // Gene - Dec, 14, 2026: include required plant and router model on JO-41 and JO-42
        await db.jobOrdersDao.insertAllJobs([
          JobOrderDto(
            id: 41,
            ticketNumber: 'JO-41',
            customerName: 'List Complete Flow',
            address: '41 Fiber St',
            barangay: 'San Roque',
            city: 'Binangonan',
            status: 'Scheduled',
            onsiteStatus: 'Done',
            lcp: 'LCP 001',
            nap: 'NAP 001',
            port: 'PORT 001',
            vlan: 'VLAN 100',
            connectionType: 'PPPoE',
            routerModel: 'Huawei 5v5',
            modemRouterSN: 'HWTC41',
            clientSignature: _pngSignature,
            startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
            assignedEmail: 'tech@example.com',
          ),
          JobOrderDto(
            id: 42,
            ticketNumber: 'JO-42',
            customerName: 'Status Sheet Flow',
            address: '42 Fiber St',
            barangay: 'San Roque',
            city: 'Binangonan',
            status: 'Scheduled',
            onsiteStatus: 'Done',
            lcp: 'LCP 001',
            nap: 'NAP 001',
            port: 'PORT 001',
            vlan: 'VLAN 100',
            connectionType: 'PPPoE',
            routerModel: 'Huawei 5v5',
            modemRouterSN: 'HWTC42',
            clientSignature: _pngSignature,
            startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
            endTimeStamp: DateTime.utc(2026, 12, 13, 9, 0),
            assignedEmail: 'tech@example.com',
          ),
        ]);
        // Gene - Dec, 13, 2026: seed active v2 clock row for JO-41 so Finish stops the v2 session without mutating job_orders
        await db.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.jobOrder,
          entityId: 41,
          userId: 0,
        );
        jobsSignals = JobsSignals(
          JobRepository(
            db.jobOrdersDao,
            api: _SilentJobOrdersApi(),
            timingHistory: db.workTimingHistoryDao,
          ),
        )..setTechnicianEmail('tech@example.com');
        /*
        await Future<void>.delayed(const Duration(milliseconds: 120));
        */
        // Gene - Dec, 14, 2026: wait for JO-41, JO-42, and active clock overlay before pumping UI
        await waitForReal(
          () =>
              jobsSignals.allJobs.value.any((j) => j.id == 41) &&
              jobsSignals.allJobs.value.any((j) => j.id == 42) &&
              jobsSignals.activeStartedJob.value?.id == 41,
        );
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(jobsSignals: jobsSignals),
        ),
      );
      await tester.pumpAndSettle();

      // JO-41 has saved report but timer is STILL running -> no Complete button on list yet;
      // JO-42 has BOTH saved report AND Finish -> Complete button shows on card!
      expect(find.byKey(const ValueKey('job_complete_button_41')), findsNothing);
      expect(find.byKey(const ValueKey('job_complete_button_42')), findsOneWidget);
      expect(find.text('READY TO COMPLETE'), findsOneWidget);

      // Finish JO-41 on the list -> Complete button appears right on JO-41's card!
      final finish41 = find.byKey(const ValueKey('job_finish_button_41'));
      await tester.ensureVisible(finish41);
      await tester.pumpAndSettle();
      await tester.tap(finish41);
      await tester.pump();
      /*
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        if (!jobsSignals.busyTimingJobIds.value.contains(41) &&
            jobsSignals.activeStartedJob.value == null) {
          break;
        }
      }
      */
      // Gene - Dec, 14, 2026: wait for Finish clock stop and ready-to-complete overlay
      await pumpUntil(
        tester,
        () =>
            !jobsSignals.busyTimingJobIds.value.contains(41) &&
            jobsSignals.workClocks.busyKeys.value.isEmpty &&
            jobsSignals.activeStartedJob.value == null &&
            jobsSignals.allJobs.value
                .any((j) => j.id == 41 && j.isReadyToComplete),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('job_complete_button_41')), findsOneWidget);

      // Open JO-42 Details -> verify Complete job button AND StatusChangeSheet Completed option -> Complete moves JO-42 to History.
      final expand42 = find.byKey(const ValueKey('job_expand_toggle_42'));
      await tester.ensureVisible(expand42);
      await tester.pumpAndSettle();
      await tester.tap(expand42);
      await tester.pumpAndSettle();
      final details42 = find.byKey(const ValueKey('job_action_details_42'));
      await tester.ensureVisible(details42);
      await tester.pumpAndSettle();
      await tester.tap(details42);
      await tester.pumpAndSettle();
      expect(find.byType(JobOrderDetailScreen), findsOneWidget);
      expect(
        find.byKey(const ValueKey('job_ready_to_complete_banner')),
        findsOneWidget,
      );
      expect(find.text('Complete job'), findsOneWidget);

      final statusChangeBtn = find.byKey(const ValueKey('job_status_change'));
      final detailScroll = find
          .descendant(
            of: find.byType(JobOrderDetailScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        statusChangeBtn,
        250,
        scrollable: detailScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(statusChangeBtn);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('status_option_completed')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('status_option_completed')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('status_change_save')));
      await tester.pumpAndSettle();

      // Confirmation dialog -> tap Complete -> returns to list with JO-42 hidden.
      await tester.tap(find.text('Complete').last);
      await tester.pump();
      /*
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        final j42 =
            jobsSignals.allJobs.value.where((j) => j.id == 42).firstOrNull;
        if (j42 != null &&
            j42.isCompleted &&
            find.byType(JobOrderDetailScreen).evaluate().isEmpty) {
          break;
        }
      }
      */
      // Gene - Dec, 14, 2026: wait for JO-42 completion sync and route pop before settling
      await pumpUntil(
        tester,
        () {
          final j42 =
              jobsSignals.allJobs.value.where((j) => j.id == 42).firstOrNull;
          return j42 != null &&
              j42.isCompleted &&
              j42.isSynced &&
              !jobsSignals.repository.syncWorker.isSyncing.value &&
              jobsSignals.repository.syncWorker.pendingCount.value == 0 &&
              find.byType(JobOrderDetailScreen).evaluate().isEmpty;
        },
        pumpStep: const Duration(milliseconds: 100),
      );
      await tester.pumpAndSettle();

      expect(find.byType(JobOrderDetailScreen), findsNothing);
      expect(find.byKey(const ValueKey('job_row_42')), findsNothing);
      expect(find.byKey(const ValueKey('job_row_41')), findsOneWidget);

      // Complete JO-41 directly from list button -> moves to History too.
      final complete41 = find.byKey(const ValueKey('job_complete_button_41'));
      await tester.ensureVisible(complete41);
      await tester.pumpAndSettle();
      await tester.tap(complete41);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Complete').last);
      await tester.pump();
      /*
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        final j41 =
            jobsSignals.allJobs.value.where((j) => j.id == 41).firstOrNull;
        if (j41 != null && j41.isCompleted) break;
      }
      */
      // Gene - Dec, 14, 2026: wait for JO-41 completion sync before settling
      await pumpUntil(
        tester,
        () {
          final j41 =
              jobsSignals.allJobs.value.where((j) => j.id == 41).firstOrNull;
          return j41 != null &&
              j41.isCompleted &&
              j41.isSynced &&
              !jobsSignals.repository.syncWorker.isSyncing.value &&
              jobsSignals.repository.syncWorker.pendingCount.value == 0;
        },
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('job_row_41')), findsNothing);
      expect(find.text('No Scheduled Jobs Pending'), findsOneWidget);

      // Toggle Show done jobs -> both JO-41 and JO-42 are now in History.
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('List Complete Flow'), findsOneWidget);
      expect(find.text('Status Sheet Flow'), findsOneWidget);
    });
  });
}
