// Gene - Dec, 8, 2026: security and view-only tests for Rescheduled/Completed Job Orders, Service Orders, map popups, EXIF viewer, RADIUS toggle, signal/repository tamper guards, and logout PII cache wipes
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
// Gene - Dec, 13, 2026: import WorkClockEntityType and WorkClockStatus for v2 clock assertions
import 'package:swithfiber_tech_ps/core/database/models/work_clock_session.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/exif_service.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/remote_photo_cache_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/widgets/status_rail_row.dart';
import 'package:swithfiber_tech_ps/core/widgets/sticky_action_bar.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/services/auth_service.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/diagnostics/widgets/radius_connection_card.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/job_card.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/job_history_tile.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/job_history_view.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/jobs_map_view.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/models/lcp_nap_model.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/repositories/lcp_nap_repository.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/signals/lcp_nap_signals.dart';
import 'package:swithfiber_tech_ps/features/reports/screens/create_report_screen.dart';
import 'package:swithfiber_tech_ps/features/reports/signals/report_signals.dart';
import 'package:swithfiber_tech_ps/features/reports/widgets/photo_capture_tile.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_card.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_site_photos_card.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_orders_map_view.dart';
import 'package:swithfiber_tech_ps/features/shell/technician_shell.dart';

class _RecordingJobsApi extends JobOrdersApi {
  final List<Map<String, dynamic>> updates = [];
  /*
  final List<Map<String, dynamic>> timingUpdates = [];
  */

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

  /*
  @override
  Future<void> updateTiming({
    required int joId,
    required String techId,
    required DateTime startTime,
    required DateTime endTime,
    String? idempotencyKey,
  }) async {
    timingUpdates.add({
      'joId': joId,
      'techId': techId,
      'startTime': startTime,
      'endTime': endTime,
    });
  }
  */
  // Gene - Dec, 13, 2026: legacy updateTiming override removed after Work Clocks v2 migration
}

class _RecordingServiceApi extends ServiceOrdersApi {
  final List<Map<String, dynamic>> updatedOrders = [];
  /*
  final List<Map<String, dynamic>> updatedTimings = [];
  */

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

