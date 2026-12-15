// Gene - Dec, 14, 2026: Regression suite enforcing required fields before completing Job Orders and Service Orders.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/data_url.dart';
import 'package:swithfiber_tech_ps/core/widgets/sticky_action_bar.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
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

class _RecordingJobOrdersApi extends JobOrdersApi {
  final List<Map<String, dynamic>> updates = [];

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
  Future<void> update(int id, Map<String, dynamic> body) async {
    updates.add({'id': id, ...body});
  }
}

class _RecordingServiceOrdersApi extends ServiceOrdersApi {
  final Map<int, Map<String, dynamic>> updatedOrders = {};

  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async => [];

  @override
  Future<ServiceOrderDto?> fetchServiceOrderById(int id) async => null;

  @override
  Future<Map<String, dynamic>?> fetchServiceOrderImages(int id) async => null;

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> payload) async {
    updatedOrders[id] = Map<String, dynamic>.from(payload);
    return true;
  }
}

final _pngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

final _samplePngDataUrl = DataUrl.encode(_pngBytes, mimeType: 'image/png');

JobOrderDto _completeJobDto({
  int id = 101,
  String? lcp = 'LCP 01',
  String? nap = 'NAP 001',
  String? port = 'PORT 001',
  String? vlan = '1000',
  String connectionType = 'Fiber',
  String? modemRouterSN = 'ONT-101',
  String? routerModel = 'Huawei 5v5',
  String? setupImage,
  String? boxReadingImage,
  String? routerReadingImage,
  // Gene - Dec, 15, 2026: include portLabelImage and optional speedtestImage in JO helper
  String? portLabelImage,
  String? speedtestImage,
  String? clientSignature,
  String onsiteStatus = 'Done',
  DateTime? startTimeStamp,
  DateTime? endTimeStamp,
}) =>
    JobOrderDto(
      id: id,
      ticketNumber: 'JO-$id',
      customerName: 'Subscriber One',
      contactNumber: '09170000101',
      address: '$id Fiber St',
      status: 'Scheduled',
      onsiteStatus: onsiteStatus,
      assignedEmail: 'tech@example.com',
      lcp: lcp,
      nap: nap,
      port: port,
      vlan: vlan,
      connectionType: connectionType,
      modemRouterSN: modemRouterSN,
      routerModel: routerModel,
      setupImage: setupImage ?? _samplePngDataUrl,
      boxReadingImage: boxReadingImage ?? _samplePngDataUrl,
      routerReadingImage: routerReadingImage ?? _samplePngDataUrl,
      portLabelImage: portLabelImage ?? _samplePngDataUrl,
      speedtestImage: speedtestImage,
      clientSignature: clientSignature ?? _samplePngDataUrl,
      startTimeStamp: startTimeStamp,
      endTimeStamp: endTimeStamp,
      rawJson: '{"id":$id,"status":"Scheduled"}',
    );

