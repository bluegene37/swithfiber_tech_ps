import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/reports/screens/create_report_screen.dart';
import 'package:swithfiber_tech_ps/features/reports/signals/report_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';

class _SilentJoApi extends JobOrdersApi {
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
}

class _SilentSoApi extends ServiceOrdersApi {
  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async => [];
  @override
  Future<ServiceOrderDto?> fetchServiceOrderById(int id) async => null;
  @override
  Future<Map<String, dynamic>?> fetchServiceOrderImages(int id) async => null;
  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> payload) async =>
      true;
}

const _samplePng =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Gene - Dec, 18, 2026: poll async DB streams instead of sleeping for fixed durations
  Future<void> waitUntil(
    WidgetTester tester,
    bool Function() condition, {
    String? reason,
  }) async {
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(condition(), isTrue, reason: reason);
  }

  group(
      'Items 5, 6, 7 - Job Order LCP/Port defaults, Speedtest removal, Usage Type',
      () {
    late AppDatabase db;
    late JobsSignals jobsSignals;

    setUp(() {
      db = AppDatabase.forTesting();
      jobsSignals =
          JobsSignals(JobRepository(db.jobOrdersDao, api: _SilentJoApi()));
    });

    tearDown(() async {
      await jobsSignals.dispose();
      await db.close();
    });

    test(
        'ReportSignals leaves LCP, NAP Port, and ONT model blank by default and supports usageType',
        () async {
      final rep = ReportSignals();
      expect(rep.lcp.value, isNull);
      expect(rep.napPort.value, '');
      expect(rep.routerModel.value, '');
      expect(rep.usageType.value, isNull);
      expect(rep.missingRequiredFields(), contains('Approved ONT Model'));
      expect(JobPhoto.reportPhotos, [
        JobPhoto.setup,
        JobPhoto.boxReading,
        JobPhoto.routerReading,
        JobPhoto.portLabel,
      ]);
      expect(JobPhoto.reportPhotos.contains(JobPhoto.speedtest), isFalse);

      final blankJo = JobOrderDto(
        id: 501,
        ticketNumber: 'JO-501',
        customerName: 'Blank Plant Tech',
        address: 'Lot 10',
        status: 'Scheduled',
      );
      rep.setJobOrder(blankJo);
      expect(rep.lcp.value, isNull);
      expect(rep.napPort.value, '');
      expect(rep.routerModel.value, '');
      expect(rep.usageType.value, isNull);
      expect(rep.missingRequiredFields(), contains('Approved ONT Model'));

      rep.lcp.value = 'LCP 02';
      rep.napPort.value = 'PORT 003';
      rep.routerModel.value = 'ZTE F670L';
      rep.usageType.value = 'Gaming';
      expect(rep.missingRequiredFields(), isNot(contains('Approved ONT Model')));
      rep.reset();
      expect(rep.lcp.value, isNull);
      expect(rep.napPort.value, '');
      expect(rep.routerModel.value, '');
      expect(rep.usageType.value, isNull);
    });

    test('usageType round-trips through JobOrderDto and JobOrdersDao',
        () async {
      final fromJson = JobOrderDto.fromJson({
        'id': 601,
        'ticketNumber': 'JO-601',
        'fullName': 'Maria Clara',
        'address': 'Rizal',
        'status': 'Scheduled',
        'usageType': 'Business',
      });
      expect(fromJson.usageType, 'Business');
      expect(fromJson.toApiJson()['usageType'], 'Business');

      await db.jobOrdersDao.insertAllJobs([fromJson]);
      await db.jobOrdersDao.updateJobCompletion(
        id: 601,
        onsiteStatus: 'Done',
        onsiteRemarks: 'Installed',
        connectionType: 'Fiber',
        usageType: 'Streaming',
        isSynced: false,
      );

      final reloaded = await db.jobOrdersDao.getJobById(601);
      expect(reloaded, isNotNull);
      expect(reloaded!.usageType, 'Streaming');
      expect(reloaded.toRow()['usage_type'], 'Streaming');
    });

    testWidgets(
        'CreateReportScreen exposes Usage Type picker and JobOrderDetailScreen displays USAGE',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final job = JobOrderDto(
        id: 701,
        ticketNumber: 'JO-701',
        customerName: 'Juan Dela Cruz',
        address: 'Binangonan',
        status: 'Scheduled',
        usageType: 'Gaming',
        startTimeStamp: DateTime.utc(2026, 12, 18, 8, 0),
      );
      await tester.runAsync(() async {
        await db.jobOrdersDao.insertAllJobs([job]);
        // Gene - Dec, 18, 2026: wait on stream update instead of fixed 80ms sleep
        /*
        await Future<void>.delayed(const Duration(milliseconds: 80));
        */
      });
      await waitUntil(
        tester,
        () => jobsSignals.allJobs.value.any((j) => j.id == 701),
        reason: 'Timed out waiting for job 701',
      );
      await tester.pump();

      final rep = ReportSignals()..setJobOrder(job);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: CreateReportScreen(
            jobsSignals: jobsSignals,
            reportSignals: rep,
            pickImage: (_) async => null,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final usageFinder =
          find.byKey(const ValueKey('usage_type_dropdown_field'));
      await tester.scrollUntilVisible(
        usageFinder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(usageFinder, findsOneWidget);
      expect(rep.usageType.value, 'Gaming');

      await tester.tap(usageFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Business').last);
      await tester.pumpAndSettle();
      expect(rep.usageType.value, 'Business');

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrderDetailScreen(
            jobId: job.id,
            jobsSignals: jobsSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('PLANT'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.textContaining('USAGE'), findsOneWidget);
      expect(find.textContaining('Gaming'), findsOneWidget);
    });
  });

  group('Items 1 & 2 - Service Order Pullout rules & unified remarks', () {
    late AppDatabase db;
    late ServiceOrdersSignals signals;

    setUp(() {
      DraftStorageService.instance.resetForTesting();
      db = AppDatabase.forTesting();
      signals = ServiceOrdersSignals(
        api: _SilentSoApi(),
        dao: db.serviceOrdersDao,
      );
    });

    tearDown(() async {
      await signals.dispose();
      await db.close();
    });

    test(
        'ServiceOrderDto.missingCompletionFields waives Connection Remarks for Pullout concern/category',
        () {
      const pulloutByConcern = ServiceOrderDto(
        id: 801,
        accountNumber: 'ACCT-801',
        fullName: 'Pullout Sub',
        contactNumber: '09171234567',
        emailAddress: 'sub@example.com',
        address: 'Binangonan',
        concern: 'Pullout',
        repairCategory: '17000000000001',
        visitRemarks: 'Recovered unit',
        connectionRemarks: '',
        image1: _samplePng,
        image2: _samplePng,
        image3: _samplePng,
        clientSignature: _samplePng,
      );
      expect(pulloutByConcern.isPulloutOrder, isTrue);
      expect(pulloutByConcern.missingCompletionFields(), isEmpty);
    });

    testWidgets(
        'Pullout SO auto-selects Pullout from concern, hides Consumed Materials, shows Retrieved Materials & 3 photos, and mirrors Technician / Pullout Remarks',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final order = ServiceOrderDto(
        id: 901,
        accountNumber: 'ACCT-901',
        fullName: 'Pullout Subscriber',
        contactNumber: '09171234567',
        emailAddress: 'pull@example.com',
        address: 'Binangonan',
        concern: 'Pullout',
        repairCategory: '',
        image1: _samplePng,
        image2: _samplePng,
        image3: _samplePng,
        clientSignature: _samplePng,
        startTimestamp: DateTime.utc(2026, 12, 18, 8, 0),
      );
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(order, synced: true);
        // Gene - Dec, 18, 2026: wait on stream update instead of fixed 50ms sleep
        /*
        await Future<void>.delayed(const Duration(milliseconds: 50));
        */
      });
      await waitUntil(
        tester,
        () => signals.allOrders.value.any((o) => o.id == 901),
        reason: 'Timed out waiting for service order 901',
      );
      await tester.pump();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(
            orderId: 901,
            signals: signals,
            initialOrder: order,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Materials Consumed On-Site'), findsNothing);
      expect(
          find.byKey(const ValueKey('service_order_connection_remarks_field')),
          findsNothing);
      expect(find.byKey(const ValueKey('pullout_remarks_field')), findsNothing);
      expect(find.text('Technician / Pullout Remarks'), findsWidgets);

      final retrievedHeader = find.text('Retrieved Materials');
      await tester.scrollUntilVisible(
        retrievedHeader,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(retrievedHeader, findsOneWidget);
      expect(find.byKey(const ValueKey('pullout_router_model_field')),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey('pullout_modem_sn_field')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('pullout_cpe_sn_field')), findsOneWidget);

      final photosGrid =
          find.byKey(const ValueKey('service_order_photos_grid'));
      await tester.scrollUntilVisible(
        photosGrid,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('service_order_photo_tile_2')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_photo_tile_3')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_photo_tile_1')),
          findsOneWidget);
      expect(find.text('Before'), findsOneWidget);
      expect(find.text('After'), findsOneWidget);
      expect(find.text('Modem'), findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_photo_tile_4')),
          findsNothing);
      expect(find.byKey(const ValueKey('service_order_photo_tile_house_front')),
          findsNothing);
    });

    // Gene - Dec, 18, 2026: check legacy pulloutRemarks prefills Technician / Pullout Remarks when visitRemarks is blank
    testWidgets(
        'Pullout SO prefills Technician / Pullout Remarks from existing pulloutRemarks when visitRemarks is empty',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final order = ServiceOrderDto(
        id: 902,
        accountNumber: 'ACCT-902',
        fullName: 'Legacy Pullout Sub',
        contactNumber: '09171234567',
        emailAddress: 'legacy@example.com',
        address: 'Binangonan',
        concern: 'Pullout',
        repairCategory: 'Pullout',
        visitRemarks: '',
        pulloutRemarks: 'Recovered legacy ONU',
        startTimestamp: DateTime.utc(2026, 12, 18, 8, 0),
      );
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(order, synced: true);
      });
      await waitUntil(
        tester,
        () => signals.allOrders.value.any((o) => o.id == 902),
        reason: 'Timed out waiting for service order 902',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(
            orderId: 902,
            signals: signals,
            initialOrder: order,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final remarksFinder =
          find.byKey(const ValueKey('technician_remarks_field'));
      await tester.scrollUntilVisible(
        remarksFinder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      final field = tester.widget<TextFormField>(remarksFinder);
      expect(field.controller?.text, 'Recovered legacy ONU');
    });
  });
}