  /*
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
  // Gene - Dec, 13, 2026: legacy updateTiming override removed after Work Clocks v2 migration
}

class _FakeAuthService extends AuthService {
  bool loggedOut = false;

  @override
  Future<void> logout() async {
    loggedOut = true;
  }
}

class _StubHttpAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) onRequest;

  _StubHttpAdapter(this.onRequest);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      onRequest(options);

  @override
  void close({bool force = false}) {}
}

JobOrderDto _makeJob({
  required int id,
  String ticketNumber = 'SF-2026-0900',
  String customerName = 'Ana Subscriber',
  String status = 'Scheduled',
  String? onsiteStatus = 'Scheduled',
  String? statusRemarks,
  String? contactNumber = '09171234567',
  String? subscriberEmail = 'ana@example.com',
  String? address = 'Lot 9, Fiber St',
  String? username = 'sub900',
  String? nap = 'NAP-01',
  String? lcp = 'LCP 01',
  String? port = 'PORT 001',
  String? assignedEmail = 'tech@example.com',
  DateTime? startTimeStamp,
  DateTime? endTimeStamp,
  DateTime? dateInstalled,
  String? rawJson,
}) {
  return JobOrderDto(
    id: id,
    ticketNumber: ticketNumber,
    customerName: customerName,
    address: address ?? 'Lot 9, Fiber St',
    barangay: 'San Roque',
    city: 'Binangonan',
    contactNumber: contactNumber,
    subscriberEmail: subscriberEmail,
    status: status,
    onsiteStatus: onsiteStatus,
    statusRemarks: statusRemarks,
    username: username,
    nap: nap,
    lcp: lcp,
    port: port,
    assignedEmail: assignedEmail,
    startTimeStamp: startTimeStamp,
    endTimeStamp: endTimeStamp,
    dateInstalled: dateInstalled,
    rawJson: rawJson ??
        '{"id":$id,"status":"$status","onsite_status":"${onsiteStatus ?? ''}","coordinates":"14.4700, 121.1950"}',
    isSynced: true,
    updatedAt: DateTime.utc(2026, 12, 8, 9, 0),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    JobOrderDto.clearMemoryCaches();
    DraftStorageService.instance.resetForTesting();
    RemotePhotoCacheService.instance.setCacheDirectoryForTesting(null);
    PhotoStorageService.instance.setDirectoryForTesting(null);
  });

  tearDown(() {
    JobOrderDto.clearMemoryCaches();
    DraftStorageService.instance.resetForTesting();
    RemotePhotoCacheService.instance.setCacheDirectoryForTesting(null);
    PhotoStorageService.instance.setDirectoryForTesting(null);
  });

  group('1. Rescheduled Job Order list and JobCard locks', () {
    testWidgets(
        'Rescheduled and onsite-Reschedule JOs disable Navigate/Call/SMS/Details/Copy but allow expand',
        (tester) async {
      final db = AppDatabase.forTesting();
      final repo = JobRepository(db.jobOrdersDao, api: _RecordingJobsApi());
      final jobsSignals = JobsSignals(repo);
      final openedDetails = <int>[];
      final openedReports = <int>[];

      addTearDown(() async {
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertAllJobs([
          _makeJob(
            id: 501,
            ticketNumber: 'SF-2026-0501',
            customerName: 'Rescheduled Status User',
            status: 'Rescheduled',
            onsiteStatus: 'Reschedule',
            statusRemarks: 'No Available Slot',
            contactNumber: '09171110501',
            subscriberEmail: 'sub501@example.com',
          ),
          _makeJob(
            id: 502,
            ticketNumber: 'SF-2026-0502',
            customerName: 'Onsite Reschedule Exception',
            status: 'Scheduled',
            onsiteStatus: 'Reschedule',
            statusRemarks: 'Customer requested later date',
            contactNumber: '09171110502',
            subscriberEmail: 'sub502@example.com',
          ),
        ], synced: true);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 1400);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: JobOrdersScreen(
          jobsSignals: jobsSignals,
          onSelectJobForDetails: (job) => openedDetails.add(job.id),
          onSelectJobForReport: (job) => openedReports.add(job.id),
        ),
      ));
      await tester.pumpAndSettle();

      for (final id in [501, 502]) {
        expect(find.byKey(ValueKey('job_start_button_$id')), findsNothing);
        for (final keyName in [
          'job_action_navigate_$id',
          'job_action_call_$id',
          'job_action_sms_$id',
          'job_action_details_$id',
        ]) {
          expect(
            tester.widget<StatusRailAction>(find.byKey(ValueKey(keyName))).onTap,
            isNull,
            reason: '$keyName must be disabled for view-only JO $id',
          );
        }

        expect(
          tester
              .widget<InkWell>(find.byKey(ValueKey('job_report_shortcut_$id')))
              .onTap,
          isNull,
          reason: 'Trailing chevron must stay locked for JO $id',
        );

        // Expand card to verify plant info shows while address, phone, email, and Copy stay hidden.
        await tester.ensureVisible(find.byKey(ValueKey('job_expand_toggle_$id')));
        await tester.tap(find.byKey(ValueKey('job_expand_toggle_$id')));
        await tester.pumpAndSettle();

        expect(find.byType(JobOrderDetailScreen), findsNothing);
        /*
        expect(find.text('09171110$id'), findsOneWidget);
        expect(find.text('sub$id@example.com'), findsOneWidget);

        final copyButton = tester
            .widget<IconButton>(find.byKey(ValueKey('job_copy_contact_$id')));
        expect(copyButton.onPressed, isNull,
            reason: 'Copy contact button must be disabled on JO $id');
        */
        // Gene - Dec, 12, 2026: rescheduled JOs hide address, phone, email, and Copy button even when expanded
        expect(find.textContaining('Lot 9, Fiber St'), findsNothing);
        expect(find.text('09171110$id'), findsNothing);
        expect(find.text('sub$id@example.com'), findsNothing);
        expect(find.byKey(ValueKey('job_copy_contact_$id')), findsNothing);
        expect(find.byKey(ValueKey('job_contact_locked_$id')), findsOneWidget);
      }

      // Tapping disabled Details and trailing chevron must not invoke navigation.
      await tester.tap(find.byKey(const ValueKey('job_action_details_501')),
          warnIfMissed: false);
      await tester.tap(find.byKey(const ValueKey('job_report_shortcut_501')),
          warnIfMissed: false);
      await tester.pump();

      expect(openedDetails, isEmpty);
      expect(openedReports, isEmpty);
      expect(find.byType(JobOrderDetailScreen), findsNothing);
    });

    testWidgets(
        'JobCard disables card tap, Directions, and Call for Rescheduled and Completed JOs',
        (tester) async {
      var tapped = false;
      final rescheduledJob = _makeJob(
        id: 503,
        ticketNumber: 'SF-2026-0503',
        customerName: 'Card Rescheduled',
        status: 'Rescheduled',
      );
      final completedJob = _makeJob(
        id: 504,
        ticketNumber: 'SF-2026-0504',
        customerName: 'Card Completed',
        status: 'Completed',
        dateInstalled: DateTime.utc(2026, 12, 8),
      );

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              JobCard(job: rescheduledJob, onTap: () => tapped = true),
              JobCard(job: completedJob, onTap: () => tapped = true),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      for (final inkWell
          in tester.widgetList<InkWell>(find.byType(InkWell))) {
        expect(inkWell.onTap, isNull);
      }

      for (final directionsText in tester.widgetList<GestureDetector>(
        find.ancestor(
          of: find.text('Directions'),
          matching: find.byType(GestureDetector),
        ),
      )) {
        expect(directionsText.onTap, isNull);
      }

      for (final callText in tester.widgetList<GestureDetector>(
        find.ancestor(
          of: find.text('Call'),
          matching: find.byType(GestureDetector),
        ),
      )) {
        expect(callText.onTap, isNull);
      }

      await tester.tap(find.text('Card Rescheduled'), warnIfMissed: false);
      expect(tapped, isFalse);

      // Gene - Dec, 12, 2026: JobCard hides street address and phone on rescheduled and completed jobs
      expect(find.textContaining('Lot 9, Fiber St'), findsNothing);
      expect(find.text('09171234567'), findsNothing);
      expect(find.byKey(const ValueKey('job_card_contact_locked_503')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('job_card_contact_locked_504')),
          findsOneWidget);
    });
  });

  group('2. Completed/History and Rescheduled detail screen locks', () {
    testWidgets(
        'Opening Completed JO from JobHistoryView locks all interactive actions and passes 200% text scale',
        (tester) async {
      final db = AppDatabase.forTesting();
      final repo = JobRepository(db.jobOrdersDao, api: _RecordingJobsApi());
      final jobsSignals = JobsSignals(repo);
      final lcpSignals =
          LcpNapSignals(LcpNapRepository(db.lcpNapLocationsDao, null, () => false));
      const techEmail = 'tech@example.com';

      addTearDown(() async {
        await jobsSignals.dispose();
        await lcpSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.lcpNapLocationsDao.insertOrUpdateLocation(LcpNapDto(
          id: 1,
          lcp: 'LCP 01',
          nap: 'NAP-01',
          lcpNap: 'LCP 01 - NAP-01',
          coordinates: '14.4700, 121.1950',
        ));
        await db.jobOrdersDao.insertOrUpdateJob(
          _makeJob(
            id: 510,
            ticketNumber: 'SF-2026-0510',
            customerName: 'Completed Subscriber',
            status: 'Completed',
            onsiteStatus: 'Done',
            assignedEmail: techEmail,
            dateInstalled: DateTime.utc(2026, 12, 7, 10, 0),
          ),
          synced: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      jobsSignals.setTechnicianEmail(techEmail);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: JobHistoryView(jobsSignals: jobsSignals),
        ),
      ));
      await tester.pumpAndSettle();

      // Gene - Dec, 12, 2026: JobHistoryTile omits street address while keeping barangay/city
      expect(find.textContaining('Lot 9, Fiber St'), findsNothing);

      await tester.tap(find.byType(JobHistoryTile));
      await tester.pumpAndSettle();

      expect(find.byType(JobOrderDetailScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('job_detail_locked_banner')),
          findsOneWidget);
      // Gene - Dec, 12, 2026: completed JO detail hides address, phone, and email
      expect(find.textContaining('Lot 9, Fiber St'), findsNothing);
      expect(find.textContaining('09171234567'), findsNothing);
      expect(find.text('ana@example.com'), findsNothing);
      expect(
        find.byKey(const ValueKey('job_detail_contact_locked')),
        findsOneWidget,
      );

      for (final hiddenKey in const [
        'appbar_edit_report_button',
        'job_detail_copy_summary_button',
        'job_detail_sms_button',
        'job_detail_copy_address_button',
        'job_status_change',
        'open_nap_pole_button',
        'edit_completion_report_button',
      ]) {
        expect(
          find.byKey(ValueKey(hiddenKey)),
          findsNothing,
          reason: '$hiddenKey must stay hidden on completed JO detail',
        );
      }
      expect(find.byType(StickyActionBar), findsNothing);

      // Scroll to RadiusConnectionCard (inside lazy ListView) and check readOnly.
      final jobDetailScroll = find
          .descendant(
            of: find.byType(JobOrderDetailScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byType(RadiusConnectionCard),
        300,
        scrollable: jobDetailScroll,
      );
      await tester.pumpAndSettle();
      final radiusCard = tester
          .widget<RadiusConnectionCard>(find.byType(RadiusConnectionCard));
      expect(radiusCard.readOnly, isTrue);

      // Verify locked JobOrderDetailScreen and ServiceOrderDetailScreen at 200% text scale.
      final soSignals = ServiceOrdersSignals(
        api: _RecordingServiceApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      );
      addTearDown(soSignals.dispose);
      soSignals.setTechnicianEmail(techEmail);

      final finishedOrder = ServiceOrderDto(
        id: 511,
        accountNumber: 'ACC-511',
        fullName: 'Finished Service User',
        contactNumber: '09171230511',
        emailAddress: 'fin511@example.com',
        address: 'Lot 511, Fiber St',
        concern: 'LOS',
        supportStatus: 'Resolved',
        visitStatus: 'Done',
        assignedEmail: techEmail,
        username: 'sub511',
        startTimestamp: DateTime.utc(2026, 12, 7, 8, 0),
        stopTimestamp: DateTime.utc(2026, 12, 7, 9, 0),
      );

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrderDetailScreen(
            jobId: 510,
            jobsSignals: jobsSignals,
            lcpNapSignals: lcpSignals,
            readOnly: true,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Gene - Dec, 12, 2026: readOnly completed JO detail hides address, phone, and email at 200% text scale
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('job_detail_contact_locked')),
        200,
        scrollable: find
            .descendant(
              of: find.byType(JobOrderDetailScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Lot 9, Fiber St'), findsNothing);
      expect(find.textContaining('09171234567'), findsNothing);
      expect(find.text('ana@example.com'), findsNothing);
      expect(
        find.byKey(const ValueKey('job_detail_contact_locked')),
        findsOneWidget,
      );

      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(
            orderId: 511,
            signals: soSignals,
            lcpNapSignals: lcpSignals,
            readOnly: true,
            initialOrder: finishedOrder,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Gene - Dec, 12, 2026: readOnly finished SO detail hides address, phone, and email
      expect(find.textContaining('Lot 511, Fiber St'), findsNothing);
      expect(find.text('09171230511'), findsNothing);
      expect(find.text('fin511@example.com'), findsNothing);
      expect(
        find.byKey(const ValueKey('service_order_detail_contact_locked')),
        findsOneWidget,
      );
      final soDetailScroll = find
          .descendant(
            of: find.byType(ServiceOrderDetailScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      // Gene - Dec, 14, 2026: scroll to lightweight RADIUS username card and check readOnly + removed connection card
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('service_order_radius_username_banner')),
        300,
        scrollable: soDetailScroll,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('service_order_radius_username_banner')),
        findsOneWidget,
      );
      expect(find.text('RADIUS Username'), findsOneWidget);
      expect(find.text('sub511'), findsOneWidget);
      final roCopyBtn = tester.widget<IconButton>(
        find.byKey(const ValueKey('service_order_copy_radius_username_button')),
      );
      expect(roCopyBtn.onPressed, isNull);
      // Gene - Dec, 14, 2026: verify RadiusConnectionCard is no longer shown on ServiceOrderDetailScreen
      /*
      await tester.scrollUntilVisible(
        find.byType(RadiusConnectionCard),
        300,
        scrollable: soDetailScroll,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<RadiusConnectionCard>(find.byType(RadiusConnectionCard))
            .readOnly,
        isTrue,
      );
      */
      await tester.scrollUntilVisible(
        find.text('Materials Consumed On-Site'),
        300,
        scrollable: soDetailScroll,
      );
      await tester.pumpAndSettle();
      expect(find.byType(RadiusConnectionCard), findsNothing);
      expect(find.text('RADIUS PPPoE Connection'), findsNothing);
    });
  });

  group('3. Map popups, Photo EXIF viewer, and RadiusConnectionCard', () {
    testWidgets(
        'JobsMapView and ServiceOrdersMapView disable Open Ticket and Navigate on Rescheduled orders',
        (tester) async {
      final db = AppDatabase.forTesting();
      final repo = JobRepository(db.jobOrdersDao, api: _RecordingJobsApi());
      final jobsSignals = JobsSignals(repo);
      final soSignals = ServiceOrdersSignals(
        api: _RecordingServiceApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      );
      var openedJob = false;
      var openedOrder = false;

      addTearDown(() async {
        await jobsSignals.dispose();
        soSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          _makeJob(
            id: 520,
            ticketNumber: 'SF-2026-0520',
            customerName: 'Map Rescheduled Job',
            status: 'Rescheduled',
            onsiteStatus: 'Reschedule',
          ),
          synced: true,
        );
        await db.serviceOrdersDao.insertOrUpdateOrder(
          const ServiceOrderDto(
            id: 521,
            accountNumber: 'ACC-521',
            fullName: 'Map Rescheduled Repair',
            contactNumber: '09171230521',
            emailAddress: 'map521@example.com',
            address: 'Lot 521, Fiber St',
            concern: 'Slow Speed',
            supportStatus: 'Open',
            visitStatus: 'Rescheduled',
            addressCoordinates: '14.4700, 121.1950',
          ),
          synced: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: JobsMapView(
            jobsSignals: jobsSignals,
            onOpenJob: (_) => openedJob = true,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('SF-2026-0520'));
      await tester.pump();

      expect(find.text('Rescheduled (locked)'), findsOneWidget);
      // Gene - Dec, 12, 2026: JobsMapView popup hides street address on locked jobs
      expect(find.textContaining('Lot 9, Fiber St'), findsNothing);
      expect(find.textContaining('Address hidden'), findsOneWidget);
      final joOpenBtn = tester.widget<CupertinoButton>(find.ancestor(
        of: find.text('Rescheduled (locked)'),
        matching: find.byType(CupertinoButton),
      ));
      expect(joOpenBtn.onPressed, isNull);
      final joNavBtn = tester
          .widget<IconButton>(find.byKey(const ValueKey('jobs_map_navigate_520')));
      expect(joNavBtn.onPressed, isNull);
      expect(openedJob, isFalse);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ServiceOrdersMapView(
            signals: soSignals,
            onOpenTicket: (_) => openedOrder = true,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byKey(const ValueKey('repair_map_pin_521')));
      await tester.pump();

      expect(find.text('Rescheduled (locked)'), findsOneWidget);
      // Gene - Dec, 12, 2026: ServiceOrdersMapView popup hides street address on locked tickets
      expect(find.text('Lot 521, Fiber St'), findsNothing);
      expect(find.byKey(const ValueKey('repairs_map_address_locked')),
          findsOneWidget);
      final soNavBtn = tester.widget<ButtonStyleButton>(
          find.byKey(const ValueKey('repairs_map_navigate_button')));
      final soOpenBtn = tester.widget<ButtonStyleButton>(
          find.byKey(const ValueKey('repairs_map_open_button')));
      expect(soNavBtn.onPressed, isNull);
      expect(soOpenBtn.onPressed, isNull);
      expect(openedOrder, isFalse);
    });

    testWidgets(
        'showPhotoViewer hides Open Location in Maps when allowExternalNavigation is false',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 932);
      addTearDown(tester.view.reset);

      final dummyJpeg = Uint8List.fromList([
        0xFF, 0xD8,
        0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x0A, 0x00, 0x0A, 0x01, 0x01,
        0x11, 0x00,
        0xFF, 0xD9,
      ]);
      final gpsJpeg = ExifService.instance.injectGpsExif(
        dummyJpeg,
        latitude: 14.469586,
        longitude: 121.195615,
      );

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                ElevatedButton(
                  key: const ValueKey('open_locked_photo'),
                  onPressed: () => showPhotoViewer(
                    context,
                    gpsJpeg,
                    title: 'Locked EXIF Photo',
                    allowExternalNavigation: false,
                  ),
                  child: const Text('Open Locked'),
                ),
                ElevatedButton(
                  key: const ValueKey('open_unlocked_photo'),
                  onPressed: () => showPhotoViewer(
                    context,
                    gpsJpeg,
                    title: 'Unlocked EXIF Photo',
                    allowExternalNavigation: true,
                  ),
                  child: const Text('Open Unlocked'),
                ),
              ],
            ),
          ),
        ),
      ));

      await tester.tap(find.byKey(const ValueKey('open_locked_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('View Photo EXIF Metadata'));
      await tester.pumpAndSettle();

      expect(find.text('Photo EXIF Metadata'), findsOneWidget);
      expect(find.text('Open Location in Maps'), findsNothing);

      Navigator.of(tester.element(find.text('Photo EXIF Metadata'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('photo_viewer_close_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('open_unlocked_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('View Photo EXIF Metadata'));
      await tester.pumpAndSettle();

      expect(find.text('Open Location in Maps'), findsOneWidget);
    });

    testWidgets(
        'RadiusConnectionCard disables toggle Switch when readOnly is true',
        (tester) async {
      final origAdapter = ApiClient.instance.dio.httpClientAdapter;
      final origBlock = ApiClient.blockNetworkForTesting;
      ApiClient.blockNetworkForTesting = false;
      ApiClient.instance.dio.httpClientAdapter = _StubHttpAdapter((req) async {
        return ResponseBody.fromString(
          jsonEncode({
            'id': '1',
            'name': 'sub_readonly',
            'group': 'SwitchPro',
            'disabled': false,
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });
      addTearDown(() {
        ApiClient.instance.dio.httpClientAdapter = origAdapter;
        ApiClient.blockNetworkForTesting = origBlock;
      });

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(
          body: RadiusConnectionCard(
            accountName: 'sub_readonly',
            subscriberName: 'Read Only Sub',
            readOnly: true,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final switchWidget =
          tester.widget<Switch>(find.byKey(const ValueKey('radius_toggle')));
      expect(switchWidget.onChanged, isNull);
    });

    // Gene - Dec, 14, 2026: verify active started ServiceOrderDetailScreen omits RADIUS PPPoE card
    testWidgets(
        'Open started ServiceOrderDetailScreen hides RADIUS PPPoE Connection card',
        (tester) async {
      final db = AppDatabase.forTesting();
      final soSignals = ServiceOrdersSignals(
        api: _RecordingServiceApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await db.close();
      });

      final openOrder = ServiceOrderDto(
        id: 512,
        accountNumber: 'ACC-512',
        fullName: 'Subscriber Active',
        contactNumber: '09171230512',
        emailAddress: 'active512@example.com',
        address: 'Lot 512, Fiber St',
        concern: 'No Connection',
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: 'tech@example.com',
        username: 'pppoe_example_user',
        startTimestamp: DateTime.now().toUtc(),
      );
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(openOrder);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      // Gene - Dec, 14, 2026: test ServiceOrderDto.radiusUsername resolution rules
      const dtoTrimmed = ServiceOrderDto(
        id: 500,
        accountNumber: 'ACC-500',
        fullName: 'Sub Trim',
        contactNumber: '09170000500',
        emailAddress: 'trim@example.com',
        address: '1 St',
        supportStatus: 'Open',
        concern: 'No Connection',
        username: '  pppoe_trimmed  ',
      );
      expect(dtoTrimmed.radiusUsername, 'pppoe_trimmed');

      const dtoRawJson = ServiceOrderDto(
        id: 501,
        accountNumber: 'ACC-501',
        fullName: 'Sub Raw',
        contactNumber: '09170000501',
        emailAddress: 'raw@example.com',
        address: '2 St',
        supportStatus: 'Open',
        concern: 'No Connection',
        rawJson: '{"username":"raw_pppoe_01"}',
      );
      expect(dtoRawJson.radiusUsername, 'raw_pppoe_01');

      const dtoSwitch = ServiceOrderDto(
        id: 502,
        accountNumber: 'ACC-502',
        fullName: 'Sub Switch',
        contactNumber: '09170000502',
        emailAddress: 'switch@example.com',
        address: '3 St',
        supportStatus: 'Open',
        concern: 'No Connection',
        username: 'switch',
      );
      expect(dtoSwitch.radiusUsername, '');

      const dtoEmpty = ServiceOrderDto(
        id: 503,
        accountNumber: 'ACC-503',
        fullName: 'Sub Empty',
        contactNumber: '09170000503',
        emailAddress: 'empty@example.com',
        address: '4 St',
        supportStatus: 'Open',
        concern: 'No Connection',
      );
      expect(dtoEmpty.radiusUsername, '');

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: ServiceOrderDetailScreen(
          orderId: 512,
          signals: soSignals,
          initialOrder: openOrder,
        ),
      ));
      await tester.pumpAndSettle();

      // Gene - Dec, 14, 2026: verify RADIUS username banner renders and copies when active
      final soScroll = find
          .descendant(
            of: find.byType(ServiceOrderDetailScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('service_order_radius_username_banner')),
        300,
        scrollable: soScroll,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('service_order_radius_username_banner')),
        findsOneWidget,
      );
      expect(find.text('RADIUS Username'), findsOneWidget);
      expect(find.text('pppoe_example_user'), findsOneWidget);
      final copyBtnFinder = find.byKey(
        const ValueKey('service_order_copy_radius_username_button'),
      );
      expect(copyBtnFinder, findsOneWidget);
      expect(tester.getSize(copyBtnFinder).height, greaterThanOrEqualTo(48));
      expect(tester.widget<IconButton>(copyBtnFinder).onPressed, isNotNull);
      await tester.tap(copyBtnFinder);
      await tester.pumpAndSettle();
      expect(find.text('RADIUS username copied to clipboard'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byType(ServiceOrderSitePhotosCard),
        300,
        scrollable: soScroll,
      );
      await tester.pumpAndSettle();

      expect(find.byType(RadiusConnectionCard), findsNothing);
      expect(find.text('RADIUS PPPoE Connection'), findsNothing);

      // Gene - Dec, 14, 2026: verify switch/empty username displays Unassigned and disables copy
      final switchOrder = ServiceOrderDto(
        id: 513,
        accountNumber: 'ACC-513',
        fullName: 'Subscriber Unassigned',
        contactNumber: '09171230513',
        emailAddress: 'unassigned513@example.com',
        address: 'Lot 513, Fiber St',
        concern: 'No Connection',
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: 'tech@example.com',
        username: 'switch',
        startTimestamp: DateTime.now().toUtc(),
      );
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(switchOrder);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: ServiceOrderDetailScreen(
          key: const ValueKey('so_detail_513'),
          orderId: 513,
          signals: soSignals,
          initialOrder: switchOrder,
        ),
      ));
      await tester.pumpAndSettle();
      final soScroll513 = find
          .descendant(
            of: find.byType(ServiceOrderDetailScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('service_order_radius_username_banner')),
        300,
        scrollable: soScroll513,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey('service_order_radius_username_banner'),
          ),
          matching: find.text('Unassigned'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<IconButton>(copyBtnFinder).onPressed, isNull);

      // Gene - Dec, 14, 2026: verify expanded ServiceOrderCard displays RADIUS username
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ServiceOrderCard(
            order: openOrder,
            signals: soSignals,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('service_order_expand_toggle_512')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('service_order_radius_username_512')),
        findsOneWidget,
      );
      expect(find.text('RADIUS: pppoe_example_user'), findsOneWidget);
    });
  });

  group('4. Domain, repository, signal, and report tamper guards', () {
    test(
        'JobsSignals, JobRepository, ReportSignals, and ServiceOrdersSignals reject view-only mutations and clear drafts',
        () async {
      final db = AppDatabase.forTesting();
      final jobsApi = _RecordingJobsApi();
      final repo = JobRepository(
        db.jobOrdersDao,
        api: jobsApi,
        timingHistory: db.workTimingHistoryDao,
      );
      final jobsSignals = JobsSignals(repo);
      final soApi = _RecordingServiceApi();
      final soSignals = ServiceOrdersSignals(
        api: soApi,
        dao: db.serviceOrdersDao,
        timingHistory: db.workTimingHistoryDao,
        isReplicatedMode: () => false,
      );
      jobsSignals.setTechnicianEmail('tech@example.com');
      soSignals.setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await jobsSignals.dispose();
        soSignals.dispose();
        await db.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('draft_guard_');
      DraftStorageService.instance.resetForTesting(baseDir: tempDir);
      addTearDown(() async {
        DraftStorageService.instance.resetForTesting();
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final rescheduledJob = _makeJob(
        id: 601,
        ticketNumber: 'SF-601',
        status: 'Rescheduled',
        onsiteStatus: 'Reschedule',
      );
      final completedJob = _makeJob(
        id: 602,
        ticketNumber: 'SF-602',
        status: 'Completed',
        onsiteStatus: 'Done',
        dateInstalled: DateTime.utc(2026, 12, 7),
      );
      final startedJob = _makeJob(
        id: 603,
        ticketNumber: 'SF-603',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        startTimeStamp: DateTime.utc(2026, 12, 8, 8, 0),
      );
      await db.jobOrdersDao.insertAllJobs(
        [rescheduledJob, completedJob, startedJob],
        synced: true,
      );

      expect(await jobsSignals.completeJob(rescheduledJob), isNull);
      expect(await jobsSignals.completeJob(completedJob), isNull);
      await jobsSignals.activateJob(rescheduledJob);
      await jobsSignals.activateJob(completedJob);
      expect((await repo.completeJob(601)).success, isFalse);
      expect(await jobsSignals.startJob(rescheduledJob), isNotNull);
      expect(await jobsSignals.startJob(completedJob), isNotNull);

      await expectLater(
        () => repo.saveCompletionReport(
          id: 601,
          onsiteStatus: 'Done',
          onsiteRemarks: 'Attempted tamper',
        ),
        throwsStateError,
      );
      await expectLater(
        () => repo.changeStatus(
          602,
          status: JobStatus.rescheduled,
          statusRemarks: 'Attempted tamper',
        ),
        throwsStateError,
      );

      final reportSignals = ReportSignals();
      reportSignals.setJobOrder(rescheduledJob);
      expect(await reportSignals.submitReport(repo), isFalse);
      reportSignals.setJobOrder(completedJob);
      expect(await reportSignals.submitReport(repo), isFalse);

      // Rescheduling a started Scheduled JO must auto-finish timing and delete its saved draft.
      // Gene - Dec, 13, 2026: seed active work_clock_sessions row for JO 603 and verify v2 completion on reschedule
      await db.workClockSessionsDao.startSession(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 603,
        userId: 99,
      );
      await DraftStorageService.instance
          .saveDraft('job_report_603', {'remarks': 'draft note'});
      expect(await DraftStorageService.instance.loadDraft('job_report_603'),
          isNotNull);
      await repo.changeStatus(
        603,
        status: JobStatus.rescheduled,
        statusRemarks: 'No Available Slot',
        techId: '99',
        userName: 'Tech 99',
      );
      final updated603 = (await db.jobOrdersDao.getJobById(603))!;
      expect(updated603.status, 'Rescheduled');
      /*
      expect(updated603.endTimeStamp, isNotNull);
      */
      expect(await DraftStorageService.instance.loadDraft('job_report_603'),
          isNull);
      /*
      expect(jobsApi.timingUpdates, isNotEmpty);
      */
      final sessions603 = await db.workClockSessionsDao.getOrderSessions(
        entityType: WorkClockEntityType.jobOrder,
        entityId: 603,
      );
      expect(sessions603, hasLength(1));
      expect(sessions603.single.status, WorkClockStatus.completed);
      expect(sessions603.single.stoppedAtUtc, isNotNull);
      expect(sessions603.single.pauseReason, 'Rescheduled');
      expect(sessions603.single.stopNotes, 'No Available Slot');

      // ServiceOrdersSignals tamper guards + draft cleanup.
      final reschedSo = const ServiceOrderDto(
        id: 701,
        accountNumber: 'ACC-701',
        fullName: 'Rescheduled SO',
        contactNumber: '09170000701',
        emailAddress: 'so701@example.com',
        address: 'Lot 701',
        concern: 'LOS',
        supportStatus: 'Open',
        visitStatus: 'Rescheduled',
        assignedEmail: 'tech@example.com',
      );
      final doneSo = ServiceOrderDto(
        id: 702,
        accountNumber: 'ACC-702',
        fullName: 'Done SO',
        contactNumber: '09170000702',
        emailAddress: 'so702@example.com',
        address: 'Lot 702',
        concern: 'LOS',
        supportStatus: 'Resolved',
        visitStatus: 'Done',
        assignedEmail: 'tech@example.com',
        startTimestamp: DateTime.utc(2026, 12, 8, 8, 0),
        stopTimestamp: DateTime.utc(2026, 12, 8, 8, 30),
      );
      final startedSo = ServiceOrderDto(
        id: 703,
        accountNumber: 'ACC-703',
        fullName: 'Started SO',
        contactNumber: '09170000703',
        emailAddress: 'so703@example.com',
        address: 'Lot 703',
        concern: 'LOS',
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: 'tech@example.com',
        startTimestamp: DateTime.utc(2026, 12, 8, 8, 0),
      );
      await db.serviceOrdersDao.insertAllOrders(
        [reschedSo, doneSo, startedSo],
        synced: true,
      );

      expect(
        await soSignals.changeOrderStatus(
          reschedSo,
          visitStatus: 'Scheduled',
        ),
        isFalse,
      );
      expect(
        await soSignals.changeOrderStatus(
          doneSo,
          visitStatus: 'Rescheduled',
        ),
        isFalse,
      );
      expect(await soSignals.submitCompletion(reschedSo), isFalse);
      expect(await soSignals.submitCompletion(doneSo), isFalse);

      await DraftStorageService.instance
          .saveDraft('service_order_703', {'remarks': 'draft repair'});
      expect(
        await soSignals.changeOrderStatus(
          startedSo,
          visitStatus: 'Rescheduled',
          visitRemarks: 'Customer Unavailable',
        ),
        isTrue,
      );
      expect(await DraftStorageService.instance.loadDraft('service_order_703'),
          isNull);
    });

    testWidgets(
        'CreateReportScreen disables submit and RADIUS copy button for view-only JOs',
        (tester) async {
      final db = AppDatabase.forTesting();
      final repo = JobRepository(db.jobOrdersDao, api: _RecordingJobsApi());
      final jobsSignals = JobsSignals(repo);
      final reportSignals = ReportSignals();
      final viewOnlyJob = _makeJob(
        id: 610,
        ticketNumber: 'SF-610',
        status: 'Rescheduled',
        onsiteStatus: 'Reschedule',
        username: 'acct610',
      );
      reportSignals.setJobOrder(viewOnlyJob);

      addTearDown(() async {
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: CreateReportScreen(
          jobsSignals: jobsSignals,
          reportSignals: reportSignals,
        ),
      ));
      await tester.pumpAndSettle();

      // Copy username button is disabled (onPressed == null) when view-only.
      final copyUsernameBtn = tester.widget<IconButton>(
          find.byKey(const ValueKey('copy_radius_username_button')));
      expect(copyUsernameBtn.onPressed, isNull);
      final sticky =
          tester.widget<StickyActionBar>(find.byType(StickyActionBar));
      expect(sticky.onPressed, isNull);
    });
  });

  group('5. Logout and account-switch local PII cache wipe', () {
    test(
        'PowerSyncService.disconnectAndClear and AuthSignals.logout wipe static maps, drafts, and photo caches',
        () async {
      final tempRoot = await Directory.systemTemp.createTemp('pii_wipe_');
      final draftsDir = Directory(p.join(tempRoot.path, 'drafts_base'));
      final remoteDir = Directory(p.join(tempRoot.path, 'remote_base'));
      final photosDir = Directory(p.join(tempRoot.path, 'photos_base'));
      await draftsDir.create(recursive: true);
      await remoteDir.create(recursive: true);
      await photosDir.create(recursive: true);

      DraftStorageService.instance.resetForTesting(baseDir: draftsDir);
      RemotePhotoCacheService.instance.setCacheDirectoryForTesting(remoteDir);
      PhotoStorageService.instance.setDirectoryForTesting(photosDir);

      addTearDown(() async {
        DraftStorageService.instance.resetForTesting();
        RemotePhotoCacheService.instance.setCacheDirectoryForTesting(null);
        PhotoStorageService.instance.setDirectoryForTesting(null);
        JobOrderDto.clearMemoryCaches();
        if (tempRoot.existsSync()) {
          await tempRoot.delete(recursive: true);
        }
      });

      Future<void> seedAllPiiCaches() async {
        JobOrderDto.fromJson({
          'id': 950,
          'ticket_number': 'SF-950',
          'first_name': 'Jane',
          'last_name': 'Doe',
          'address': 'Lot 950',
          'email': 'jane.doe@example.com',
          'second_contact_number': '09178889999',
          'plan_name': 'Fiber 200Mbps',
          'status': 'Scheduled',
        });
        await DraftStorageService.instance
            .saveDraft('job_report_950', {'remarks': 'secret draft'});
        await RemotePhotoCacheService.instance.writeCachedJson(
          'job_orders',
          950,
          {'setup_image': 'secret'},
        );
        await PhotoStorageService.instance.savePendingMediaBytes(
          Uint8List.fromList([1, 2, 3, 4]),
          extension: 'jpg',
        );
      }

      // 1. PowerSyncService.disconnectAndClear path.
      await seedAllPiiCaches();
      expect(
        JobOrderDto(
          id: 950,
          ticketNumber: 'SF-950',
          customerName: 'Jane Doe',
          address: 'Lot 950',
        ).subscriberEmail,
        'jane.doe@example.com',
      );

      await PowerSyncService.instance
          .disconnectAndClear(storage: SecureStorageService.instance);

      final afterDisconnect = JobOrderDto(
        id: 950,
        ticketNumber: 'SF-950',
        customerName: 'Jane Doe',
        address: 'Lot 950',
      );
      expect(afterDisconnect.subscriberEmail, isNull);
      expect(afterDisconnect.secondContactNumber, isNull);
      expect(afterDisconnect.planName, isNull);
      expect(await DraftStorageService.instance.loadDraft('job_report_950'),
          isNull);
      expect(
        await RemotePhotoCacheService.instance
            .readCachedJson('job_orders', 950),
        isNull,
      );
      expect(
        (await PhotoStorageService.instance.pendingMediaDirectory).listSync(),
        isEmpty,
      );

      // 2. AuthSignals.logout path (with uninitialized PowerSync).
      await seedAllPiiCaches();
      final fakeAuthService = _FakeAuthService();
      final authSignals = AuthSignals.forTesting(
        authService: fakeAuthService,
        storage: SecureStorageService.instance,
        powerSync: PowerSyncService.instance,
      );
      authSignals.currentUser.value = UserModel(
        id: 1,
        username: 'tech1',
        email: 'tech1@example.com',
      );

      await authSignals.logout();

      expect(fakeAuthService.loggedOut, isTrue);
      expect(authSignals.currentUser.value, isNull);
      final afterLogout = JobOrderDto(
        id: 950,
        ticketNumber: 'SF-950',
        customerName: 'Jane Doe',
        address: 'Lot 950',
      );
      expect(afterLogout.subscriberEmail, isNull);
      expect(await DraftStorageService.instance.loadDraft('job_report_950'),
          isNull);
      expect(
        await RemotePhotoCacheService.instance
            .readCachedJson('job_orders', 950),
        isNull,
      );
      expect(
        (await PhotoStorageService.instance.pendingMediaDirectory).listSync(),
        isEmpty,
      );
    });
  });

  // Gene - Dec, 12, 2026: regression checks for unstarted -> started -> finished PII visibility across JO and SO surfaces
  group('6. Unstarted / Finished address & contact hiding lifecycle', () {
    testWidgets(
        'Job Order hides address, primary/alt phone, email, and landmarks until Start and re-hides on Finish',
        (tester) async {
      final db = AppDatabase.forTesting();
      final repo = JobRepository(
        db.jobOrdersDao,
        api: _RecordingJobsApi(),
        timingHistory: db.workTimingHistoryDao,
      );
      final jobsSignals = JobsSignals(repo);
      final soSignals = ServiceOrdersSignals(
        api: _RecordingServiceApi(),
        dao: db.serviceOrdersDao,
        timingHistory: db.workTimingHistoryDao,
        isReplicatedMode: () => false,
      );
      jobsSignals.setTechnicianEmail('tech@example.com');
      soSignals.setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await jobsSignals.dispose();
        soSignals.dispose();
        await db.close();
      });

      final unstartedJob = _makeJob(
        id: 801,
        ticketNumber: 'SF-2026-0801',
        customerName: 'Lifecycle Jo Sub',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        contactNumber: '09171110801',
        subscriberEmail: 'jo801@example.com',
        address: '801 Secret Ave',
        rawJson:
            '{"id":801,"status":"Scheduled","onsite_status":"Scheduled","coordinates":"14.4700, 121.1950","secondContactNumber":"09181110801","landmark":"Blue Gate"}',
      );
      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(unstartedJob, synced: true);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(402, 1000);
      addTearDown(tester.view.reset);

      // 1. JobOrdersScreen list + expand (unstarted -> started -> finished)
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: JobOrdersScreen(
          jobsSignals: jobsSignals,
          serviceOrdersSignals: soSignals,
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('Brgy. San Roque'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('job_expand_toggle_801')));
      await tester.pumpAndSettle();

      expect(find.textContaining('801 Secret Ave'), findsNothing);
      expect(find.textContaining('09171110801'), findsNothing);
      expect(find.textContaining('09181110801'), findsNothing);
      expect(find.text('jo801@example.com'), findsNothing);
      expect(find.byKey(const ValueKey('job_contact_locked_801')),
          findsOneWidget);

      // Tap Start -> reveals street address, both numbers, and email.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('job_start_button_801')));
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          if (!jobsSignals.busyTimingJobIds.value.contains(801) &&
              jobsSignals.activeStartedJob.value?.id == 801) {
            break;
          }
        }
      });
      await tester.pumpAndSettle();

      expect(find.textContaining('801 Secret Ave'), findsOneWidget);
      expect(find.text('09171110801 · 09181110801'), findsOneWidget);
      expect(find.text('jo801@example.com'), findsOneWidget);
      expect(find.byKey(const ValueKey('job_contact_locked_801')),
          findsNothing);

      // Tap Finish -> hides them again.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('job_finish_button_801')));
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          if (!jobsSignals.busyTimingJobIds.value.contains(801) &&
              jobsSignals.activeStartedJob.value == null) {
            break;
          }
        }
      });
      await tester.pumpAndSettle();

      expect(find.textContaining('801 Secret Ave'), findsNothing);
      expect(find.textContaining('09171110801'), findsNothing);
      expect(find.textContaining('09181110801'), findsNothing);
      expect(find.text('jo801@example.com'), findsNothing);
      expect(find.byKey(const ValueKey('job_contact_locked_801')),
          findsOneWidget);

      // 2. JobCard & JobOrderDetailScreen (unstarted vs started vs finished at 200% scale)
      final startedJob = _makeJob(
        id: 801,
        ticketNumber: 'SF-2026-0801',
        customerName: 'Lifecycle Jo Sub',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        contactNumber: '09171110801',
        subscriberEmail: 'jo801@example.com',
        address: '801 Secret Ave',
        startTimeStamp: DateTime.utc(2026, 12, 12, 8, 0),
        rawJson:
            '{"id":801,"status":"Scheduled","onsite_status":"Scheduled","coordinates":"14.4700, 121.1950","secondContactNumber":"09181110801","landmark":"Blue Gate"}',
      );
      final finishedJob = _makeJob(
        id: 801,
        ticketNumber: 'SF-2026-0801',
        customerName: 'Lifecycle Jo Sub',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        contactNumber: '09171110801',
        subscriberEmail: 'jo801@example.com',
        address: '801 Secret Ave',
        startTimeStamp: DateTime.utc(2026, 12, 12, 8, 0),
        endTimeStamp: DateTime.utc(2026, 12, 12, 8, 30),
        rawJson:
            '{"id":801,"status":"Scheduled","onsite_status":"Scheduled","coordinates":"14.4700, 121.1950","secondContactNumber":"09181110801","landmark":"Blue Gate"}',
      );

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              JobCard(job: unstartedJob),
              JobCard(job: finishedJob),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('801 Secret Ave'), findsNothing);
      expect(find.textContaining('09171110801'), findsNothing);
      expect(find.byKey(const ValueKey('job_card_contact_locked_801')),
          findsNWidgets(2));

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(body: JobCard(job: startedJob)),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('801 Secret Ave'), findsOneWidget);
      expect(find.text('09171110801'), findsOneWidget);

      // Detail screen unstarted at 200% text scale.
      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(unstartedJob, synced: true);
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final current =
              jobsSignals.allJobs.value.where((j) => j.id == 801).firstOrNull;
          if (current != null && !current.isWorkUnlocked) break;
        }
      });
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrderDetailScreen(
            key: const ValueKey('unstarted_jo_detail_801'),
            jobId: 801,
            jobsSignals: jobsSignals,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('801 Secret Ave'), findsNothing);
      expect(find.textContaining('09171110801'), findsNothing);
      expect(find.textContaining('09181110801'), findsNothing);
      expect(find.text('jo801@example.com'), findsNothing);
      expect(find.textContaining('Blue Gate'), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('job_detail_contact_locked')),
        200,
        scrollable: find
            .descendant(
              of: find.byType(JobOrderDetailScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('job_detail_contact_locked')),
          findsOneWidget);

      // Detail screen started at 200% text scale.
      /*
      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(startedJob, synced: true);
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final current =
              jobsSignals.allJobs.value.where((j) => j.id == 801).firstOrNull;
          if (current != null && current.isWorkUnlocked) break;
        }
      });
      */
      // Gene - Dec, 13, 2026: start v2 work clock session so JO 801 unlocks for detail contact visibility check
      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(startedJob, synced: true);
        final current =
            jobsSignals.allJobs.value.firstWhere((j) => j.id == 801);
        await jobsSignals.startJob(current);
      });
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrderDetailScreen(
            key: const ValueKey('started_jo_detail_801'),
            jobId: 801,
            jobsSignals: jobsSignals,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('801 Secret Ave'), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('09171110801 · 09181110801'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(JobOrderDetailScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pump();
      expect(find.text('09171110801 · 09181110801'), findsOneWidget);
      expect(find.text('jo801@example.com'), findsOneWidget);
      expect(find.text('Landmark: Blue Gate'), findsOneWidget);

      // 3. JobsMapView popup hides address on unstarted job and shows it when started.
      /*
      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(unstartedJob, synced: true);
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final current =
              jobsSignals.allJobs.value.where((j) => j.id == 801).firstOrNull;
          if (current != null && !current.isWorkUnlocked) break;
        }
      });
      */
      // Gene - Dec, 13, 2026: stop v2 clock session so JO 801 re-locks before unstarted map popup check
      await tester.runAsync(() async {
        final current =
            jobsSignals.allJobs.value.firstWhere((j) => j.id == 801);
        await jobsSignals.finishJob(current);
        await db.jobOrdersDao.insertOrUpdateJob(unstartedJob, synced: true);
      });
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: JobsMapView(
            key: const ValueKey('unstarted_jobs_map'),
            jobsSignals: jobsSignals,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('SF-2026-0801').first);
      await tester.pump();
      expect(find.textContaining('801 Secret Ave'), findsNothing);
      expect(find.textContaining('Start record to view address'), findsOneWidget);

      /*
      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(startedJob, synced: true);
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final current =
              jobsSignals.allJobs.value.where((j) => j.id == 801).firstOrNull;
          if (current != null && current.isWorkUnlocked) break;
        }
      });
      */
      // Gene - Dec, 13, 2026: restart v2 clock session so JO 801 unlocks for map popup check
      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(startedJob, synced: true);
        final current =
            jobsSignals.allJobs.value.firstWhere((j) => j.id == 801);
        await jobsSignals.startJob(current);
      });
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: JobsMapView(
            key: const ValueKey('started_jobs_map'),
            jobsSignals: jobsSignals,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('SF-2026-0801').first);
      await tester.pump();
      expect(find.textContaining('801 Secret Ave'), findsOneWidget);
    });

    testWidgets(
        'Service Order hides address, phone, and email across card, detail, map, and alerts until Start and re-hides on Finish',
        (tester) async {
      final db = AppDatabase.forTesting();
      final repo = JobRepository(
        db.jobOrdersDao,
        api: _RecordingJobsApi(),
        timingHistory: db.workTimingHistoryDao,
      );
      final jobsSignals = JobsSignals(repo);
      final lcpSignals =
          LcpNapSignals(LcpNapRepository(db.lcpNapLocationsDao, null, () => false));
      final soSignals = ServiceOrdersSignals(
        api: _RecordingServiceApi(),
        dao: db.serviceOrdersDao,
        timingHistory: db.workTimingHistoryDao,
        isReplicatedMode: () => false,
      );
      jobsSignals.setTechnicianEmail('tech@example.com');
      soSignals.setTechnicianEmail('tech@example.com');

      final authSignals = AuthSignals.instance;
      authSignals.currentUser.value = UserModel(
        id: 1,
        username: 'tech1',
        email: 'tech@example.com',
      );

      addTearDown(() async {
        authSignals.currentUser.value = null;
        await jobsSignals.dispose();
        await lcpSignals.dispose();
        soSignals.dispose();
        await db.close();
      });

      const unstartedSo = ServiceOrderDto(
        id: 802,
        accountNumber: 'ACC-802',
        fullName: 'Lifecycle So Sub',
        contactNumber: '09172220802',
        emailAddress: 'so802@example.com',
        address: '802 Hidden Alley',
        barangay: 'San Isidro',
        city: 'Antipolo',
        concern: 'Slow Speed',
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: 'tech@example.com',
        addressCoordinates: '14.4700, 121.1950',
      );
      final startedSo = ServiceOrderDto(
        id: 802,
        accountNumber: 'ACC-802',
        fullName: 'Lifecycle So Sub',
        contactNumber: '09172220802',
        emailAddress: 'so802@example.com',
        address: '802 Hidden Alley',
        barangay: 'San Isidro',
        city: 'Antipolo',
        concern: 'Slow Speed',
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        assignedEmail: 'tech@example.com',
        addressCoordinates: '14.4700, 121.1950',
        startTimestamp: DateTime.utc(2026, 12, 12, 8, 0),
      );

      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(unstartedSo, synced: true);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(402, 1000);
      addTearDown(tester.view.reset);

      // 1. ServiceOrdersScreen expand -> Start -> Finish
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: ServiceOrdersScreen(
          signals: soSignals,
          jobsSignals: jobsSignals,
          lcpNapSignals: lcpSignals,
        ),
      ));
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('service_order_expand_toggle_802')));
      await tester.pumpAndSettle();
      expect(find.textContaining('802 Hidden Alley'), findsNothing);
      expect(find.text('09172220802'), findsNothing);
      expect(find.text('so802@example.com'), findsNothing);
      expect(find.byKey(const ValueKey('service_order_contact_locked_802')),
          findsOneWidget);

      await tester.runAsync(() async {
        await tester
            .tap(find.byKey(const ValueKey('service_order_start_button_802')));
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          if (!soSignals.busyTimingOrderIds.value.contains(802) &&
              soSignals.activeStartedOrder.value?.id == 802) {
            break;
          }
        }
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('802 Hidden Alley'), findsOneWidget);
      expect(find.text('09172220802'), findsOneWidget);
      expect(find.text('so802@example.com'), findsOneWidget);

      ScaffoldMessenger.of(tester.element(find.byType(ServiceOrdersScreen)))
          .clearSnackBars();
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(const ValueKey('service_order_finish_button_802')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester
            .tap(find.byKey(const ValueKey('service_order_finish_button_802')));
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          if (!soSignals.busyTimingOrderIds.value.contains(802) &&
              soSignals.activeStartedOrder.value == null) {
            break;
          }
        }
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('802 Hidden Alley'), findsNothing);
      expect(find.text('09172220802'), findsNothing);
      expect(find.text('so802@example.com'), findsNothing);
      expect(find.byKey(const ValueKey('service_order_contact_locked_802')),
          findsOneWidget);

      // 2. ServiceOrderDetailScreen unstarted vs started at 200% text scale
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(unstartedSo, synced: true);
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final current = soSignals.allOrders.value
              .where((o) => o.id == 802)
              .firstOrNull;
          if (current != null && !current.isWorkUnlocked) break;
        }
      });
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(
            key: const ValueKey('unstarted_so_detail_802'),
            orderId: 802,
            signals: soSignals,
            lcpNapSignals: lcpSignals,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('802 Hidden Alley'), findsNothing);
      expect(find.text('09172220802'), findsNothing);
      expect(find.text('so802@example.com'), findsNothing);
      expect(find.byKey(const ValueKey('service_order_detail_contact_locked')),
          findsOneWidget);

      /*
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(startedSo, synced: true);
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final current = soSignals.allOrders.value
              .where((o) => o.id == 802)
              .firstOrNull;
          if (current != null && current.isWorkUnlocked) break;
        }
      });
      */
      // Gene - Dec, 13, 2026: start v2 clock session so SO 802 unlocks before detail visibility check
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(startedSo, synced: true);
        final current =
            soSignals.allOrders.value.firstWhere((o) => o.id == 802);
        await soSignals.startOrder(current);
      });
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrderDetailScreen(
            key: const ValueKey('started_so_detail_802'),
            orderId: 802,
            signals: soSignals,
            lcpNapSignals: lcpSignals,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('802 Hidden Alley'), findsOneWidget);
      expect(find.text('09172220802'), findsOneWidget);
      expect(find.text('so802@example.com'), findsOneWidget);

      // 3. ServiceOrdersMapView popup hides address on unstarted order
      /*
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(unstartedSo, synced: true);
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final current = soSignals.allOrders.value
              .where((o) => o.id == 802)
              .firstOrNull;
          if (current != null && !current.isWorkUnlocked) break;
        }
      });
      */
      // Gene - Dec, 13, 2026: finish v2 clock session so SO 802 re-locks before unstarted map popup check
      await tester.runAsync(() async {
        final current =
            soSignals.allOrders.value.firstWhere((o) => o.id == 802);
        await soSignals.finishOrder(current);
        await db.serviceOrdersDao.insertOrUpdateOrder(unstartedSo, synced: true);
      });
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(body: ServiceOrdersMapView(signals: soSignals)),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('repair_map_pin_802')));
      await tester.pump();
      expect(find.textContaining('802 Hidden Alley'), findsNothing);
      expect(find.byKey(const ValueKey('repairs_map_address_locked')),
          findsOneWidget);

      // 4. TechnicianShell alert banners omit street address for unstarted JO and SO
      tester.view.reset();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme,
        home: TechnicianShell(
          authSignals: authSignals,
          jobsSignals: jobsSignals,
          lcpNapSignals: lcpSignals,
          serviceOrdersSignals: soSignals,
          enableAutoSync: false,
        ),
      ));
      await tester.pump();

      jobsSignals.newJobAlert.value = _makeJob(
        id: 803,
        ticketNumber: 'SF-2026-0803',
        customerName: 'Alert Job User',
        address: '803 Alert St',
      );
      await tester.pump();
      expect(find.text('NEW DISPATCH'), findsOneWidget);
      expect(find.textContaining('803 Alert St'), findsNothing);
      expect(find.textContaining('Brgy. San Roque'), findsOneWidget);
      jobsSignals.dismissAlert();
      await tester.pump();

      soSignals.newOrderAlert.value = unstartedSo;
      await tester.pump();
      expect(find.text('NEW SERVICE ORDER'), findsOneWidget);
      expect(find.textContaining('802 Hidden Alley'), findsNothing);
      expect(find.textContaining('Brgy. San Isidro'), findsOneWidget);
      soSignals.dismissAlert();
      await tester.pump();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
