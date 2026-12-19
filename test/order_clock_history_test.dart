// Gene - Dec, 14, 2026: Widget tests for per-order clock history sheet, cumulative time, and clock continuity.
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
import 'package:swithfiber_tech_ps/core/widgets/work_timing_bar.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/work_clocks/repositories/work_clock_repository.dart';
import 'package:swithfiber_tech_ps/features/work_clocks/signals/work_clock_signals.dart';
import 'package:swithfiber_tech_ps/features/work_clocks/widgets/work_clock_card.dart';

class _StubJobOrdersApi extends JobOrdersApi {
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

class _StubServiceOrdersApi extends ServiceOrdersApi {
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
  DateTime? startTimeStamp,
  DateTime? endTimeStamp,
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
      status: 'Scheduled',
      assignedEmail: 'tech@example.com',
      startTimeStamp: startTimeStamp,
      endTimeStamp: endTimeStamp,
      addressCoordinates: '14.4700, 121.1950',
      rawJson: '{"id":$id,"status":"Scheduled"}',
    );

ServiceOrderDto _makeOrder({
  required int id,
  String fullName = 'Subscriber Two',
  DateTime? startTimestamp,
  DateTime? stopTimestamp,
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
      supportStatus: 'Open',
      concern: 'No Connection',
      priorityLevel: 'Normal',
      visitStatus: 'Scheduled',
      assignedEmail: 'tech@example.com',
      startTimestamp: startTimestamp,
      stopTimestamp: stopTimestamp,
      addressCoordinates: '14.4700, 121.1950',
    );

WorkClockSession _makeSession({
  required String id,
  required String entityType,
  required int entityId,
  required String status,
  required DateTime startedAtUtc,
  DateTime? stoppedAtUtc,
  int? durationSeconds,
  String? pauseReason,
  String? startNotes,
  String? stopNotes,
  String? orderReference,
  String? customerName,
}) =>
    WorkClockSession(
      id: id,
      entityType: entityType,
      entityId: entityId,
      userId: 7,
      status: status,
      startedAtUtc: startedAtUtc,
      stoppedAtUtc: stoppedAtUtc,
      durationSeconds: durationSeconds,
      pauseReason: pauseReason,
      startNotes: startNotes,
      stopNotes: stopNotes,
      source: workClockSourceMobile,
      createdAtUtc: startedAtUtc,
      modifiedAtUtc: stoppedAtUtc ?? startedAtUtc,
      orderReference: orderReference,
      customerName: customerName,
    );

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

Future<void> _drainWidgetTree(WidgetTester tester) async {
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

  group('Order clock history & cumulative time', () {
    testWidgets(
        '1. Active JO card shows cumulative Total 20m+ and tap opens ONLY JO-501 sessions',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      final nowUtc = DateTime.now().toUtc();
      late AppDatabase db;
      late WorkClockSignals workClocks;
      late JobsSignals jobsSignals;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        workClocks = WorkClockSignals(
          WorkClockRepository(
            db.workClockSessionsDao,
            isReplicatedMode: () => false,
          ),
        );
        final repo = JobRepository(
          db.jobOrdersDao,
          api: _StubJobOrdersApi(),
          timingHistory: db.workTimingHistoryDao,
          workClocks: workClocks.repository,
        );
        jobsSignals = JobsSignals(repo, workClockSignals: workClocks)
          ..setTechnicianEmail('tech@example.com');

        await db.jobOrdersDao.insertAllJobs([
          _makeJob(id: 501, customerName: 'Subscriber One'),
          _makeJob(id: 502, customerName: 'Subscriber Other'),
        ]);
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-501-s1',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 501,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 50)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 38)),
          durationSeconds: 720,
          pauseReason: WorkClockPauseReasons.breakTime,
          orderReference: 'JO-501',
          customerName: 'Subscriber One',
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-501-s2',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 501,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 25)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 17)),
          durationSeconds: 480,
          pauseReason: WorkClockPauseReasons.waitingForParts,
          orderReference: 'JO-501',
          customerName: 'Subscriber One',
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-501-s3',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 501,
          status: WorkClockStatus.running,
          startedAtUtc: nowUtc.subtract(const Duration(seconds: 12)),
          orderReference: 'JO-501',
          customerName: 'Subscriber One',
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-502-s1',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 502,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 90)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 80)),
          durationSeconds: 600,
          pauseReason: WorkClockPauseReasons.completed,
          orderReference: 'JO-502',
          customerName: 'Subscriber Other',
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'so-601-s1',
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 601,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 120)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 110)),
          durationSeconds: 600,
          pauseReason: WorkClockPauseReasons.completed,
          orderReference: 'SO-0601',
          customerName: 'Repair Other',
        ));
        await workClocks.reloadFromLocal();
      });

      addTearDown(() async {
        await _drainWidgetTree(tester);
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          workClocks.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(jobsSignals: jobsSignals),
        ),
      );
      await _pumpUntil(
        tester,
        () async => jobsSignals.activeStartedJob.value?.id == 501,
      );
      await tester.pump(const Duration(milliseconds: 250));

      final clockRecordFinder = find.byKey(const ValueKey('job_clock_record_501'));
      await tester.ensureVisible(clockRecordFinder);
      await tester.pump();

      expect(clockRecordFinder, findsOneWidget);
      expect(tester.getSize(clockRecordFinder).height, greaterThanOrEqualTo(48));
      expect(
        find.descendant(
          of: clockRecordFinder,
          matching: find.textContaining('Total 20m+'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: clockRecordFinder,
          matching: find.textContaining('3×'),
        ),
        findsOneWidget,
      );

      await tester.tap(clockRecordFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('TOTAL TIME CONSUMED'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('order_clock_history_total_JOB_ORDER_501')),
        findsOneWidget,
      );
      expect(
        find.text('Previous sessions: 00:20:00 + current session'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-501-s1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-501-s2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-501-s3')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-502-s1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_so-601-s1')),
        findsNothing,
      );
    });

    testWidgets(
        '2. Finished JO card shows Total 25m and excludes cancelled until toggle tapped',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      final nowUtc = DateTime.now().toUtc();
      late AppDatabase db;
      late WorkClockSignals workClocks;
      late JobsSignals jobsSignals;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        workClocks = WorkClockSignals(
          WorkClockRepository(
            db.workClockSessionsDao,
            isReplicatedMode: () => false,
          ),
        );
        final repo = JobRepository(
          db.jobOrdersDao,
          api: _StubJobOrdersApi(),
          timingHistory: db.workTimingHistoryDao,
          workClocks: workClocks.repository,
        );
        jobsSignals = JobsSignals(repo, workClockSignals: workClocks)
          ..setTechnicianEmail('tech@example.com');

        await db.jobOrdersDao.insertAllJobs([
          _makeJob(
            id: 503,
            customerName: 'Subscriber Finished',
            startTimeStamp: nowUtc.subtract(const Duration(minutes: 45)),
            endTimeStamp: nowUtc.subtract(const Duration(minutes: 10)),
          ),
        ]);
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-503-s1',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 503,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 45)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 35)),
          durationSeconds: 600,
          pauseReason: WorkClockPauseReasons.breakTime,
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-503-s2',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 503,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 25)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 10)),
          durationSeconds: 900,
          pauseReason: WorkClockPauseReasons.completed,
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-503-s3',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 503,
          status: WorkClockStatus.cancelled,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 5)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 1)),
          durationSeconds: 300,
          pauseReason: 'Accidental start',
        ));
        await workClocks.reloadFromLocal();
      });

      addTearDown(() async {
        await _drainWidgetTree(tester);
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          workClocks.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(jobsSignals: jobsSignals),
        ),
      );
      await _pumpUntil(
        tester,
        () async => jobsSignals.filteredJobs.value.isNotEmpty,
      );
      await tester.pumpAndSettle();

      final clockRecordFinder = find.byKey(const ValueKey('job_clock_record_503'));
      await tester.ensureVisible(clockRecordFinder);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: clockRecordFinder,
          matching: find.textContaining('Total 25m'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: clockRecordFinder,
          matching: find.textContaining('2×'),
        ),
        findsOneWidget,
      );

      await tester.tap(clockRecordFinder);
      await tester.pumpAndSettle();

      final totalFinder = find.byKey(
        const ValueKey('order_clock_history_total_JOB_ORDER_503'),
      );
      expect(totalFinder, findsOneWidget);
      expect(tester.widget<Text>(totalFinder).data, '00:25:00');
      expect(find.text('25m'), findsWidgets);
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-503-s1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-503-s2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-503-s3')),
        findsNothing,
      );

      final toggleFinder = find.byKey(
        const ValueKey('order_clock_history_show_cancelled_JOB_ORDER_503'),
      );
      expect(toggleFinder, findsOneWidget);
      expect(tester.getSize(toggleFinder).height, greaterThanOrEqualTo(48));

      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-503-s3')),
        findsOneWidget,
      );
      expect(find.text('Excluded'), findsOneWidget);
      expect(tester.widget<Text>(totalFinder).data, '00:25:00');
    });

    testWidgets(
        '3. Active SO card shows Total 12m+ and tap opens ONLY SO-602 sessions',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      final nowUtc = DateTime.now().toUtc();
      late AppDatabase db;
      late WorkClockSignals workClocks;
      late ServiceOrdersSignals soSignals;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        workClocks = WorkClockSignals(
          WorkClockRepository(
            db.workClockSessionsDao,
            isReplicatedMode: () => false,
          ),
        );
        soSignals = ServiceOrdersSignals(
          api: _StubServiceOrdersApi(),
          dao: db.serviceOrdersDao,
          timingHistory: db.workTimingHistoryDao,
          workClockSignals: workClocks,
          isReplicatedMode: () => false,
        )..setTechnicianEmail('tech@example.com');

        await db.serviceOrdersDao.insertAllOrders([
          _makeOrder(id: 602, fullName: 'Repair Alpha'),
          _makeOrder(id: 603, fullName: 'Repair Beta'),
        ]);
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'so-602-s1',
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 602,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 40)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 28)),
          durationSeconds: 720,
          pauseReason: WorkClockPauseReasons.breakTime,
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'so-602-s2',
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 602,
          status: WorkClockStatus.running,
          startedAtUtc: nowUtc.subtract(const Duration(seconds: 10)),
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'so-603-s1',
          entityType: WorkClockEntityType.serviceOrder,
          entityId: 603,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 70)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 60)),
          durationSeconds: 600,
          pauseReason: WorkClockPauseReasons.completed,
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-501-other',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 501,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 90)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 80)),
          durationSeconds: 600,
          pauseReason: WorkClockPauseReasons.completed,
        ));
        await workClocks.reloadFromLocal();
      });

      addTearDown(() async {
        await _drainWidgetTree(tester);
        await tester.runAsync(() async {
          soSignals.dispose();
          workClocks.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrdersScreen(signals: soSignals),
        ),
      );
      await _pumpUntil(
        tester,
        () async => soSignals.activeStartedOrder.value?.id == 602,
      );
      await tester.pump(const Duration(milliseconds: 250));

      final soRecordFinder =
          find.byKey(const ValueKey('service_order_clock_record_602'));
      await tester.ensureVisible(soRecordFinder);
      await tester.pump();

      expect(soRecordFinder, findsOneWidget);
      expect(tester.getSize(soRecordFinder).height, greaterThanOrEqualTo(48));
      expect(
        find.descendant(
          of: soRecordFinder,
          matching: find.textContaining('Total 12m+'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: soRecordFinder,
          matching: find.textContaining('2×'),
        ),
        findsOneWidget,
      );

      await tester.tap(soRecordFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Service Order Clock History'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('order_clock_history_row_so-602-s1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_so-602-s2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_so-603-s1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-501-other')),
        findsNothing,
      );
    });

    testWidgets(
        '4. WorkClockCard continues live counter from prior time and summary tap opens JO-701 history only',
        (tester) async {
      final nowUtc = DateTime.now().toUtc();
      late AppDatabase db;
      late WorkClockSignals workClocks;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        workClocks = WorkClockSignals(
          WorkClockRepository(
            db.workClockSessionsDao,
            isReplicatedMode: () => false,
          ),
        );
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-701-s1',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 701,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 30)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 15)),
          durationSeconds: 900,
          pauseReason: WorkClockPauseReasons.breakTime,
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-701-s2',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 701,
          status: WorkClockStatus.running,
          startedAtUtc: nowUtc.subtract(const Duration(seconds: 5)),
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'jo-702-s1',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 702,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 60)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 50)),
          durationSeconds: 600,
          pauseReason: WorkClockPauseReasons.completed,
        ));
        await workClocks.reloadFromLocal();
      });

      addTearDown(() async {
        await _drainWidgetTree(tester);
        await tester.runAsync(() async {
          workClocks.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: WorkClockCard(
                entityType: WorkClockEntityType.jobOrder,
                entityId: 701,
                orderLabel: 'JO-701 · Subscriber One',
                workClockSignals: workClocks,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('TOTAL TIME CONSUMED · SESSION #2'), findsOneWidget);
      final liveFinder =
          find.byKey(const ValueKey('work_clock_live_JOB_ORDER_701'));
      expect(liveFinder, findsOneWidget);
      final liveTextWidget = tester.widget<Text>(
        find.descendant(of: liveFinder, matching: find.byType(Text)),
      );
      expect(liveTextWidget.data ?? '', startsWith('00:15:'));
      expect(find.text('Previous: 00:15:00 · This session:'), findsOneWidget);

      final summaryTapFinder =
          find.byKey(const ValueKey('work_clock_summary_tap_JOB_ORDER_701'));
      expect(summaryTapFinder, findsOneWidget);
      expect(tester.getSize(summaryTapFinder).height, greaterThanOrEqualTo(48));

      await tester.tap(summaryTapFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-701-s1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-701-s2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_jo-702-s1')),
        findsNothing,
      );
    });

    testWidgets(
        '5. ActiveWorkOrderBanner shows cumulative time and tap opens active order history only',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      final nowUtc = DateTime.now().toUtc();
      late AppDatabase db;
      late WorkClockSignals workClocks;
      late JobsSignals jobsSignals;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        workClocks = WorkClockSignals(
          WorkClockRepository(
            db.workClockSessionsDao,
            isReplicatedMode: () => false,
          ),
        );
        final repo = JobRepository(
          db.jobOrdersDao,
          api: _StubJobOrdersApi(),
          timingHistory: db.workTimingHistoryDao,
          workClocks: workClocks.repository,
        );
        jobsSignals = JobsSignals(repo, workClockSignals: workClocks)
          ..setTechnicianEmail('tech@example.com');

        await db.jobOrdersDao.insertAllJobs([
          _makeJob(id: 501, customerName: 'Subscriber One'),
          _makeJob(id: 502, customerName: 'Subscriber Two'),
        ]);
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'banner-501-s1',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 501,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 40)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 20)),
          durationSeconds: 1200,
          pauseReason: WorkClockPauseReasons.breakTime,
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'banner-501-s2',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 501,
          status: WorkClockStatus.running,
          startedAtUtc: nowUtc.subtract(const Duration(seconds: 15)),
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'banner-502-s1',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 502,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 80)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 70)),
          durationSeconds: 600,
          pauseReason: WorkClockPauseReasons.completed,
        ));
        await workClocks.reloadFromLocal();
      });

      addTearDown(() async {
        await _drainWidgetTree(tester);
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          workClocks.dispose();
          await db.close();
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(jobsSignals: jobsSignals),
        ),
      );
      await _pumpUntil(
        tester,
        () async => jobsSignals.activeStartedJob.value?.id == 501,
      );
      await tester.pump(const Duration(milliseconds: 250));

      final bannerTap =
          find.byKey(const ValueKey('active_order_banner_clock_record'));
      expect(bannerTap, findsOneWidget);
      expect(tester.getSize(bannerTap).height, greaterThanOrEqualTo(48));
      expect(
        find.descendant(
          of: bannerTap,
          matching: find.textContaining('Total 20m+'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: bannerTap,
          matching: find.textContaining('2×'),
        ),
        findsOneWidget,
      );

      await tester.tap(bannerTap);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byKey(const ValueKey('order_clock_history_row_banner-501-s1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_banner-501-s2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('order_clock_history_row_banner-502-s1')),
        findsNothing,
      );
    });

    testWidgets(
        '6. 200% text scale at 375x812 in Light and Dark themes renders with zero overflow',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.reset);

      final nowUtc = DateTime.now().toUtc();
      late AppDatabase db;
      late WorkClockSignals workClocks;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
        workClocks = WorkClockSignals(
          WorkClockRepository(
            db.workClockSessionsDao,
            isReplicatedMode: () => false,
          ),
        );
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'a11y-s1',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 801,
          status: WorkClockStatus.completed,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 45)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 25)),
          durationSeconds: 1200,
          pauseReason: WorkClockPauseReasons.waitingForParts,
          startNotes: 'Checked NAP port capacity',
          stopNotes: 'Need longer drop cable',
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'a11y-s2',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 801,
          status: WorkClockStatus.running,
          startedAtUtc: nowUtc.subtract(const Duration(seconds: 20)),
          startNotes: 'Resumed installation',
        ));
        await db.workClockSessionsDao.upsertLocalSession(_makeSession(
          id: 'a11y-s3',
          entityType: WorkClockEntityType.jobOrder,
          entityId: 801,
          status: WorkClockStatus.cancelled,
          startedAtUtc: nowUtc.subtract(const Duration(minutes: 5)),
          stoppedAtUtc: nowUtc.subtract(const Duration(minutes: 4)),
          durationSeconds: 60,
          pauseReason: 'Accidental tap',
        ));
        await workClocks.reloadFromLocal();
      });

      addTearDown(() async {
        await _drainWidgetTree(tester);
        await tester.runAsync(() async {
          workClocks.dispose();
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
              body: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ActiveWorkOrderBanner(
                      orderLabel: 'JO #801 · Subscriber Accessibility',
                      startTime: nowUtc.subtract(const Duration(seconds: 20)),
                      totalCompletedSeconds: 1200,
                      sessionCount: 2,
                      onTapClockRecord: () {},
                      onFinish: () {},
                    ),
                    WorkTimingBar(
                      status: WorkTimingStatus.inProgress,
                      startTime: nowUtc.subtract(const Duration(seconds: 20)),
                      totalCompletedSeconds: 1200,
                      sessionCount: 2,
                      clockRecordKey: const ValueKey('a11y_clock_record'),
                      onTapClockRecord: () {},
                      onFinish: () {},
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: WorkClockCard(
                        entityType: WorkClockEntityType.jobOrder,
                        entityId: 801,
                        orderLabel: 'JO-801 · Subscriber Accessibility',
                        workClockSignals: workClocks,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);

        final cardSummaryTap = find.byKey(
          const ValueKey('work_clock_summary_tap_JOB_ORDER_801'),
        );
        await tester.ensureVisible(cardSummaryTap);
        await tester.pump();
        await tester.tap(cardSummaryTap);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);

        final toggle = find.byKey(
          const ValueKey('order_clock_history_show_cancelled_JOB_ORDER_801'),
        );
        await tester.ensureVisible(toggle);
        await tester.pump();
        await tester.tap(toggle);
        await tester.pump();
        expect(tester.takeException(), isNull);

        final closeBtn = find.text('Close');
        await tester.ensureVisible(closeBtn);
        await tester.pump();
        await tester.tap(closeBtn);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);
      }
    });
  });
}
