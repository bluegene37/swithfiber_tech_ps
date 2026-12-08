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
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_orders_map_view.dart';

class _RecordingJobsApi extends JobOrdersApi {
  final List<Map<String, dynamic>> updates = [];
  final List<Map<String, dynamic>> timingUpdates = [];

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
}

class _RecordingServiceApi extends ServiceOrdersApi {
  final List<Map<String, dynamic>> updatedOrders = [];
  final List<Map<String, dynamic>> updatedTimings = [];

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

        // Expand card to verify read-only detail inspection works and Copy stays disabled.
        await tester.ensureVisible(find.byKey(ValueKey('job_expand_toggle_$id')));
        await tester.tap(find.byKey(ValueKey('job_expand_toggle_$id')));
        await tester.pumpAndSettle();

        expect(find.byType(JobOrderDetailScreen), findsNothing);
        expect(find.text('09171110$id'), findsOneWidget);
        expect(find.text('sub$id@example.com'), findsOneWidget);

        final copyButton = tester
            .widget<IconButton>(find.byKey(ValueKey('job_copy_contact_$id')));
        expect(copyButton.onPressed, isNull,
            reason: 'Copy contact button must be disabled on JO $id');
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

      await tester.tap(find.byType(JobHistoryTile));
      await tester.pumpAndSettle();

      expect(find.byType(JobOrderDetailScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('job_detail_locked_banner')),
          findsOneWidget);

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
      final soDetailScroll = find
          .descendant(
            of: find.byType(ServiceOrderDetailScreen),
            matching: find.byType(Scrollable),
          )
          .first;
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
      expect(updated603.endTimeStamp, isNotNull);
      expect(await DraftStorageService.instance.loadDraft('job_report_603'),
          isNull);
      expect(jobsApi.timingUpdates, isNotEmpty);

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
}
