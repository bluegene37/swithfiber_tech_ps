// Gene - Dec, 14, 2026: Regression suite for Rescheduled and Failed actions after Start on Job Orders and Service Orders.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
// Gene - Dec, 19, 2026: use app-owned GeoPosition instead of geolocator Position
// import 'package:geolocator/geolocator.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/location_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/status_change_sheet.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_status_change_sheet.dart';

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
  final List<Map<String, dynamic>> updatedOrders = [];

  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async => [];

  @override
  Future<ServiceOrderDto?> fetchServiceOrderById(int id) async => null;

  @override
  Future<Map<String, dynamic>?> fetchServiceOrderImages(int id) async => null;

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> payload) async {
    updatedOrders.add({'id': id, ...payload});
    return true;
  }
}

class _FixedLocationService extends LocationService {
  final GeoPosition? fixed;
  _FixedLocationService(this.fixed);

  @override
  GeoPosition? get lastKnownPosition => fixed;

  @override
  Future<GeoPosition?> getCurrentPosition({
    Duration timeout = const Duration(seconds: 4),
  }) async =>
      fixed;
}

GeoPosition _testPos() => GeoPosition(
      latitude: 14.4700,
      longitude: 121.1950,
      timestamp: DateTime(2026, 12, 14),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 1,
      heading: 0,
      headingAccuracy: 1,
      speed: 0,
      speedAccuracy: 0,
    );

JobOrderDto _makeJob({
  required int id,
  String customerName = 'Subscriber One',
  String status = 'Scheduled',
  String? statusRemarks,
  String? onsiteStatus,
  DateTime? startTimeStamp,
  DateTime? modifiedDate,
}) =>
    JobOrderDto(
      id: id,
      ticketNumber: 'JO-$id',
      customerName: customerName,
      contactNumber: '09170000101',
      subscriberEmail: 'subscriber@example.com',
      address: '$id Fiber St',
      barangay: 'San Roque',
      city: 'Binangonan',
      status: status,
      statusRemarks: statusRemarks,
      onsiteStatus: onsiteStatus,
      assignedEmail: 'tech@example.com',
      startTimeStamp: startTimeStamp,
      modifiedDate: modifiedDate,
      addressCoordinates: '14.4700, 121.1950',
      rawJson:
          '{"id":$id,"status":"$status","statusRemarks":"${statusRemarks ?? ''}"}',
    );

ServiceOrderDto _makeOrder({
  required int id,
  String fullName = 'Subscriber Two',
  String supportStatus = 'Open',
  String? visitStatus = 'Scheduled',
  String? visitRemarks,
  DateTime? startTimestamp,
  DateTime? modifiedDate,
}) =>
    ServiceOrderDto(
      id: id,
      accountNumber: 'ACC-$id',
      fullName: fullName,
      contactNumber: '09170000101',
      emailAddress: 'subscriber@example.com',
      address: '$id Repair St',
      barangay: 'Batingan',
      city: 'Binangonan',
      supportStatus: supportStatus,
      concern: 'No Connection',
      priorityLevel: 'Normal',
      visitStatus: visitStatus,
      visitRemarks: visitRemarks,
      assignedEmail: 'tech@example.com',
      startTimestamp: startTimestamp,
      modifiedDate: modifiedDate,
      addressCoordinates: '14.4700, 121.1950',
    );

/*
Future<void> _pumpUntil(
  WidgetTester tester,
  Future<bool> Function() predicate, {
  int maxSteps = 80,
}) async {
  for (var i = 0; i < maxSteps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    final matched = await tester.runAsync(predicate);
    if (matched == true) break;
  }
}
*/
// Gene - Dec, 14, 2026: fail fast on timeout and flush one frame after predicate matches
Future<void> _pumpUntil(
  WidgetTester tester,
  Future<bool> Function() predicate, {
  int maxSteps = 200,
}) async {
  var matched = false;
  for (var i = 0; i < maxSteps; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
    matched = (await tester.runAsync(predicate)) == true;
    if (matched) break;
  }
  expect(matched, isTrue, reason: '_pumpUntil timed out after $maxSteps steps');
  await tester.pump();
}