ServiceOrderDto _completeSoDto({
  int id = 401,
  String? repairCategory = 'Resplice',
  String? visitRemarks = 'Restored drop connection.',
  String? connectionRemarks = 'Optical reading -19.2 dBm',
  String? image1,
  String? image2,
  String? image3,
  // Gene - Dec, 14, 2026: support optional image4 in _completeSoDto helper
  String? image4,
  String? houseFrontPicture,
  String? clientSignature,
  DateTime? startTimestamp,
}) =>
    ServiceOrderDto(
      id: id,
      accountNumber: 'ACC-$id',
      fullName: 'Subscriber Two',
      contactNumber: '09170000102',
      emailAddress: 'sub2@example.com',
      address: '$id Repair St',
      supportStatus: 'Open',
      concern: 'No Connection',
      visitStatus: 'Scheduled',
      assignedEmail: 'tech@example.com',
      repairCategory: repairCategory,
      visitRemarks: visitRemarks,
      connectionRemarks: connectionRemarks,
      image1: image1 ?? _samplePngDataUrl,
      image2: image2 ?? _samplePngDataUrl,
      image3: image3 ?? _samplePngDataUrl,
      image4: image4 ?? _samplePngDataUrl,
      houseFrontPicture: houseFrontPicture ?? _samplePngDataUrl,
      clientSignature: clientSignature ?? _samplePngDataUrl,
      startTimestamp: startTimestamp,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserModel? prevUser;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    DraftStorageService.instance.resetForTesting();
    prevUser = AuthSignals.instance.currentUser.value;
    AuthSignals.instance.currentUser.value = UserModel(
      id: 7,
      username: 'tech7',
      fname: 'Tech',
      lname: 'Example',
      email: 'tech@example.com',
    );
  });

  tearDown(() {
    AuthSignals.instance.currentUser.value = prevUser;
    DraftStorageService.instance.resetForTesting();
  });

  group('Required fields before JO & SO completion', () {
    test('1. JobOrderDto checks all 9 required fields while keeping Remarks, Materials, Visit With optional',
        () {
      final complete = _completeJobDto(
        startTimeStamp: DateTime.utc(2026, 12, 14, 8, 0),
        endTimeStamp: DateTime.utc(2026, 12, 14, 8, 30),
      );
      expect(complete.missingCompletionFields(), isEmpty);
      expect(complete.hasCompletedReport, isTrue);
      expect(complete.isReadyToComplete, isTrue);

      final missingNap = _completeJobDto(nap: '');
      expect(missingNap.missingCompletionFields(), ['NAP Box']);
      expect(missingNap.hasCompletedReport, isFalse);
      expect(missingNap.isReadyToComplete, isFalse);

      final missingLcp = _completeJobDto(lcp: '');
      expect(missingLcp.missingCompletionFields(), ['LCP Cabinet']);

      final missingPort = _completeJobDto(port: '');
      expect(missingPort.missingCompletionFields(), ['NAP Port']);

      final missingVlan = _completeJobDto(vlan: '');
      expect(missingVlan.missingCompletionFields(), ['VLAN']);

      final missingModel = _completeJobDto(routerModel: '');
      expect(missingModel.missingCompletionFields(), ['Approved ONT Model']);

      final missingSerial = _completeJobDto(modemRouterSN: '');
      expect(
        missingSerial.missingCompletionFields(),
        ['Modem / ONT Serial Number'],
      );

      /*
      final missingPhotos = _completeJobDto(
        onsiteStatus: 'Scheduled',
        setupImage: '',
        boxReadingImage: '',
        routerReadingImage: '',
        clientSignature: '',
      );
      expect(
        missingPhotos.missingCompletionFields(),
        [
          'Set Up photo',
          'Box Reading photo',
          'Router Reading photo',
          'Customer Signature',
        ],
      );
      */
      // Gene - Dec, 15, 2026: require Port Label photo while keeping Speed Test optional
      final missingPhotos = _completeJobDto(
        onsiteStatus: 'Scheduled',
        setupImage: '',
        boxReadingImage: '',
        routerReadingImage: '',
        portLabelImage: '',
        speedtestImage: '',
        clientSignature: '',
      );
      expect(
        missingPhotos.missingCompletionFields(),
        [
          'Set Up photo',
          'Box Reading photo',
          'Router Reading photo',
          'Port Label photo',
          'Customer Signature',
        ],
      );

      // Replicated onsiteStatus='Done' still requires all 7 scalar fields even
      // while media uploads finish asynchronously in pending_attachments.
      final replicatedDoneMissingNap = _completeJobDto(
        nap: '',
        onsiteStatus: 'Done',
        setupImage: '',
        boxReadingImage: '',
        routerReadingImage: '',
        clientSignature: '',
      );
      expect(replicatedDoneMissingNap.missingCompletionFields(), ['NAP Box']);
      expect(replicatedDoneMissingNap.hasCompletedReport, isFalse);
    });

    testWidgets(
        '2. CreateReportScreen blocks Save report when NAP, photo, or signature is missing and succeeds once complete',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late _RecordingJobOrdersApi api;
      late JobsSignals jobsSignals;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        api = _RecordingJobOrdersApi();
        jobsSignals = JobsSignals(
          JobRepository(
            db.jobOrdersDao,
            api: api,
            timingHistory: db.workTimingHistoryDao,
          ),
        )..setTechnicianEmail('tech@example.com');
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 201,
            ticketNumber: 'JO-201',
            customerName: 'Subscriber Report',
            address: '201 Fiber St',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            lcp: 'LCP 01',
            port: 'PORT 001',
            vlan: '1000',
            connectionType: 'Fiber',
            routerModel: 'Huawei 5v5',
            modemRouterSN: '',
            startTimeStamp: DateTime.now().toUtc(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      final reportSignals = ReportSignals()
        ..setJobOrder(jobsSignals.allJobs.value.firstWhere((j) => j.id == 201));

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          await db.close();
        });
      });

      var popped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: CreateReportScreen(
            jobsSignals: jobsSignals,
            reportSignals: reportSignals,
            pickImage: (_) async => null,
            onReportSubmitted: () => popped = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter serial, leave NAP missing -> blocked on Save report.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Modem / ONT Serial Number (SN)'),
        'HWTC201',
      );
      await tester.pump();
      await tester.tap(find.text('Save report'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Missing required fields: NAP Box.'), findsOneWidget);
      expect(popped, isFalse);

      ScaffoldMessenger.of(tester.element(find.byType(CreateReportScreen)))
          .clearSnackBars();

      /*
      // Supply NAP Box, leave 3 photos missing -> blocked on photos.
      reportSignals.nap.value = 'NAP 001';
      await tester.pump();
      await tester.tap(find.text('Save report'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(
          'Missing required photos: Set Up, Box Reading, Router Reading.',
        ),
        findsOneWidget,
      );
      expect(popped, isFalse);

      ScaffoldMessenger.of(tester.element(find.byType(CreateReportScreen)))
          .clearSnackBars();

      // Supply all 3 required photos, leave signature empty -> blocked on signature.
      reportSignals
        ..setPhoto(JobPhoto.setup, _samplePngDataUrl)
        ..setPhoto(JobPhoto.boxReading, _samplePngDataUrl)
        ..setPhoto(JobPhoto.routerReading, _samplePngDataUrl);
      */
      // Gene - Dec, 15, 2026: require Port Label alongside Set Up, Box Reading, and Router Reading while Speed Test stays optional
      reportSignals.nap.value = 'NAP 001';
      await tester.pump();
      await tester.tap(find.text('Save report'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(
          'Missing required photos: Set Up, Box Reading, Router Reading, Port Label.',
        ),
        findsOneWidget,
      );
      expect(popped, isFalse);

      ScaffoldMessenger.of(tester.element(find.byType(CreateReportScreen)))
          .clearSnackBars();

      reportSignals
        ..setPhoto(JobPhoto.setup, _samplePngDataUrl)
        ..setPhoto(JobPhoto.boxReading, _samplePngDataUrl)
        ..setPhoto(JobPhoto.routerReading, _samplePngDataUrl)
        ..setPhoto(JobPhoto.portLabel, _samplePngDataUrl);
      await tester.pump();
      await tester.tap(find.text('Save report'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Customer signature is required before saving report.'),
        findsOneWidget,
      );
      expect(popped, isFalse);

      ScaffoldMessenger.of(tester.element(find.byType(CreateReportScreen)))
          .clearSnackBars();

      // Supply signature (keep Visit With, Materials, Remarks empty/optional) -> saves!
      reportSignals.setSignature(_samplePngDataUrl);
      await tester.pump();
      await tester.tap(find.text('Save report'));
      for (var i = 0; i < 40 && !popped; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(popped, isTrue);
      final savedJob = jobsSignals.allJobs.value.firstWhere((j) => j.id == 201);
      expect(savedJob.hasCompletedReport, isTrue);
    });

    testWidgets(
        '3. JobOrderDetailScreen lists missing fields and JobsSignals.completeJob rejects incomplete JOs',
        (tester) async {
      late AppDatabase db;
      late JobsSignals jobsSignals;

      final incompleteJob = _completeJobDto(
        id: 202,
        nap: '',
        routerModel: '',
        startTimeStamp: DateTime.utc(2026, 12, 14, 8, 0),
        endTimeStamp: DateTime.utc(2026, 12, 14, 8, 20),
      );

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        jobsSignals = JobsSignals(
          JobRepository(
            db.jobOrdersDao,
            api: _RecordingJobOrdersApi(),
            timingHistory: db.workTimingHistoryDao,
          ),
        )..setTechnicianEmail('tech@example.com');
        await db.jobOrdersDao.insertOrUpdateJob(incompleteJob);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          await db.close();
        });
      });

      final blockedResult = await tester.runAsync(
        () => jobsSignals.completeJob(incompleteJob),
      );
      expect(blockedResult?.success, isFalse);
      expect(blockedResult?.message, contains('NAP Box'));
      expect(blockedResult?.message, contains('Approved ONT Model'));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrderDetailScreen(
            jobId: 202,
            jobsSignals: jobsSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Complete job'), findsNothing);
      final missingNote =
          find.textContaining('Missing: NAP Box, Approved ONT Model');
      await tester.scrollUntilVisible(
        missingNote,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(missingNote, findsOneWidget);
    });

    /*
    test('4. ServiceOrderDto checks all 8 required fields while keeping swap, crew, materials, charge optional',
        () {
      final complete = _completeSoDto();
      expect(complete.missingCompletionFields(), isEmpty);
      expect(complete.hasRequiredCompletionFields, isTrue);

      final missingAll = const ServiceOrderDto(
        id: 301,
        accountNumber: 'ACC-301',
        fullName: 'Subscriber Missing',
        contactNumber: '09170000301',
        emailAddress: 'sub301@example.com',
        address: '301 St',
        supportStatus: 'Open',
        concern: 'No Connection',
      );
      expect(
        missingAll.missingCompletionFields(),
        [
          'Repair Category',
          'Technician Remarks',
          'Connection Remarks',
          'Modem Setup photo',
          'Drop / NAP photo',
          'Repair Proof photo',
          'House Front photo',
          'Subscriber Signature',
        ],
      );
      expect(missingAll.hasRequiredCompletionFields, isFalse);
    });
    */
    /*
    // Gene - Dec, 14, 2026: verify 7 required SO fields with optional Speed Test (image2)
    test('4. ServiceOrderDto checks all 7 required fields while keeping Speed Test, swap, crew, materials, charge optional',
        () {
      final completeWithoutSpeedTest = _completeSoDto(image2: '');
      expect(completeWithoutSpeedTest.missingCompletionFields(), isEmpty);
      expect(completeWithoutSpeedTest.hasRequiredCompletionFields, isTrue);

      final missingAll = const ServiceOrderDto(
        id: 301,
        accountNumber: 'ACC-301',
        fullName: 'Subscriber Missing',
        contactNumber: '09170000301',
        emailAddress: 'sub301@example.com',
        address: '301 St',
        supportStatus: 'Open',
        concern: 'No Connection',
      );
      expect(
        missingAll.missingCompletionFields(),
        [
          'Repair Category',
          'Technician Remarks',
          'Connection Remarks',
          'Modem Setup photo',
          'Repair Proof photo',
          'House Front photo',
          'Subscriber Signature',
        ],
      );
      expect(missingAll.hasRequiredCompletionFields, isFalse);
    });
    */
    // Gene - Dec, 14, 2026: verify 7 required SO fields with optional Speed Test (image4) and House Front
    test('4. ServiceOrderDto checks all 7 required fields while keeping Speed Test, House Front, swap, crew, materials, charge optional',
        () {
      final completeWithoutOptionalPhotos = _completeSoDto(
        image4: '',
        houseFrontPicture: '',
      );
      expect(completeWithoutOptionalPhotos.missingCompletionFields(), isEmpty);
      expect(completeWithoutOptionalPhotos.hasRequiredCompletionFields, isTrue);

      final missingAll = const ServiceOrderDto(
        id: 301,
        accountNumber: 'ACC-301',
        fullName: 'Subscriber Missing',
        contactNumber: '09170000301',
        emailAddress: 'sub301@example.com',
        address: '301 St',
        supportStatus: 'Open',
        concern: 'No Connection',
      );
      expect(
        missingAll.missingCompletionFields(),
        [
          'Repair Category',
          'Technician Remarks',
          'Connection Remarks',
          'Before Repair photo',
          'After Repair photo',
          'Modem Setup photo',
          'Subscriber Signature',
        ],
      );
      expect(missingAll.hasRequiredCompletionFields, isFalse);
    });

    testWidgets(
        '5. ServiceOrderDetailScreen blocks Done if any required field is missing, keeps Save repair report (In Progress) open, and completes once all 8 are filled',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late _RecordingServiceOrdersApi api;
      late ServiceOrdersSignals soSignals;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        api = _RecordingServiceOrdersApi();
        soSignals = ServiceOrdersSignals(
          api: api,
          dao: db.serviceOrdersDao,
          timingHistory: db.workTimingHistoryDao,
          isReplicatedMode: () => false,
        )..setTechnicianEmail('tech@example.com');

        final blankStarted = ServiceOrderDto(
          id: 401,
          accountNumber: 'ACC-401',
          fullName: 'Subscriber Incomplete',
          contactNumber: '09170000401',
          emailAddress: 'sub401@example.com',
          address: '401 Repair St',
          supportStatus: 'Open',
          concern: '',
          visitStatus: 'Scheduled',
          assignedEmail: 'tech@example.com',
          startTimestamp: DateTime.now().toUtc(),
        );
        await db.serviceOrdersDao.insertOrUpdateOrder(blankStarted);
        await db.workClockSessionsDao.startSession(
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 401,
          userId: 7,
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async {
          soSignals.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('app_401'),
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(
            key: const ValueKey('so_incomplete_401'),
            orderId: 401,
            signals: soSignals,
            pickImage: (_) async => _samplePngDataUrl,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default is Done: tapping Complete service order is blocked when blank.
      await tester.tap(find.text('Complete service order'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      /*
      expect(
        find.text(
          'Cannot complete service order. Missing: Repair Category, Technician Remarks, Connection Remarks, Modem Setup photo, Drop / NAP photo, Repair Proof photo, House Front photo, Subscriber Signature.',
        ),
        findsOneWidget,
      );
      */
      /*
      // Gene - Dec, 14, 2026: omit optional Speed Test from missing SO completion fields
      expect(
        find.text(
          'Cannot complete service order. Missing: Repair Category, Technician Remarks, Connection Remarks, Modem Setup photo, Repair Proof photo, House Front photo, Subscriber Signature.',
        ),
        findsOneWidget,
      );
      */
      // Gene - Dec, 14, 2026: expect Before Repair, After Repair, Modem Setup in missing completion fields
      expect(
        find.text(
          'Cannot complete service order. Missing: Repair Category, Technician Remarks, Connection Remarks, Before Repair photo, After Repair photo, Modem Setup photo, Subscriber Signature.',
        ),
        findsOneWidget,
      );
      expect(api.updatedOrders.containsKey(401), isFalse);
      expect(soSignals.activeStartedOrder.value?.id, 401);

      /*
      // Switching to In Progress still lets tech save partial report without Done fields.
      final scroller = find.byType(Scrollable).first;
      final inProgressChip = find.byKey(
        const ValueKey('service_order_visit_status_in_progress'),
      );
      await tester.scrollUntilVisible(inProgressChip, 250, scrollable: scroller);
      await tester.ensureVisible(inProgressChip);
      await tester.pump();
      await tester.tap(inProgressChip);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save repair report'));
      for (var i = 0; i < 40 && !api.updatedOrders.containsKey(401); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(api.updatedOrders[401]?['visitStatus'], 'In Progress');
      */
      // Gene - Dec, 15, 2026: verify Visit Status chips are gone and Concern is shown separately from blank Repair Category
      final scroller = find.byType(Scrollable).first;
      final concernField =
          find.byKey(const ValueKey('service_order_concern_field'));
      await tester.scrollUntilVisible(concernField, 250, scrollable: scroller);
      expect(concernField, findsOneWidget);
      expect(
        find.byKey(const ValueKey('service_order_visit_status_in_progress')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('service_order_visit_status_done')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('service_order_visit_status_failed')),
        findsNothing,
      );
      expect(find.text('Save repair report'), findsNothing);

      /*
      // Now test SO 402 with required fields filled except House Front photo (Speed Test left blank):
      final oneMissingOrder = _completeSoDto(
        id: 402,
        image2: '',
        houseFrontPicture: '',
        startTimestamp: DateTime.now().toUtc(),
      );
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(oneMissingOrder);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('app_402'),
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(
            key: const ValueKey('so_one_missing_402'),
            orderId: 402,
            signals: soSignals,
            pickImage: (_) async => _samplePngDataUrl,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Complete service order'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Cannot complete service order. Missing: House Front photo.'),
        findsOneWidget,
      );
      expect(api.updatedOrders.containsKey(402), isFalse);

      // Capture House Front photo (optional Swap/Crew/Materials/Charge stay blank) -> Complete succeeds!
      final scroller402 = find.byType(Scrollable).first;
      final houseTile = find.byKey(
        const ValueKey('service_order_photo_tile_house_front'),
      );
      await tester.scrollUntilVisible(houseTile, 300, scrollable: scroller402);
      await tester.ensureVisible(houseTile);
      await tester.pump();
      await tester.tap(houseTile);
      */
      // Gene - Dec, 14, 2026: block when Before Repair (image2) is missing while Speed Test (image4) and House Front are blank
      final oneMissingOrder = _completeSoDto(
        id: 402,
        image2: '',
        image4: '',
        houseFrontPicture: '',
        startTimestamp: DateTime.now().toUtc(),
      );
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(oneMissingOrder);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('app_402'),
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(
            key: const ValueKey('so_one_missing_402'),
            orderId: 402,
            signals: soSignals,
            pickImage: (_) async => _samplePngDataUrl,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Complete service order'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text(
            'Cannot complete service order. Missing: Before Repair photo.'),
        findsOneWidget,
      );
      expect(api.updatedOrders.containsKey(402), isFalse);

      // Capture Before Repair photo while optional Speed Test and House Front stay blank -> Complete succeeds!
      final scroller402 = find.byType(Scrollable).first;
      final beforeTile = find.byKey(
        const ValueKey('service_order_photo_tile_2'),
      );
      await tester.scrollUntilVisible(beforeTile, 300, scrollable: scroller402);
      await tester.ensureVisible(beforeTile);
      await tester.pump();
      await tester.tap(beforeTile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Take photo with GPS'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      ScaffoldMessenger.of(tester.element(find.byType(ServiceOrderDetailScreen)))
          .clearSnackBars();
      await tester.pump();

      await tester.tap(find.text('Complete service order'));
      await tester.pump();
      for (var i = 0; i < 80 && !api.updatedOrders.containsKey(402); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      final snacks402 = find
          .descendant(of: find.byType(SnackBar), matching: find.byType(Text))
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .toList();
      expect(
        api.updatedOrders[402]?['visitStatus'],
        'Done',
        reason:
            'snacks=$snacks402, syncError=${soSignals.syncError.value}, updatedKeys=${api.updatedOrders.keys.toList()}',
      );
      expect(api.updatedOrders[402]?['supportStatus'], 'Resolved');
    });

    testWidgets(
        '6. High text scale at 375x812 in Light and Dark themes renders StickyActionBar and missing-fields notes without overflow',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late JobsSignals jobsSignals;
      late ServiceOrdersSignals soSignals;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        jobsSignals = JobsSignals(
          JobRepository(
            db.jobOrdersDao,
            api: _RecordingJobOrdersApi(),
            timingHistory: db.workTimingHistoryDao,
          ),
        )..setTechnicianEmail('tech@example.com');
        soSignals = ServiceOrdersSignals(
          api: _RecordingServiceOrdersApi(),
          dao: db.serviceOrdersDao,
          timingHistory: db.workTimingHistoryDao,
          isReplicatedMode: () => false,
        )..setTechnicianEmail('tech@example.com');

        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 205,
            ticketNumber: 'JO-205',
            customerName: 'Accessibility JO',
            address: '205 Fiber St',
            status: 'Scheduled',
            assignedEmail: 'tech@example.com',
            startTimeStamp: DateTime.now().toUtc(),
          ),
        );
        await db.serviceOrdersDao.insertOrUpdateOrder(
          ServiceOrderDto(
            id: 405,
            accountNumber: 'ACC-405',
            fullName: 'Accessibility SO',
            contactNumber: '09170000405',
            emailAddress: 'sub405@example.com',
            address: '405 Repair St',
            supportStatus: 'Open',
            concern: 'No Connection',
            visitStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            startTimestamp: DateTime.now().toUtc(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async {
          soSignals.dispose();
          await jobsSignals.dispose();
          await db.close();
        });
      });

      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2.0),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: const SizedBox.expand(),
              bottomNavigationBar: StickyActionBar(
                label: 'Save report',
                icon: Icons.check_circle_rounded,
                why:
                    'Missing: LCP Cabinet · NAP Box · NAP Port · VLAN · Connection Type · Modem / ONT Serial Number · Approved ONT Model · 3 of 3 photos · signature',
                onPressed: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(2.0),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: const SizedBox.expand(),
              bottomNavigationBar: StickyActionBar(
                label: 'Complete service order',
                icon: Icons.check_circle_rounded,
                why:
                    'Missing: Repair Category · Technician Remarks · Connection Remarks · 3 of 3 photos · Subscriber Signature',
                onPressed: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.5),
              ),
              child: child!,
            ),
            home: JobOrderDetailScreen(
              jobId: 205,
              jobsSignals: jobsSignals,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final joMissingNote = find.textContaining(
          'Step 1 of 2: Complete all required report fields before completing. Missing:',
        );
        await tester.scrollUntilVisible(
          joMissingNote,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(joMissingNote, findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.5),
              ),
              child: child!,
            ),
            home: ServiceOrderDetailScreen(
              orderId: 405,
              signals: soSignals,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  });
}
