// Gene - Nov, 29, 2026: Comprehensive tests verifying Service Order parity with Job Order rules (Start/Finish timing guards, Rescheduled view-only & bottom grouping, Scheduled section header, status change sheet, finished toggle flag, history filters/pagination, and 200% text scale).
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
// Gene - Dec, 13, 2026: import WorkClock v2 models for SO reschedule assertions
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
/*
import 'package:swithfiber_tech_ps/core/database/models/work_timing_entry.dart';
*/
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/location_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/widgets/status_rail_row.dart';
import 'package:swithfiber_tech_ps/core/widgets/work_timing_bar.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart'
    show HistoryRange;
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_history_tile.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_history_view.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_status_change_sheet.dart';

class _RecordingServiceOrdersApi extends ServiceOrdersApi {
  /*
  final List<Map<String, dynamic>> createdTimings = [];
  final List<Map<String, dynamic>> updatedTimings = [];
  */
  final List<Map<String, dynamic>> updatedOrders = [];

  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async => [];

  @override
  Future<ServiceOrderDto?> fetchServiceOrderById(int id) async => null;

  @override
  Future<Map<String, dynamic>?> fetchServiceOrderImages(int id) async => null;

  /*
  @override
  Future<bool> createTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    DateTime? endTime,
    String? idempotencyKey,
  }) async {
    createdTimings.add({
      'joId': joId,
      'techId': techId,
      'startTime': startTime,
      'endTime': endTime,
    });
    return true;
  }

  @override
  Future<bool> updateTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    required DateTime endTime,
    String? idempotencyKey,
  }) async {
    updatedTimings.add({
      'joId': joId,
      'techId': techId,
      'startTime': startTime,
      'endTime': endTime,
    });
    return true;
  }
  */
  // Gene - Dec, 13, 2026: legacy timing overrides removed after Work Clocks v2 migration

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> payload) async {
    updatedOrders.add({'id': id, ...payload});
    return true;
  }
}

class _FixedLocationService extends LocationService {
  final Position? fixed;
  _FixedLocationService(this.fixed);

  @override
  Position? get lastKnownPosition => fixed;

  @override
  Future<Position?> getCurrentPosition({
    Duration timeout = const Duration(seconds: 4),
  }) async =>
      fixed;
}

Position _testPos(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime(2026, 11, 29),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 1,
      heading: 0,
      headingAccuracy: 1,
      speed: 0,
      speedAccuracy: 0,
    );