Future<void> _drainStreamTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocationService origLocation;
  late UserModel? prevUser;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    DraftStorageService.instance.resetForTesting();
    origLocation = LocationService.instance;
    LocationService.instance = _FixedLocationService(_testPos());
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
    LocationService.instance = origLocation;
    AuthSignals.instance.currentUser.value = prevUser;
    DraftStorageService.instance.resetForTesting();
  });

  group('1. Job Order Failed status domain, DAO, repo, and signals', () {
    test('JobStatus.failed getters and Failed lifecycle with clock & history',
        () async {
      final dto = _makeJob(id: 100, status: 'Failed', statusRemarks: 'No nap');
      expect(JobStatus.parse('Failed'), JobStatus.failed);
      expect(JobStatus.parse('failed'), JobStatus.failed);
      expect(JobStatus.failed.wireValue, 'Failed');
      expect(JobStatus.failed.next, isNull);
      expect(dto.isFailed, isTrue);
      expect(dto.isHistory, isTrue);
      expect(dto.isOpen, isFalse);
      expect(dto.canActivate, isFalse);
      expect(dto.isViewOnlyOrder, isTrue);

      final db = AppDatabase.forTesting();
      final api = _RecordingJobOrdersApi();
      final repo = JobRepository(
        db.jobOrdersDao,
        api: api,
        timingHistory: db.workTimingHistoryDao,
      );
      final signals = JobsSignals(repo)..setTechnicianEmail('tech@example.com');
      addTearDown(() async {
        await signals.dispose();
        await db.close();
      });

      final job = _makeJob(
        id: 101,
        startTimeStamp: DateTime.now().toUtc().subtract(
              const Duration(minutes: 4),
            ),
      );
      await db.jobOrdersDao.insertOrUpdateJob(job, synced: true);
      await db.workClockSessionsDao.startSession(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 101,
        userId: 7,
      );
      await DraftStorageService.instance.saveDraft('job_report_101', {
        'notes': 'stale draft',
      });
      await Future<void>.delayed(const Duration(milliseconds: 60));

      await signals.changeJobStatus(
        job,
        status: JobStatus.failed,
        statusRemarks: 'No facility',
      );

      final saved = (await db.jobOrdersDao.getJobById(101))!;
      expect(saved.status, 'Failed');
      expect(saved.statusRemarks, 'No facility');
      expect(saved.isFailed, isTrue);
      expect(saved.isHistory, isTrue);
      expect(saved.modifiedDate, isNotNull);

      final sessions = await db.workClockSessionsDao.getOrderSessions(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 101,
      );
      expect(sessions, hasLength(1));
      expect(sessions.single.status, WorkClockStatus.completed);
      expect(sessions.single.pauseReason, WorkClockPauseReasons.failed);
      expect(sessions.single.stopNotes, 'No facility');

      final draftAfter =
          await DraftStorageService.instance.loadDraft('job_report_101');
      expect(draftAfter, isNull);

      expect(signals.filteredJobs.value, isEmpty);
      expect(signals.activeStartedJob.value, isNull);
      expect(signals.assignedJobs.value.map((j) => j.id), [101]);
      expect(signals.historyFailedCount.value, 1);

      signals.setHistoryStatus(HistoryStatusFilter.failed);
      expect(signals.historyJobs.value.map((j) => j.id), [101]);

      final sqlFailed = await db.jobOrdersDao.getHistoryJobsPage(
        statusFilter: 'Failed',
      );
      expect(sqlFailed.map((j) => j.id), [101]);

      final blockedStart = await signals.startJob(saved);
      expect(blockedStart, 'Failed job orders cannot be started.');
    });
  });

  group('2. JobOrdersScreen & JobOrderDetailScreen started actions', () {
    testWidgets(
        'Rescheduled and Failed buttons appear after Start on JO card and update status',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      /*
      late AppDatabase db;
      late JobsSignals signals;
      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        final repo = JobRepository(
          db.jobOrdersDao,
          api: _RecordingJobOrdersApi(),
          timingHistory: db.workTimingHistoryDao,
        );
        signals = JobsSignals(repo)..setTechnicianEmail('tech@example.com');
      */
      // Gene - Dec, 14, 2026: keep recording API ref so status tests wait for sync upload
      late AppDatabase db;
      late _RecordingJobOrdersApi api;
      late JobsSignals signals;
      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        api = _RecordingJobOrdersApi();
        final repo = JobRepository(
          db.jobOrdersDao,
          api: api,
          timingHistory: db.workTimingHistoryDao,
        );
        signals = JobsSignals(repo)..setTechnicianEmail('tech@example.com');
        await db.jobOrdersDao.insertAllJobs([
          _makeJob(id: 201, customerName: 'Alpha Customer'),
          _makeJob(id: 202, customerName: 'Beta Customer'),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      addTearDown(() async {
        await _drainStreamTimers(tester);
        await tester.runAsync(() async {
          await signals.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(jobsSignals: signals),
        ),
      );
      await tester.pumpAndSettle();

      // Before Start: Rescheduled and Failed buttons do not render.
      expect(find.byKey(const ValueKey('job_reschedule_button_201')),
          findsNothing);
      expect(find.byKey(const ValueKey('job_failed_button_201')), findsNothing);

      // Start JO-201 -> Finish, Rescheduled, and Failed appear (>= 48dp tall).
      final start201 = find.byKey(const ValueKey('job_start_button_201'));
      await tester.ensureVisible(start201);
      await tester.pumpAndSettle();
      await tester.tap(start201);
      /*
      await _pumpUntil(
        tester,
        () async => signals.activeStartedJob.value?.id == 201,
      );
      */
      // Gene - Dec, 14, 2026: wait for clock start busy flags to clear before pumpAndSettle
      await _pumpUntil(
        tester,
        () async =>
            signals.activeStartedJob.value?.id == 201 &&
            signals.busyTimingJobIds.value.isEmpty &&
            signals.workClocks.busyKeys.value.isEmpty,
      );
      await tester.pumpAndSettle();

      final reschedBtn = find.byKey(const ValueKey('job_reschedule_button_201'));
      final failedBtn = find.byKey(const ValueKey('job_failed_button_201'));
      expect(find.byKey(const ValueKey('job_finish_button_201')), findsOneWidget);
      expect(reschedBtn, findsOneWidget);
      expect(failedBtn, findsOneWidget);
      expect(tester.getSize(reschedBtn).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(failedBtn).height, greaterThanOrEqualTo(48));

      // Tap Rescheduled -> pick reason -> saves and unlocks JO-202 Start.
      await tester.ensureVisible(reschedBtn);
      await tester.pumpAndSettle();
      await tester.tap(reschedBtn);
      await tester.pumpAndSettle();
      expect(find.byType(StatusChangeSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(StatusChangeSheet),
          matching: find.byKey(const ValueKey('jo_status_onsite_remarks_field')),
        ),
        findsOneWidget,
      );
      final saveBtn = find.byKey(const ValueKey('status_change_save'));
      expect(tester.widget<ElevatedButton>(saveBtn).onPressed, isNull);

      final notAvailReason =
          find.byKey(const ValueKey('status_reason_Not Available'));
      await tester.ensureVisible(notAvailReason);
      await tester.pumpAndSettle();
      await tester.tap(notAvailReason);
      await tester.pumpAndSettle();
      expect(tester.widget<ElevatedButton>(saveBtn).onPressed, isNotNull);

      await tester.tap(saveBtn);
      /*
      await _pumpUntil(
        tester,
        () async =>
            (await db.jobOrdersDao.getJobById(201))?.isRescheduled == true &&
            signals.activeStartedJob.value == null &&
            !signals.repository.syncWorker.isSyncing.value,
      );
      */
      // Gene - Dec, 14, 2026: wait until background sync starts and finishes before pumpAndSettle
      await _pumpUntil(
        tester,
        () async {
          final row = await db.jobOrdersDao.getJobById(201);
          return row?.isRescheduled == true &&
              row?.isSynced == true &&
              api.updates.any((u) => u['id'] == 201) &&
              signals.activeStartedJob.value == null &&
              signals.allJobs.value
                  .any((j) => j.id == 201 && j.isRescheduled && j.isSynced) &&
              !signals.isRefreshing.value &&
              !signals.repository.syncWorker.isSyncing.value &&
              signals.repository.syncWorker.pendingCount.value == 0 &&
              signals.busyTimingJobIds.value.isEmpty &&
              signals.workClocks.busyKeys.value.isEmpty;
        },
      );
      await tester.pumpAndSettle();

      final saved201 = await tester.runAsync(() => db.jobOrdersDao.getJobById(201));
      expect(saved201!.isRescheduled, isTrue);
      expect(saved201.statusRemarks, 'Not Available');
      expect(find.byKey(const ValueKey('job_start_button_202')), findsOneWidget);

      // Start JO-202 -> tap Failed -> cancel confirmation keeps JO-202 open.
      final start202 = find.byKey(const ValueKey('job_start_button_202'));
      await tester.ensureVisible(start202);
      await tester.pumpAndSettle();
      await tester.tap(start202);
      /*
      await _pumpUntil(
        tester,
        () async => signals.activeStartedJob.value?.id == 202,
      );
      */
      // Gene - Dec, 14, 2026: wait for clock start busy flags to clear before pumpAndSettle
      await _pumpUntil(
        tester,
        () async =>
            signals.activeStartedJob.value?.id == 202 &&
            signals.busyTimingJobIds.value.isEmpty &&
            signals.workClocks.busyKeys.value.isEmpty,
      );
      await tester.pumpAndSettle();

      final failed202 = find.byKey(const ValueKey('job_failed_button_202'));
      await tester.ensureVisible(failed202);
      await tester.pumpAndSettle();
      await tester.tap(failed202);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('status_option_failed')), findsOneWidget);
      final noFacilityReason =
          find.byKey(const ValueKey('status_reason_No facility'));
      await tester.ensureVisible(noFacilityReason);
      await tester.pumpAndSettle();
      await tester.tap(noFacilityReason);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('status_change_save')));
      await tester.pumpAndSettle();

      expect(find.text('Mark as Failed?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      final stillOpen202 =
          await tester.runAsync(() => db.jobOrdersDao.getJobById(202));
      expect(stillOpen202!.isScheduled, isTrue);

      // Repeat and confirm Mark Failed -> JO-202 moves to History.
      await tester.ensureVisible(failed202);
      await tester.pumpAndSettle();
      await tester.tap(failed202);
      await tester.pumpAndSettle();
      await tester.ensureVisible(noFacilityReason);
      await tester.pumpAndSettle();
      await tester.tap(noFacilityReason);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('status_change_save')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark Failed'));
      /*
      await _pumpUntil(
        tester,
        () async =>
            (await db.jobOrdersDao.getJobById(202))?.isFailed == true &&
            signals.activeStartedJob.value == null &&
            !signals.repository.syncWorker.isSyncing.value,
      );
      */
      // Gene - Dec, 14, 2026: wait until Failed status sync completes before pumpAndSettle
      await _pumpUntil(
        tester,
        () async {
          final row = await db.jobOrdersDao.getJobById(202);
          return row?.isFailed == true &&
              row?.isSynced == true &&
              api.updates.any((u) => u['id'] == 202) &&
              signals.activeStartedJob.value == null &&
              signals.allJobs.value
                  .any((j) => j.id == 202 && j.isFailed && j.isSynced) &&
              !signals.isRefreshing.value &&
              !signals.repository.syncWorker.isSyncing.value &&
              signals.repository.syncWorker.pendingCount.value == 0 &&
              signals.busyTimingJobIds.value.isEmpty &&
              signals.workClocks.busyKeys.value.isEmpty;
        },
      );
      await tester.pumpAndSettle();

      final saved202 = await tester.runAsync(() => db.jobOrdersDao.getJobById(202));
      expect(saved202!.isFailed, isTrue);
      expect(saved202.statusRemarks, 'No facility');
      expect(signals.historyFailedCount.value, 1);
      final sessions202 = await tester.runAsync(
        () => db.workClockSessionsDao.getOrderSessions(
          entityType: WorkClockEntityType.jobOrder,
          entityId: 202,
        ),
      );
      expect(sessions202!.single.pauseReason, WorkClockPauseReasons.failed);
    });

    testWidgets(
        'JobOrderDetailScreen shows Rescheduled and Failed buttons when started and view-only banner when Failed',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late JobsSignals signals;
      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        final repo = JobRepository(
          db.jobOrdersDao,
          api: _RecordingJobOrdersApi(),
          timingHistory: db.workTimingHistoryDao,
        );
        signals = JobsSignals(repo)..setTechnicianEmail('tech@example.com');
        await db.jobOrdersDao.insertAllJobs([
          _makeJob(
            id: 203,
            customerName: 'Started Detail Job',
            startTimeStamp: DateTime.now().toUtc(),
          ),
          _makeJob(
            id: 204,
            customerName: 'Failed History Job',
            status: 'Failed',
            statusRemarks: 'Full nap',
            modifiedDate: DateTime.utc(2026, 12, 14, 9),
          ),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      addTearDown(() async {
        await _drainStreamTimers(tester);
        await tester.runAsync(() async {
          await signals.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrderDetailScreen(jobId: 203, jobsSignals: signals),
        ),
      );
      await tester.pumpAndSettle();

      final detailResched =
          find.byKey(const ValueKey('job_detail_reschedule_button_203'));
      final detailFailed =
          find.byKey(const ValueKey('job_detail_failed_button_203'));
      expect(detailResched, findsOneWidget);
      expect(detailFailed, findsOneWidget);
      expect(tester.getSize(detailResched).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(detailFailed).height, greaterThanOrEqualTo(48));

      // Switch to view-only Failed JO-204.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrderDetailScreen(
            jobId: 204,
            jobsSignals: signals,
            readOnly: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('job_detail_locked_banner')),
          findsOneWidget);
      expect(
        find.text(
            'Failed record: contact, navigation, copy, and editing are disabled.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('job_exception_banner')), findsOneWidget);
      expect(find.text('Full nap'), findsOneWidget);
      expect(find.byKey(const ValueKey('job_detail_failed_button_204')),
          findsNothing);
    });
  });

  group('3. ServiceOrderCard & ServiceOrderDetailScreen started actions', () {
    testWidgets(
        'SO shows Rescheduled and Failed after Start on card (Complete remains inside Details)',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late _RecordingServiceOrdersApi api;
      late ServiceOrdersSignals signals;
      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        api = _RecordingServiceOrdersApi();
        signals = ServiceOrdersSignals(
          api: api,
          dao: db.serviceOrdersDao,
          timingHistory: db.workTimingHistoryDao,
          isReplicatedMode: () => false,
        )..setTechnicianEmail('tech@example.com');
        await db.serviceOrdersDao.insertAllOrders([
          _makeOrder(id: 301, fullName: 'Repair Alpha'),
          _makeOrder(id: 302, fullName: 'Repair Beta'),
        ]);
        await DraftStorageService.instance.saveDraft('service_order_302', {
          'remarks': 'partial notes',
        });
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      addTearDown(() async {
        await _drainStreamTimers(tester);
        await tester.runAsync(() async {
          signals.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrdersScreen(signals: signals),
        ),
      );
      await tester.pumpAndSettle();

      // Before Start: no Rescheduled, Failed, or Complete button on card.
      expect(find.byKey(const ValueKey('service_order_reschedule_button_301')),
          findsNothing);
      expect(find.byKey(const ValueKey('service_order_failed_button_301')),
          findsNothing);
      expect(find.text('Complete'), findsNothing);

      // Start SO-301 -> Finish, Rescheduled, Failed appear; Complete stays off card.
      final startSo301 =
          find.byKey(const ValueKey('service_order_start_button_301'));
      await tester.ensureVisible(startSo301);
      await tester.pumpAndSettle();
      await tester.tap(startSo301);
      /*
      await _pumpUntil(
        tester,
        () async => signals.activeStartedOrder.value?.id == 301,
      );
      */
      // Gene - Dec, 14, 2026: wait for SO clock start busy flags to clear before pumpAndSettle
      await _pumpUntil(
        tester,
        () async =>
            signals.activeStartedOrder.value?.id == 301 &&
            signals.busyTimingOrderIds.value.isEmpty &&
            signals.workClocks.busyKeys.value.isEmpty,
      );
      await tester.pumpAndSettle();

      final soResched =
          find.byKey(const ValueKey('service_order_reschedule_button_301'));
      final soFailed =
          find.byKey(const ValueKey('service_order_failed_button_301'));
      expect(find.byKey(const ValueKey('service_order_finish_button_301')),
          findsOneWidget);
      expect(soResched, findsOneWidget);
      expect(soFailed, findsOneWidget);
      expect(find.text('Complete'), findsNothing);
      expect(tester.getSize(soResched).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(soFailed).height, greaterThanOrEqualTo(48));

      // Reschedule SO-301 from card.
      await tester.ensureVisible(soResched);
      await tester.pumpAndSettle();
      await tester.tap(soResched);
      await tester.pumpAndSettle();
      expect(find.byType(ServiceOrderStatusChangeSheet), findsOneWidget);
      /*
      final soSaveBtn = find.byKey(const ValueKey('so_status_change_save'));
      expect(tester.widget<ElevatedButton>(soSaveBtn).onPressed, isNull);

      final badWeatherReason =
          find.byKey(const ValueKey('so_status_reason_Bad Weather'));
      await tester.ensureVisible(badWeatherReason);
      await tester.pumpAndSettle();
      await tester.tap(badWeatherReason);
      await tester.pumpAndSettle();
      await tester.tap(soSaveBtn);
      */
      // Gene - Dec, 15, 2026: verify Status Remarks is replaced by Who Visited and Onsite Remarks on Reschedule
      expect(find.byKey(const ValueKey('so_status_remarks_field')),
          findsNothing);
      final visitBy301 = find.byKey(const ValueKey('so_status_visit_by_field'));
      final onsite301 =
          find.byKey(const ValueKey('so_status_onsite_remarks_field'));
      expect(visitBy301, findsOneWidget);
      expect(onsite301, findsOneWidget);
      final soSaveBtn = find.byKey(const ValueKey('so_status_change_save'));
      expect(tester.widget<ElevatedButton>(soSaveBtn).onPressed, isNull);

      await tester.ensureVisible(visitBy301);
      await tester.pumpAndSettle();
      await tester.tap(visitBy301);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dave Dimacali').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(onsite301);
      await tester.pumpAndSettle();
      await tester.enterText(onsite301, 'Heavy rain onsite');
      await tester.pumpAndSettle();
      expect(tester.widget<ElevatedButton>(soSaveBtn).onPressed, isNotNull);
      await tester.tap(soSaveBtn);
      /*
      await _pumpUntil(
        tester,
        () async =>
            (await db.serviceOrdersDao.getOrderById(301))?.isRescheduled ==
                true &&
            signals.activeStartedOrder.value == null &&
            !signals.isSyncing.value &&
            !(signals.syncWorker?.isSyncing.value ?? false),
      );
      */
      // Gene - Dec, 14, 2026: wait until SO reschedule sync finishes before pumpAndSettle
      await _pumpUntil(
        tester,
        () async {
          final row = await db.serviceOrdersDao.getOrderById(301);
          return row?.isRescheduled == true &&
              row?.isSynced == true &&
              api.updatedOrders.any((u) => u['id'] == 301) &&
              signals.activeStartedOrder.value == null &&
              signals.allOrders.value
                  .any((o) => o.id == 301 && o.isRescheduled && o.isSynced) &&
              !signals.isSyncing.value &&
              !(signals.syncWorker?.isSyncing.value ?? false) &&
              (signals.syncWorker?.pendingCount.value ?? 0) == 0 &&
              signals.busyTimingOrderIds.value.isEmpty &&
              signals.workClocks.busyKeys.value.isEmpty;
        },
      );
      await tester.pumpAndSettle();

      final saved301 =
          await tester.runAsync(() => db.serviceOrdersDao.getOrderById(301));
      expect(saved301!.isRescheduled, isTrue);
      /*
      expect(saved301.visitRemarks, 'Bad Weather');
      */
      expect(saved301.visitBy, 'Dave Dimacali');
      expect(saved301.visitRemarks, 'Heavy rain onsite');
      expect(find.byKey(const ValueKey('service_order_start_button_302')),
          findsOneWidget);

      // Start SO-302 -> mark Failed -> confirm -> moves to History under Failed filter.
      final startSo302 =
          find.byKey(const ValueKey('service_order_start_button_302'));
      await tester.ensureVisible(startSo302);
      await tester.pumpAndSettle();
      await tester.tap(startSo302);
      /*
      await _pumpUntil(
        tester,
        () async => signals.activeStartedOrder.value?.id == 302,
      );
      */
      // Gene - Dec, 14, 2026: wait for SO clock start busy flags to clear before pumpAndSettle
      await _pumpUntil(
        tester,
        () async =>
            signals.activeStartedOrder.value?.id == 302 &&
            signals.busyTimingOrderIds.value.isEmpty &&
            signals.workClocks.busyKeys.value.isEmpty,
      );
      await tester.pumpAndSettle();

      final failedSo302 =
          find.byKey(const ValueKey('service_order_failed_button_302'));
      await tester.ensureVisible(failedSo302);
      await tester.pumpAndSettle();
      await tester.tap(failedSo302);
      await tester.pumpAndSettle();
      expect(
          find.byKey(const ValueKey('so_status_option_failed')), findsOneWidget);
      /*
      final wrongAddressReason =
          find.byKey(const ValueKey('so_status_reason_Wrong address'));
      await tester.ensureVisible(wrongAddressReason);
      await tester.pumpAndSettle();
      await tester.tap(wrongAddressReason);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('so_status_change_save')));
      await tester.pumpAndSettle();
      */
      expect(find.byKey(const ValueKey('so_status_remarks_field')),
          findsNothing);
      final onsite302 =
          find.byKey(const ValueKey('so_status_onsite_remarks_field'));
      await tester.ensureVisible(onsite302);
      await tester.pumpAndSettle();
      await tester.enterText(onsite302, 'Subscriber unreachable');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('so_status_change_save')));
      await tester.pumpAndSettle();

      expect(find.text('Mark as Failed?'), findsOneWidget);
      await tester.tap(find.text('Mark Failed'));
      /*
      await _pumpUntil(
        tester,
        () async =>
            (await db.serviceOrdersDao.getOrderById(302))?.visitStatus ==
                'Failed' &&
            signals.activeStartedOrder.value == null &&
            !signals.isSyncing.value &&
            !(signals.syncWorker?.isSyncing.value ?? false),
      );
      */
      // Gene - Dec, 14, 2026: wait until SO Failed sync finishes before pumpAndSettle
      await _pumpUntil(
        tester,
        () async {
          final row = await db.serviceOrdersDao.getOrderById(302);
          return row?.visitStatus == 'Failed' &&
              row?.isSynced == true &&
              api.updatedOrders.any((u) => u['id'] == 302) &&
              signals.activeStartedOrder.value == null &&
              signals.allOrders.value.any(
                (o) => o.id == 302 && o.visitStatus == 'Failed' && o.isSynced,
              ) &&
              !signals.isSyncing.value &&
              !(signals.syncWorker?.isSyncing.value ?? false) &&
              (signals.syncWorker?.pendingCount.value ?? 0) == 0 &&
              signals.busyTimingOrderIds.value.isEmpty &&
              signals.workClocks.busyKeys.value.isEmpty;
        },
      );
      await tester.pumpAndSettle();

      final saved302 =
          await tester.runAsync(() => db.serviceOrdersDao.getOrderById(302));
      expect(saved302!.visitStatus, 'Failed');
      /*
      expect(saved302.visitRemarks, 'Wrong address');
      */
      expect(saved302.visitBy, 'Tech Example');
      expect(saved302.visitRemarks, 'Subscriber unreachable');
      expect(saved302.supportStatus, isNot('Resolved'));
      expect(saved302.isHistory, isTrue);
      expect(saved302.isFailedOrCancelled, isTrue);

      final draft302 = await tester.runAsync(
        () => DraftStorageService.instance.loadDraft('service_order_302'),
      );
      expect(draft302, isNull);

      final sessions302 = await tester.runAsync(
        () => db.workClockSessionsDao.getOrderSessions(
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 302,
        ),
      );
      expect(sessions302!.single.pauseReason, WorkClockPauseReasons.failed);

      expect(signals.historyFailedCount.value, 1);
      signals.setHistoryStatus(ServiceOrderHistoryStatusFilter.failed);
      expect(signals.historyOrders.value.map((o) => o.id), [302]);
    });

    testWidgets(
        'ServiceOrderDetailScreen keeps Complete service order, adds detail Rescheduled/Failed buttons and Failed chip',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late ServiceOrdersSignals signals;
      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        signals = ServiceOrdersSignals(
          api: _RecordingServiceOrdersApi(),
          dao: db.serviceOrdersDao,
          timingHistory: db.workTimingHistoryDao,
          isReplicatedMode: () => false,
        )..setTechnicianEmail('tech@example.com');
        await db.serviceOrdersDao.insertOrUpdateOrder(
          _makeOrder(
            id: 303,
            fullName: 'Detail Started SO',
            startTimestamp: DateTime.now().toUtc(),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      addTearDown(() async {
        await _drainStreamTimers(tester);
        await tester.runAsync(() async {
          signals.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(orderId: 303, signals: signals),
        ),
      );
      await tester.pumpAndSettle();

      // Complete service order remains available in Details when Visit Status == Done.
      expect(find.text('Complete service order'), findsOneWidget);

      final detailResched = find
          .byKey(const ValueKey('service_order_detail_reschedule_button_303'));
      final detailFailed =
          find.byKey(const ValueKey('service_order_detail_failed_button_303'));
      // Gene - Dec, 15, 2026: scroll quick action buttons into view when sticky bar adds missing-fields summary
      await tester.scrollUntilVisible(
        detailResched,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(detailResched, findsOneWidget);
      expect(detailFailed, findsOneWidget);
      expect(tester.getSize(detailResched).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(detailFailed).height, greaterThanOrEqualTo(48));

      /*
      // Scroll to Visit Status chips and select Failed.
      final failedChip =
          find.byKey(const ValueKey('service_order_visit_status_failed'));
      await tester.scrollUntilVisible(
        failedChip,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(failedChip),
        alignment: 0.5,
        duration: Duration.zero,
      );
      await tester.pump();
      await tester.tap(failedChip);
      await tester.pump();
      expect(find.text('Mark service order Failed'), findsOneWidget);
      */
      // Gene - Dec, 15, 2026: verify Visit Status chips are removed while detail Failed button opens Who Visited + Onsite Remarks sheet
      expect(
        find.byKey(const ValueKey('service_order_visit_status_failed')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('service_order_visit_status_done')),
        findsNothing,
      );
      await tester.tap(detailFailed);
      await tester.pumpAndSettle();
      expect(find.byType(ServiceOrderStatusChangeSheet), findsOneWidget);
      expect(
        find.byKey(const ValueKey('so_status_visit_by_field')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('so_status_onsite_remarks_field')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('so_status_remarks_field')),
        findsNothing,
      );
    });
  });

  group('4. 200% text scale at 375x812 (Light & Dark)', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
          'Started JO/SO lists and details render with zero overflow in ${brightness.name} mode at 200% scale',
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
            _makeJob(
              id: 401,
              customerName: 'Long Subscriber Overflow Check Name',
              startTimeStamp: DateTime.now().toUtc(),
            ),
          );
          await db.serviceOrdersDao.insertOrUpdateOrder(
            _makeOrder(
              id: 402,
              fullName: 'Long Repair Overflow Check Name',
              startTimestamp: DateTime.now().toUtc(),
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        addTearDown(() async {
          await _drainStreamTimers(tester);
          await tester.runAsync(() async {
            await jobsSignals.dispose();
            soSignals.dispose();
            await db.close();
          });
        });

        final theme = brightness == Brightness.dark
            ? AppTheme.darkTheme
            : AppTheme.lightTheme;

        final errors = <String>[];
        final origOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details.toString());
        };
        try {
          for (final screen in [
            JobOrdersScreen(jobsSignals: jobsSignals),
            ServiceOrdersScreen(signals: soSignals),
            JobOrderDetailScreen(jobId: 401, jobsSignals: jobsSignals),
            ServiceOrderDetailScreen(orderId: 402, signals: soSignals),
          ]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: MediaQuery(
                  data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
                  child: screen,
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 250));
          }
          // Gene - Dec, 15, 2026: verify SO status sheet with Who Visited and Onsite Remarks has zero overflow at 200% scale + keyboard insets
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(375, 812),
                  textScaler: TextScaler.linear(2.0),
                  viewInsets: EdgeInsets.only(bottom: 260),
                ),
                child: Scaffold(
                  body: ServiceOrderStatusChangeSheet(
                    currentVisitStatus: 'In Progress',
                    initialVisitStatus: 'Rescheduled',
                    currentVisitBy: 'Dave Dimacali',
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
        } finally {
          FlutterError.onError = origOnError;
        }

        expect(errors, isEmpty, reason: errors.join('\n'));
      });
    }
  });
}