ServiceOrderDto _makeOrder({
  required int id,
  String fullName = 'Test Subscriber',
  String supportStatus = 'Open',
  String? visitStatus = 'Scheduled',
  String? visitRemarks,
  String concern = 'No Connection',
  String priorityLevel = 'Normal',
  String? city = 'Binangonan',
  String? barangay = 'Batingan',
  String? address = '123 Fiber St',
  String contactNumber = '09170000101',
  String emailAddress = 'subscriber@example.com',
  String? assignedEmail = 'tech@example.com',
  DateTime? startTimestamp,
  DateTime? stopTimestamp,
  DateTime? modifiedDate,
  String? coords = '14.4700, 121.1950',
}) =>
    ServiceOrderDto(
      id: id,
      accountNumber: 'ACC-$id',
      fullName: fullName,
      contactNumber: contactNumber,
      emailAddress: emailAddress,
      address: address ?? '123 Fiber St',
      barangay: barangay,
      city: city,
      supportStatus: supportStatus,
      concern: concern,
      priorityLevel: priorityLevel,
      visitStatus: visitStatus,
      visitRemarks: visitRemarks,
      assignedEmail: assignedEmail,
      startTimestamp: startTimestamp,
      stopTimestamp: stopTimestamp,
      modifiedDate: modifiedDate,
      addressCoordinates: coords,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocationService origLocation;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    DraftStorageService.instance.resetForTesting();
    origLocation = LocationService.instance;
  });

  tearDown(() {
    LocationService.instance = origLocation;
    DraftStorageService.instance.resetForTesting();
  });

  group('1. ServiceOrderDto parity getters', () {
    test('distinguishes scheduled, rescheduled, history, failed, and work lock',
        () {
      final started = DateTime.utc(2026, 11, 29, 8, 0);
      final scheduled = _makeOrder(id: 1, startTimestamp: started);
      expect(scheduled.isOpen, isTrue);
      expect(scheduled.isScheduled, isTrue);
      expect(scheduled.canWork, isTrue);
      expect(scheduled.isRescheduled, isFalse);
      expect(scheduled.isHistory, isFalse);
      expect(scheduled.isWorkUnlocked, isTrue);

      final rescheduled = _makeOrder(
        id: 2,
        visitStatus: 'Rescheduled',
        visitRemarks: 'Bad Weather',
        startTimestamp: started,
      );
      expect(rescheduled.isOpen, isTrue);
      expect(rescheduled.isRescheduled, isTrue);
      expect(rescheduled.isScheduled, isFalse);
      expect(rescheduled.canWork, isFalse);
      expect(rescheduled.isWorkUnlocked, isFalse);

      final done = _makeOrder(
        id: 3,
        supportStatus: 'Resolved',
        visitStatus: 'Done',
        startTimestamp: started,
        stopTimestamp: started.add(const Duration(minutes: 15)),
      );
      expect(done.isOpen, isFalse);
      expect(done.isHistory, isTrue);
      expect(done.canWork, isFalse);
      expect(done.isFailedOrCancelled, isFalse);
      expect(done.isWorkUnlocked, isFalse);

      final failed = _makeOrder(
        id: 4,
        visitStatus: 'Failed',
        startTimestamp: started,
      );
      expect(failed.isHistory, isTrue);
      expect(failed.isFailedOrCancelled, isTrue);
      expect(failed.canWork, isFalse);
      expect(failed.isWorkUnlocked, isFalse);
    });
  });

  group('2. ServiceOrdersSignals guards, status change, and SQL history', () {
    test(
        'startOrder rejects Rescheduled and finished orders; unreadCount excludes both',
        () async {
      final api = _RecordingServiceOrdersApi();
      final signals = ServiceOrdersSignals(
        api: api,
        isReplicatedMode: () => false,
      );
      signals.setTechnicianEmail('tech@example.com');
      addTearDown(signals.dispose);

      final scheduled = _makeOrder(id: 10);
      final rescheduled = _makeOrder(id: 11, visitStatus: 'Rescheduled');
      final done = _makeOrder(
        id: 12,
        visitStatus: 'Done',
        supportStatus: 'Resolved',
      );
      signals.allOrders.value = [scheduled, rescheduled, done];

      expect(signals.scheduledCount.value, 1);
      expect(signals.rescheduledCount.value, 1);
      expect(signals.unreadCount.value, 1);
      expect(signals.isOrderUnread(scheduled), isTrue);
      expect(signals.isOrderUnread(rescheduled), isFalse);
      expect(signals.isOrderUnread(done), isFalse);

      final reschedErr = await signals.startOrder(rescheduled);
      expect(reschedErr, contains('view-only'));
      final doneErr = await signals.startOrder(done);
      expect(doneErr, contains('Finished'));
      /*
      expect(api.createdTimings, isEmpty);
      */
      // Gene - Dec, 13, 2026: verify no v2 clock sessions created on blocked view-only/finished orders
      expect(signals.workClocks.allSessions.value, isEmpty);
    });

    test(
        'changeOrderStatus to Rescheduled auto-finishes active timing and logs history',
        () async {
      final prevUser = AuthSignals.instance.currentUser.value;
      AuthSignals.instance.currentUser.value = UserModel(
        id: 7,
        username: 'tech7',
        fname: 'Tech',
        lname: 'Seven',
        email: 'tech@example.com',
      );
      final db = AppDatabase.forTesting();
      final api = _RecordingServiceOrdersApi();
      final signals = ServiceOrdersSignals(
        api: api,
        dao: db.serviceOrdersDao,
        timingHistory: db.workTimingHistoryDao,
        isReplicatedMode: () => false,
      );
      signals.setTechnicianEmail('tech@example.com');
      addTearDown(() async {
        AuthSignals.instance.currentUser.value = prevUser;
        signals.dispose();
        await db.close();
      });

      final startedAt =
          DateTime.now().toUtc().subtract(const Duration(minutes: 5));
      final order = _makeOrder(
        id: 20,
        visitStatus: 'In Progress',
        startTimestamp: startedAt,
      );
      await db.serviceOrdersDao.insertOrUpdateOrder(order, synced: true);
      await db.workClockSessionsDao.startSession(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: 20,
        userId: 7,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final ok = await signals.changeOrderStatus(
        order,
        visitStatus: 'Rescheduled',
        visitRemarks: 'Customer Requested',
      );
      expect(ok, isTrue);

      final saved = await db.serviceOrdersDao.getOrderById(20);
      expect(saved, isNotNull);
      expect(saved!.isRescheduled, isTrue);
      expect(saved.visitStatus, 'Rescheduled');
      expect(saved.visitRemarks, 'Customer Requested');
      /*
      expect(saved.stopTimestamp, isNotNull);
      expect(saved.stopTimestamp!.isAfter(saved.startTimestamp!), isTrue);
      expect(saved.isTimingInProgress, isFalse);

      final entries = (await db.workTimingHistoryDao.getByUserAndDate(
        orderType: WorkTimingEntry.orderTypeServiceOrder,
      ))
          .where((e) => e.orderId == 20)
          .toList();
      expect(entries, isNotEmpty);
      expect(entries.first.isInProgress, isFalse);
      expect(entries.first.endTime, isNotNull);
      */
      // Gene - Dec, 13, 2026: assert v2 work_clock_sessions completion on SO reschedule
      final sessions = await db.workClockSessionsDao.getOrderSessions(
        entityType: WorkClockEntityType.serviceOrder,
        entityId: 20,
      );
      expect(sessions, hasLength(1));
      expect(sessions.single.status, WorkClockStatus.completed);
      expect(sessions.single.stoppedAtUtc, isNotNull);
      expect(sessions.single.pauseReason, 'Rescheduled');
      expect(sessions.single.stopNotes, 'Customer Requested');
    });

    test(
        'ServiceOrdersDao.getHistoryOrdersPage supports status, city, search, and pagination',
        () async {
      final db = AppDatabase.forTesting();
      addTearDown(db.close);

      final baseTime = DateTime.utc(2026, 11, 29, 10, 0);
      for (var i = 1; i <= 55; i++) {
        final isFailed = i <= 5;
        await db.serviceOrdersDao.insertOrUpdateOrder(
          _makeOrder(
            id: 1000 + i,
            fullName: 'History User $i',
            city: i.isEven ? 'Binangonan' : 'Taytay',
            visitStatus: isFailed ? 'Failed' : 'Done',
            supportStatus: isFailed ? 'Closed' : 'Resolved',
            modifiedDate: baseTime.subtract(Duration(hours: i)),
          ),
          synced: true,
        );
      }

      final page1 = await db.serviceOrdersDao.getHistoryOrdersPage(
        limit: 50,
        offset: 0,
        technicianEmail: 'tech@example.com',
      );
      final page2 = await db.serviceOrdersDao.getHistoryOrdersPage(
        limit: 50,
        offset: 50,
        technicianEmail: 'tech@example.com',
      );
      expect(page1.length, 50);
      expect(page2.length, 5);

      final failedOnly = await db.serviceOrdersDao.getHistoryOrdersPage(
        limit: 50,
        offset: 0,
        technicianEmail: 'tech@example.com',
        statusFilter: 'failed',
      );
      expect(failedOnly.length, 5);
      expect(failedOnly.every((o) => o.isFailedOrCancelled), isTrue);

      final citySearch = await db.serviceOrdersDao.getHistoryOrdersPage(
        limit: 50,
        offset: 0,
        technicianEmail: 'tech@example.com',
        city: 'Taytay',
        search: 'SO-1003',
      );
      expect(citySearch.length, 1);
      expect(citySearch.single.id, 1003);
    });

    test('historyOrders filters by status, date range, city, and search', () {
      final now = DateTime(2026, 11, 29, 12, 0);
      final signals = ServiceOrdersSignals(
        api: _RecordingServiceOrdersApi(),
        isReplicatedMode: () => false,
        clock: () => now,
      );
      signals.setTechnicianEmail('tech@example.com');
      addTearDown(signals.dispose);

      signals.allOrders.value = [
        _makeOrder(
          id: 301,
          fullName: 'Done Today',
          city: 'Binangonan',
          visitStatus: 'Done',
          supportStatus: 'Resolved',
          modifiedDate: DateTime(2026, 11, 29, 9, 0),
        ),
        _makeOrder(
          id: 302,
          fullName: 'Failed Earlier',
          city: 'Taytay',
          visitStatus: 'Failed',
          supportStatus: 'Closed',
          modifiedDate: DateTime(2026, 11, 20, 9, 0),
        ),
      ];

      expect(signals.historyTotalCount.value, 2);
      expect(signals.historyDoneCount.value, 1);
      expect(signals.historyFailedCount.value, 1);
      expect(signals.historyThisWeekCount.value, 1);
      expect(signals.doneTodayCount.value, 1);

      signals.setHistoryStatus(ServiceOrderHistoryStatusFilter.failed);
      expect(signals.historyOrders.value.map((o) => o.id), [302]);

      signals.setHistoryStatus(ServiceOrderHistoryStatusFilter.all);
      signals.setHistoryRange(HistoryRange.today);
      expect(signals.historyOrders.value.map((o) => o.id), [301]);

      signals.setHistoryRange(HistoryRange.all);
      signals.setHistoryCity('Taytay');
      expect(signals.historyOrders.value.map((o) => o.id), [302]);

      signals.clearHistoryFilters();
      signals.setHistorySearch('SO-0301');
      expect(signals.historyOrders.value.map((o) => o.id), [301]);
    });
  });

  group(
      '3. ServiceOrdersScreen list grouping, Rescheduled rules, and Finished flag',
      () {
    testWidgets(
        'renders Scheduled section above Rescheduled bottom section in Priority & Nearest, unlocks Rescheduled view-only, and switches to Finished history tiles',
        (tester) async {
      LocationService.instance = _FixedLocationService(_testPos(14.47, 121.19));
      final db = AppDatabase.forTesting();
      final api = _RecordingServiceOrdersApi();
      final signals = ServiceOrdersSignals(
        api: api,
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      );
      signals.setTechnicianEmail('tech@example.com');
      addTearDown(() async {
        signals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertAllOrders([
          _makeOrder(
            id: 401,
            fullName: 'Scheduled Repair',
            visitStatus: 'Scheduled',
            coords: '14.48, 121.19',
          ),
          _makeOrder(
            id: 402,
            fullName: 'Rescheduled Repair',
            visitStatus: 'Rescheduled',
            visitRemarks: 'No Available Slot',
            priorityLevel: 'Urgent',
            coords: '14.4701, 121.19',
          ),
          _makeOrder(
            id: 403,
            fullName: 'Finished Repair',
            visitStatus: 'Done',
            supportStatus: 'Resolved',
            startTimestamp: DateTime.utc(2026, 11, 28, 8, 0),
            stopTimestamp: DateTime.utc(2026, 11, 28, 8, 30),
            modifiedDate: DateTime.utc(2026, 11, 28, 8, 30),
          ),
        ], synced: true);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(402, 1400);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: ServiceOrdersScreen(signals: signals),
      ));
      await tester.pumpAndSettle();

      // Scheduled section sits above Scheduled card, which sits above Rescheduled header & card.
      final schedHeaderY = tester
          .getTopLeft(
            find.byKey(const ValueKey('service_orders_scheduled_group_header')),
          )
          .dy;
      final schedCardY = tester
          .getTopLeft(find.byKey(const ValueKey('service_order_row_401')))
          .dy;
      final reschedHeaderY = tester
          .getTopLeft(
            find.byKey(
                const ValueKey('service_orders_rescheduled_group_header')),
          )
          .dy;
      final reschedCardY = tester
          .getTopLeft(find.byKey(const ValueKey('service_order_row_402')))
          .dy;

      expect(schedHeaderY, lessThan(schedCardY));
      expect(schedCardY, lessThan(reschedHeaderY));
      expect(reschedHeaderY, lessThan(reschedCardY));

      // Switch to Nearest sort -> Rescheduled ticket (402, closer) STILL stays at bottom!
      await tester.tap(find.byKey(const ValueKey('repairs_sort_nearest')));
      await tester.pumpAndSettle();
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('service_order_row_401')))
            .dy,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('service_order_row_402')))
              .dy,
        ),
      );

      /*
      // Rescheduled card: no Start button, no NEW tag, Navigate/Call/SMS/Details enabled, > locked.
      expect(find.byKey(const ValueKey('service_order_start_button_402')),
          findsNothing);
      expect(find.byKey(const ValueKey('service_order_new_tag_402')),
          findsNothing);
      expect(find.byKey(const ValueKey('service_order_new_tag_401')),
          findsOneWidget);
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('service_order_card_tap_402')),
            )
            .onTap,
        isNull,
      );
      expect(
        tester
            .widget<StatusRailAction>(
              find.byKey(const ValueKey('so_action_details_402')),
            )
            .onTap,
        isNotNull,
      );

      // Scheduled card: Details is locked until Start.
      expect(
        tester
            .widget<StatusRailAction>(
              find.byKey(const ValueKey('so_action_details_401')),
            )
            .onTap,
        isNull,
      );

      // Open Rescheduled Details via DETAILS button -> view-only banner, no lock banner, no StickyActionBar.
      await tester
          .ensureVisible(find.byKey(const ValueKey('so_action_details_402')));
      await tester.tap(find.byKey(const ValueKey('so_action_details_402')));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceOrderDetailScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_rescheduled_banner')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_timing_lock_banner')),
          findsNothing);
      expect(find.text('Complete service order'), findsNothing);
      expect(find.byKey(const ValueKey('service_order_status_change')),
          findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      */
      // Gene - Dec, 8, 2026: Rescheduled card locks Navigate, Call, SMS, Details, and > while still letting techs expand inline details.
      expect(find.byKey(const ValueKey('service_order_start_button_402')),
          findsNothing);
      expect(find.byKey(const ValueKey('service_order_new_tag_402')),
          findsNothing);
      expect(find.byKey(const ValueKey('service_order_new_tag_401')),
          findsOneWidget);
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('service_order_card_tap_402')),
            )
            .onTap,
        isNull,
      );
      for (final actionKey in const [
        'so_action_navigate_402',
        'so_action_call_402',
        'so_action_sms_402',
        'so_action_details_402',
      ]) {
        expect(
          tester.widget<StatusRailAction>(find.byKey(ValueKey(actionKey))).onTap,
          isNull,
          reason: '$actionKey must be disabled on Rescheduled SO 402',
        );
      }

      // Scheduled card: Details is locked until Start.
      expect(
        tester
            .widget<StatusRailAction>(
              find.byKey(const ValueKey('so_action_details_401')),
            )
            .onTap,
        isNull,
      );

      // Expanding Rescheduled SO 402 reveals inline plant specs while keeping address and contact hidden.
      await tester.ensureVisible(
          find.byKey(const ValueKey('service_order_expand_toggle_402')));
      await tester
          .tap(find.byKey(const ValueKey('service_order_expand_toggle_402')));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceOrderDetailScreen), findsNothing);
      /*
      expect(find.textContaining('123 Fiber St'), findsWidgets);
      expect(find.text('09170000101'), findsOneWidget);
      */
      // Gene - Dec, 12, 2026: rescheduled SO hides street address, phone, and email until started
      expect(find.textContaining('123 Fiber St'), findsNothing);
      expect(find.text('09170000101'), findsNothing);
      expect(find.text('subscriber@example.com'), findsNothing);
      expect(
        find.byKey(const ValueKey('service_order_contact_locked_402')),
        findsOneWidget,
      );

      // Toggle "Show finished service orders" flag.
      final finishedSwitch =
          find.byKey(const ValueKey('repairs_show_finished_switch'));
      expect(finishedSwitch, findsOneWidget);
      expect(find.text('Show finished service orders'), findsOneWidget);
      await tester.tap(finishedSwitch);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();

      expect(find.byType(ServiceOrderHistoryView), findsOneWidget);
      expect(find.byType(ServiceOrderHistoryTile), findsOneWidget);
      expect(find.text('Finished Repair'), findsOneWidget);
      // Finished orders must NEVER show Start Again or WorkTimingBar.
      expect(find.text('Start Again'), findsNothing);
      expect(find.byType(WorkTimingBar), findsNothing);

      // Tap finished tile -> opens readOnly ServiceOrderDetailScreen with view-only banner and no interactive actions.
      await tester.tap(find.byType(ServiceOrderHistoryTile));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceOrderDetailScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_view_only_banner')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_timing_lock_banner')),
          findsNothing);
      expect(find.text('Complete service order'), findsNothing);
      expect(find.byKey(const ValueKey('service_order_status_change')),
          findsNothing);
      // Gene - Dec, 8, 2026: finished service order detail screen hides share, SMS, copy address, navigate, call, and NAP pole actions
      for (final hiddenKey in const [
        'service_order_share_report_button',
        'service_order_detail_sms_button',
        'service_order_copy_address_button',
        'service_order_detail_navigate_button',
        'service_order_detail_call_button',
        'service_order_open_nap_pole_button',
      ]) {
        expect(
          find.byKey(ValueKey(hiddenKey)),
          findsNothing,
          reason: '$hiddenKey must stay hidden on Finished SO 403',
        );
      }
    });
  });

  group('4. ServiceOrderDetailScreen workflow & status change parity', () {
    testWidgets(
        'started Service Order opens ServiceOrderStatusChangeSheet, marks Rescheduled with reason, finishes timing, and locks editing',
        (tester) async {
      final db = AppDatabase.forTesting();
      final api = _RecordingServiceOrdersApi();
      final signals = ServiceOrdersSignals(
        api: api,
        dao: db.serviceOrdersDao,
        timingHistory: db.workTimingHistoryDao,
        isReplicatedMode: () => false,
      );
      signals.setTechnicianEmail('tech@example.com');
      addTearDown(() async {
        signals.dispose();
        await db.close();
      });

      final startedAt =
          DateTime.now().toUtc().subtract(const Duration(minutes: 3));
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(
          _makeOrder(
            id: 501,
            fullName: 'Active Subscriber',
            visitStatus: 'Scheduled',
            startTimestamp: startedAt,
          ),
          synced: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(402, 1000);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: ServiceOrderDetailScreen(orderId: 501, signals: signals),
      ));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();

      // Contact info, SMS, and Copy Address are visible on Subscriber Card.
      expect(find.text('09170000101'), findsOneWidget);
      expect(find.text('subscriber@example.com'), findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_detail_sms_button')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_copy_address_button')),
          findsOneWidget);

      // Scroll to Workflow & Status card and tap Change.
      final changeBtn =
          find.byKey(const ValueKey('service_order_status_change'));
      await tester.scrollUntilVisible(
        changeBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(changeBtn);
      await tester.pumpAndSettle();

      expect(find.byType(ServiceOrderStatusChangeSheet), findsOneWidget);

      // Select Rescheduled -> check Who Visited + Onsite Remarks -> Save.
      await tester
          .tap(find.byKey(const ValueKey('so_status_option_rescheduled')));
      await tester.pumpAndSettle();
      /*
      expect(find.byKey(const ValueKey('so_status_remarks_field')),
          findsOneWidget);

      final saveBtn = find.byKey(const ValueKey('so_status_change_save'));
      expect(tester.widget<ElevatedButton>(saveBtn).onPressed, isNull);

      await tester
          .tap(find.byKey(const ValueKey('so_status_reason_Not Available')));
      await tester.pumpAndSettle();
      expect(tester.widget<ElevatedButton>(saveBtn).onPressed, isNotNull);
      */
      // Gene - Dec, 15, 2026: verify Status Remarks list is replaced by Who Visited and Onsite Remarks
      expect(find.byKey(const ValueKey('so_status_remarks_field')),
          findsNothing);
      final visitByField =
          find.byKey(const ValueKey('so_status_visit_by_field'));
      final onsiteRemarksField =
          find.byKey(const ValueKey('so_status_onsite_remarks_field'));
      expect(visitByField, findsOneWidget);
      expect(onsiteRemarksField, findsOneWidget);

      final saveBtn = find.byKey(const ValueKey('so_status_change_save'));
      expect(tester.widget<ElevatedButton>(saveBtn).onPressed, isNull);

      await tester.enterText(onsiteRemarksField, 'Customer not home');
      await tester.pumpAndSettle();
      expect(tester.widget<ElevatedButton>(saveBtn).onPressed, isNotNull);

      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        final busy = signals.isSyncing.value ||
            (signals.syncWorker?.isSyncing.value ?? false);
        if (api.updatedOrders.isNotEmpty && !busy) break;
      }
      await tester.pumpAndSettle();
      final reschedRow =
          await tester.runAsync(() => db.serviceOrdersDao.getOrderById(501));
      expect(reschedRow?.visitBy, 'tech@example.com');
      expect(reschedRow?.visitRemarks, 'Customer not home');

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('service_order_rescheduled_banner')),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Now Rescheduled banner is visible, Change button and StickyActionBar are gone.
      expect(find.byKey(const ValueKey('service_order_rescheduled_banner')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('service_order_status_change')),
          findsNothing);
      expect(find.text('Complete service order'), findsNothing);
      // Gene - Dec, 12, 2026: rescheduling hides address, phone, and email immediately
      expect(find.textContaining('123 Fiber St'), findsNothing);
      expect(find.text('09170000101'), findsNothing);
      expect(find.text('subscriber@example.com'), findsNothing);
      expect(
        find.byKey(const ValueKey('service_order_detail_contact_locked')),
        findsOneWidget,
      );
    });
  });

  group('5. 200% text scale overflow guard', () {
    testWidgets(
        'ServiceOrdersScreen (Scheduled + Rescheduled + Finished switch + HistoryView) has zero overflow at 200% text scale',
        (tester) async {
      final signals = ServiceOrdersSignals(
        api: _RecordingServiceOrdersApi(),
        isReplicatedMode: () => false,
      );
      signals.setTechnicianEmail('tech@example.com');
      addTearDown(signals.dispose);

      signals.allOrders.value = [
        _makeOrder(id: 601, fullName: 'Active Two Hundred'),
        _makeOrder(
          id: 602,
          fullName: 'Resched Two Hundred',
          visitStatus: 'Rescheduled',
          visitRemarks: 'Bad Weather',
        ),
        _makeOrder(
          id: 603,
          fullName: 'Done Two Hundred',
          visitStatus: 'Done',
          supportStatus: 'Resolved',
          modifiedDate: DateTime(2026, 11, 29, 9, 0),
        ),
      ];

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(402, 915);
      addTearDown(tester.view.reset);

      final errors = <String>[];
      final origOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details.exceptionAsString());
      };

      try {
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: ServiceOrdersScreen(signals: signals),
          ),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester
            .tap(find.byKey(const ValueKey('repairs_show_finished_switch')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      } finally {
        FlutterError.onError = origOnError;
      }

      final overflows = errors.where((e) => e.contains('overflowed')).toList();
      final otherErrors =
          errors.where((e) => !e.contains('overflowed')).toList();
      expect(find.byType(ServiceOrderHistoryView), findsOneWidget);
      expect(overflows, isEmpty, reason: overflows.join('\n'));
      expect(otherErrors, isEmpty, reason: otherErrors.join('\n'));
    });

    testWidgets(
        'ServiceOrderDetailScreen (Rescheduled & Finished view-only) has zero overflow at 200% text scale',
        (tester) async {
      final signals = ServiceOrdersSignals(
        api: _RecordingServiceOrdersApi(),
        isReplicatedMode: () => false,
      );
      addTearDown(signals.dispose);

      final resched = _makeOrder(
        id: 701,
        fullName: 'Rescheduled Long Subscriber Name',
        visitStatus: 'Rescheduled',
        visitRemarks: 'Customer Requested',
      );
      final done = _makeOrder(
        id: 702,
        fullName: 'Finished Long Subscriber Name',
        visitStatus: 'Done',
        supportStatus: 'Resolved',
      );
      signals.allOrders.value = [resched, done];

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(402, 915);
      addTearDown(tester.view.reset);

      final errors = <String>[];
      final origOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details.exceptionAsString());
      };

      try {
        for (final id in [701, 702]) {
          await tester.pumpWidget(MaterialApp(
            theme: AppTheme.lightTheme,
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: ServiceOrderDetailScreen(
                key: ValueKey('detail_200_$id'),
                orderId: id,
                signals: signals,
                readOnly: id == 702,
              ),
            ),
          ));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        }
      } finally {
        FlutterError.onError = origOnError;
      }

      final overflows = errors.where((e) => e.contains('overflowed')).toList();
      final otherErrors =
          errors.where((e) => !e.contains('overflowed')).toList();
      expect(overflows, isEmpty, reason: overflows.join('\n'));
      expect(otherErrors, isEmpty, reason: otherErrors.join('\n'));
    });
  });
}
