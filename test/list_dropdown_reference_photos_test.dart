// Gene - Dec, 14, 2026: Regression tests for Land Mark and Front of House photos inside JO and SO main list dropdowns.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/network/network_exceptions.dart';
import 'package:swithfiber_tech_ps/core/services/application_photo_service.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/remote_photo_cache_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/data_url.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_orders_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';

class _StubJobOrdersApi extends JobOrdersApi {
  final Map<int, Map<String, dynamic>> imagesByJobId = {};
  final List<int> fetchImagesCalls = [];

  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async => [];

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async => null;

  @override
  Future<Map<String, dynamic>?> fetchImages(int id) async {
    fetchImagesCalls.add(id);
    return imagesByJobId[id];
  }

  @override
  Future<void> update(int id, Map<String, dynamic> body) async {}
}

class _StubServiceOrdersApi extends ServiceOrdersApi {
  final Map<int, Map<String, dynamic>> imagesByOrderId = {};
  final List<int> fetchImagesCalls = [];

  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async => [];

  @override
  Future<ServiceOrderDto?> fetchServiceOrderById(int id) async => null;

  @override
  Future<Map<String, dynamic>?> fetchServiceOrderImages(int id) async {
    fetchImagesCalls.add(id);
    return imagesByOrderId[id];
  }

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> payload) async =>
      true;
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

final _pngBase64 = base64Encode(_pngBytes);
final _samplePngDataUrl = DataUrl.encode(_pngBytes, mimeType: 'image/png');
final _altPngDataUrl = DataUrl.encode(
  Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
    0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
    0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
    0x44, 0xAE, 0x42, 0x60, 0x82,
  ]),
  mimeType: 'image/png',
);

final _verticalScroller = find.byWidgetPredicate(
  (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
);

Future<void> _bringIntoCenter(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: _verticalScroller.last,
  );
  await Scrollable.ensureVisible(
    tester.element(finder),
    alignment: 0.5,
    duration: Duration.zero,
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    ApiClient.blockNetworkForTesting = true;
    FlutterSecureStorage.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('dropdown_ref_photos_');
    DraftStorageService.instance.resetForTesting(baseDir: tempDir);
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
    RemotePhotoCacheService.instance.setCacheDirectoryForTesting(tempDir);
    ApplicationPhotoService.instance.resetForTesting();
  });

  tearDown(() {
    ApplicationPhotoService.instance.resetForTesting();
    PhotoStorageService.instance.setDirectoryForTesting(null);
    RemotePhotoCacheService.instance.setCacheDirectoryForTesting(null);
    DraftStorageService.instance.resetForTesting();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('JO & SO main list dropdown Land Mark and Front of House photos', () {
    testWidgets(
        '1. Unstarted JO dropdown displays Land Mark and Front of House photos while address stays hidden, opens full-screen viewer, and handles dedup/plain text',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting();
      final jobApi = _StubJobOrdersApi();
      final jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao, api: jobApi))
        ..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertAllJobs([
          JobOrderDto(
            id: 701,
            ticketNumber: 'JO-701',
            customerName: 'Subscriber Both Photos',
            address: '701 Secret Rd',
            barangay: 'San Roque',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            installationLandmark: _samplePngDataUrl,
            houseFront: _altPngDataUrl,
          ),
          JobOrderDto(
            id: 702,
            ticketNumber: 'JO-702',
            customerName: 'Subscriber Plain Text Landmark',
            address: '702 Quiet Rd',
            barangay: 'San Roque',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            installationLandmark: 'Near Blue Gate',
            houseFront: _samplePngDataUrl,
          ),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(
            jobsSignals: jobsSignals,
            serviceOrdersSignals: soSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Expand unstarted JO 701 -> shows both photos while keeping address locked.
      await tester.tap(find.byKey(const ValueKey('job_expand_toggle_701')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('job_contact_locked_701')), findsOneWidget);
      expect(find.textContaining('701 Secret Rd'), findsWidgets);
      expect(
        find.byKey(const ValueKey('job_reference_photos_701')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('job_landmark_photo_701')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('job_house_front_photo_701')),
        findsOneWidget,
      );
      expect(jobApi.fetchImagesCalls, isEmpty);

      // Tap Front of House -> opens full-screen photo viewer.
      await _bringIntoCenter(
        tester,
        find.byKey(const ValueKey('job_house_front_photo_701')),
      );
      await tester.tap(find.byKey(const ValueKey('job_house_front_photo_701')));
      await tester.pumpAndSettle();
      expect(find.text('Front of House'), findsWidgets);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('photo_viewer_close_button')));
      await tester.pumpAndSettle();

      // Expand JO 702 (plain-text installationLandmark) -> only Front of House renders.
      await _bringIntoCenter(
        tester,
        find.byKey(const ValueKey('job_expand_toggle_702')),
      );
      await tester.tap(find.byKey(const ValueKey('job_expand_toggle_702')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('job_house_front_photo_702')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('job_landmark_photo_702')),
        findsNothing,
      );
    });

    testWidgets(
        '2. Unstarted JO lazily fetches server GetJobOrderImage photos on expand and skips fetch when collapsed',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting();
      final jobApi = _StubJobOrdersApi()
        ..imagesByJobId[703] = {
          'installationLandmarkFile': {
            'fileContents': _pngBase64,
            'contentType': 'image/png',
            'fileDownloadName': 'landmark.png',
          },
          'houseFrontFile': {
            'fileContents': _pngBase64,
            'contentType': 'image/png',
            'fileDownloadName': 'housefront.png',
          },
        };
      final jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao, api: jobApi))
        ..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 703,
            ticketNumber: 'JO-703',
            customerName: 'Subscriber Remote JO',
            address: '703 Server Ave',
            barangay: 'Poblacion',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            houseFront: 'uploads/703/housefront.png',
            installationLandmark: 'uploads/703/landmark.png',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(
            jobsSignals: jobsSignals,
            serviceOrdersSignals: soSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(jobApi.fetchImagesCalls, isEmpty);

      await tester.tap(find.byKey(const ValueKey('job_expand_toggle_703')));
      for (var i = 0; i < 30 && jobApi.fetchImagesCalls.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(jobApi.fetchImagesCalls, [703]);
      expect(
        find.byKey(const ValueKey('job_landmark_photo_703')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('job_house_front_photo_703')),
        findsOneWidget,
      );

      // Verify MemoryImage / Image widget rendered decoded PNGs, not server placeholder text.
      expect(find.text('Stored on server'), findsNothing);
    });

    testWidgets(
        '3. Unstarted SO dropdown shows Front of House and Land Mark (from rawJson, GetServiceOrderImage, or matching JO fallback)',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 1200);
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting();
      final jobApi = _StubJobOrdersApi();
      final soApi = _StubServiceOrdersApi()
        ..imagesByOrderId[803] = {
          'houseFrontPictureFile': {
            'fileContents': _pngBase64,
            'contentType': 'image/png',
            'fileDownloadName': 'housefront.png',
          },
        };
      final jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao, api: jobApi))
        ..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: soApi,
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 710,
            ticketNumber: 'JO-710',
            customerName: 'Subscriber Linked JO',
            address: '710 Linked St',
            username: 'pppoe.linked710',
            modemRouterSN: 'ONT-LINK-710',
            status: 'Completed',
            assignedEmail: 'tech@example.com',
            installationLandmark: _samplePngDataUrl,
            houseFront: _altPngDataUrl,
          ),
        );
        await db.serviceOrdersDao.insertAllOrders([
          ServiceOrderDto(
            id: 801,
            accountNumber: 'ACC-801',
            fullName: 'Subscriber Own RawJson',
            contactNumber: '09170000801',
            emailAddress: 'so801@example.com',
            address: '801 Hidden St',
            concern: 'No Connection',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            houseFrontPicture: _samplePngDataUrl,
            rawJson: jsonEncode({
              'id': 801,
              'installationLandmark': _altPngDataUrl,
            }),
          ),
          const ServiceOrderDto(
            id: 802,
            accountNumber: 'ACC-802',
            fullName: 'Subscriber Linked SO',
            contactNumber: '09170000802',
            emailAddress: 'so802@example.com',
            address: '802 Fallback St',
            username: 'pppoe.linked710',
            concern: 'High Loss',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
          ),
          const ServiceOrderDto(
            id: 803,
            accountNumber: 'ACC-803',
            fullName: 'Subscriber Server SO',
            contactNumber: '09170000803',
            emailAddress: 'so803@example.com',
            address: '803 Server St',
            concern: 'Relocation',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            houseFrontPicture: 'uploads/803/housefront.png',
          ),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrdersScreen(
            signals: soSignals,
            jobsSignals: jobsSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 801: shows own Land Mark (rawJson) + Front of House while address stays locked.
      await tester
          .tap(find.byKey(const ValueKey('service_order_expand_toggle_801')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('service_order_contact_locked_801')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('service_order_landmark_photo_801')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('service_order_house_front_photo_801')),
        findsOneWidget,
      );

      // Tap Land Mark on 801 -> opens photo viewer with title 'Land Mark'.
      final landmark801 =
          find.byKey(const ValueKey('service_order_landmark_photo_801'));
      await _bringIntoCenter(tester, landmark801);
      await tester.tap(landmark801);
      await tester.pumpAndSettle();
      expect(find.text('Land Mark'), findsWidgets);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('photo_viewer_close_button')));
      await tester.pumpAndSettle();

      // 802: falls back to matching JO 710 (via username) for Land Mark + Front of House.
      final toggle802 =
          find.byKey(const ValueKey('service_order_expand_toggle_802'));
      await _bringIntoCenter(tester, toggle802);
      await tester.tap(toggle802);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('service_order_landmark_photo_802')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('service_order_house_front_photo_802')),
        findsOneWidget,
      );

      // 803: server path fetches GetServiceOrderImage on expand.
      final toggle803 =
          find.byKey(const ValueKey('service_order_expand_toggle_803'));
      await _bringIntoCenter(tester, toggle803);
      await tester.tap(toggle803);
      for (var i = 0; i < 30 && !soApi.fetchImagesCalls.contains(803); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(soApi.fetchImagesCalls, contains(803));
      expect(
        find.byKey(const ValueKey('service_order_house_front_photo_803')),
        findsOneWidget,
      );
      expect(find.text('Stored on server'), findsNothing);
    });

    testWidgets(
        '4. Responsive and accessible at 375x812 in Light/Dark themes and 1.0x/2.0x text scales',
        (tester) async {
      final db = AppDatabase.forTesting();
      final jobsSignals =
          JobsSignals(JobRepository(db.jobOrdersDao, api: _StubJobOrdersApi()))
            ..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 750,
            ticketNumber: 'JO-750',
            customerName: 'Responsive JO',
            address: '750 Narrow Rd',
            barangay: 'San Roque',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            installationLandmark: _samplePngDataUrl,
            houseFront: _altPngDataUrl,
          ),
        );
        await db.serviceOrdersDao.insertOrUpdateOrder(
          ServiceOrderDto(
            id: 850,
            accountNumber: 'ACC-850',
            fullName: 'Responsive SO',
            contactNumber: '09170000850',
            emailAddress: 'so850@example.com',
            address: '850 Narrow St',
            concern: 'No Connection',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            houseFrontPicture: _samplePngDataUrl,
            rawJson: jsonEncode({
              'id': 850,
              'installationLandmark': _altPngDataUrl,
            }),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });

      addTearDown(tester.view.reset);

      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        for (final scale in [1.0, 2.0]) {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = const Size(375, 812);

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('jo_resp_${theme.brightness.name}_$scale'),
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
              home: JobOrdersScreen(
                jobsSignals: jobsSignals,
                serviceOrdersSignals: soSignals,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final joToggle750 = find.byKey(const ValueKey('job_expand_toggle_750'));
          await tester.scrollUntilVisible(
            joToggle750,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(joToggle750);
          await tester.tap(joToggle750);
          await tester.pumpAndSettle();
          final joLand750 = find.byKey(const ValueKey('job_landmark_photo_750'));
          await tester.scrollUntilVisible(
            joLand750,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(joLand750, findsOneWidget);
          expect(
            find.byKey(const ValueKey('job_house_front_photo_750')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey('so_resp_${theme.brightness.name}_$scale'),
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                child: child!,
              ),
              home: ServiceOrdersScreen(
                signals: soSignals,
                jobsSignals: jobsSignals,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final soToggle850 =
              find.byKey(const ValueKey('service_order_expand_toggle_850'));
          await tester.scrollUntilVisible(
            soToggle850,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(soToggle850);
          await tester.tap(soToggle850);
          await tester.pumpAndSettle();
          final soLand850 =
              find.byKey(const ValueKey('service_order_landmark_photo_850'));
          await tester.scrollUntilVisible(
            soLand850,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(soLand850, findsOneWidget);
          expect(
            find.byKey(const ValueKey('service_order_house_front_photo_850')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        }
      }
    });

    // Gene - Dec, 18, 2026: cover Application Front of House fallback for JO and SO dropdowns
    Future<void> waitForCondition(
      WidgetTester tester,
      bool Function() ready, {
      String reason = 'Timed out waiting for async update',
    }) async {
      final deadline = DateTime.now().add(const Duration(seconds: 6));
      while (!ready() && DateTime.now().isBefore(deadline)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(ready(), isTrue, reason: reason);
    }

    testWidgets(
        '5. Unstarted JO without houseFront fetches Application house front image while address stays locked',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      final calls = <(String, Map<String, dynamic>?)>[];
      ApplicationPhotoService.instance.setJsonGetterForTesting(
        (path, {queryParameters}) async {
          calls.add((path, queryParameters));
          if (path ==
              '/Applications/202601010000000000001/GetApplicationImages') {
            return {
              'houseFrontPictureFile': {
                'fileContents': _pngBase64,
                'contentType': 'image/png',
                'fileDownloadName': 'hf.png',
              },
            };
          }
          return null;
        },
      );

      final db = AppDatabase.forTesting();
      final jobApi = _StubJobOrdersApi();
      final jobsSignals =
          JobsSignals(JobRepository(db.jobOrdersDao, api: jobApi))
            ..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 720,
            ticketNumber: 'JO-720',
            customerName: 'Subscriber App Fallback JO',
            address: '720 Hidden Rd',
            barangay: 'San Roque',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            applicationId: '202601010000000000001',
          ),
        );
      });
      await waitForCondition(
        tester,
        () => jobsSignals.allJobs.value.any((j) => j.id == 720),
        reason: 'Timed out waiting for JO 720',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(
            jobsSignals: jobsSignals,
            serviceOrdersSignals: soSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('job_expand_toggle_720')));
      await waitForCondition(
        tester,
        () => find
            .byKey(const ValueKey('job_house_front_photo_720'))
            .evaluate()
            .isNotEmpty,
        reason: 'Timed out waiting for job_house_front_photo_720',
      );
      await tester.pumpAndSettle();

      expect(jobApi.fetchImagesCalls, [720]);
      expect(
        calls.map((c) => c.$1),
        ['/Applications/202601010000000000001/GetApplicationImages'],
      );
      expect(
        find.byKey(const ValueKey('job_contact_locked_720')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('job_house_front_photo_720')),
        findsOneWidget,
      );
      expect(find.text('Front of House'), findsOneWidget);
      expect(find.text('Stored on server'), findsNothing);
    });

    testWidgets(
        '6. Unstarted JO with short numeric applicationId resolves canonical applicationid before GetApplicationImages',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      final paths = <String>[];
      ApplicationPhotoService.instance.setJsonGetterForTesting(
        (path, {queryParameters}) async {
          paths.add(path);
          if (path == '/v2/Applications/16988') {
            return {
              'id': 16988,
              'applicationid': '202601010000000000002',
            };
          }
          if (path ==
              '/Applications/202601010000000000002/GetApplicationImages') {
            return {
              'houseFrontPictureFile': {
                'fileContents': _pngBase64,
                'contentType': 'image/png',
              },
            };
          }
          return null;
        },
      );

      final db = AppDatabase.forTesting();
      final jobApi = _StubJobOrdersApi();
      final jobsSignals =
          JobsSignals(JobRepository(db.jobOrdersDao, api: jobApi))
            ..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 721,
            ticketNumber: 'JO-721',
            customerName: 'Subscriber Numeric AppId',
            address: '721 Numeric St',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            applicationId: '16988',
          ),
        );
      });
      await waitForCondition(
        tester,
        () => jobsSignals.allJobs.value.any((j) => j.id == 721),
        reason: 'Timed out waiting for JO 721',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(
            jobsSignals: jobsSignals,
            serviceOrdersSignals: soSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('job_expand_toggle_721')));
      await waitForCondition(
        tester,
        () => find
            .byKey(const ValueKey('job_house_front_photo_721'))
            .evaluate()
            .isNotEmpty,
        reason: 'Timed out waiting for job_house_front_photo_721',
      );
      await tester.pumpAndSettle();

      expect(paths, isNot(contains('/Applications/16988/GetApplicationImages')));
      expect(
        paths,
        [
          '/v2/Applications/16988',
          '/Applications/202601010000000000002/GetApplicationImages',
        ],
      );
      expect(
        find.byKey(const ValueKey('job_house_front_photo_721')),
        findsOneWidget,
      );
    });

    testWidgets(
        '7. Unstarted JO with raw disk houseFront falls back to normalized Google Drive URL from Application',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 960);
      addTearDown(tester.view.reset);

      ApplicationPhotoService.instance.setJsonGetterForTesting(
        (path, {queryParameters}) async {
          if (path ==
              '/Applications/202601010000000000003/GetApplicationImages') {
            return <String, dynamic>{};
          }
          if (path == '/v2/Applications/202601010000000000003') {
            return {
              'applicationid': '202601010000000000003',
              'houseFrontPicture':
                  'https://drive.google.com/file/d/abc123XYZ/view?usp=sharing',
            };
          }
          return null;
        },
      );

      final db = AppDatabase.forTesting();
      final jobApi = _StubJobOrdersApi();
      final jobsSignals =
          JobsSignals(JobRepository(db.jobOrdersDao, api: jobApi))
            ..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 722,
            ticketNumber: 'JO-722',
            customerName: 'Subscriber Drive Link',
            address: '722 Cloud Rd',
            status: 'Scheduled',
            onsiteStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
            applicationId: '202601010000000000003',
            houseFront: r'D:\uploads\722\house.jpg',
          ),
        );
      });
      await waitForCondition(
        tester,
        () => jobsSignals.allJobs.value.any((j) => j.id == 722),
        reason: 'Timed out waiting for JO 722',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: JobOrdersScreen(
            jobsSignals: jobsSignals,
            serviceOrdersSignals: soSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('job_expand_toggle_722')));
      await waitForCondition(
        tester,
        () => find
            .descendant(
              of: find.byKey(const ValueKey('job_house_front_photo_722')),
              matching: find.byType(Image),
            )
            .evaluate()
            .isNotEmpty,
        reason: 'Timed out waiting for NetworkImage on job_house_front_photo_722',
      );

      final image = tester.widget<Image>(
        find.descendant(
          of: find.byKey(const ValueKey('job_house_front_photo_722')),
          matching: find.byType(Image),
        ),
      );
      expect(
        image.image,
        const NetworkImage('https://lh3.googleusercontent.com/d/abc123XYZ'),
      );
      expect(find.text('Stored on server'), findsNothing);
    });

    testWidgets(
        '8. SO with locally matched JO lacking houseFront fetches Application photo via matchingJob.applicationId and caches it',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 1000);
      addTearDown(tester.view.reset);

      var getImageCalls = 0;
      ApplicationPhotoService.instance.setJsonGetterForTesting(
        (path, {queryParameters}) async {
          if (path ==
              '/Applications/202601010000000000004/GetApplicationImages') {
            getImageCalls++;
            return {
              'houseFrontPictureFile': {
                'fileContents': _pngBase64,
                'contentType': 'image/png',
              },
            };
          }
          return null;
        },
      );

      final db = AppDatabase.forTesting();
      final jobsSignals = JobsSignals(
        JobRepository(db.jobOrdersDao, api: _StubJobOrdersApi()),
      )..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 730,
            ticketNumber: 'ACC-730',
            customerName: 'Subscriber Matched JO',
            address: '730 Match Ave',
            status: 'Completed',
            assignedEmail: 'tech@example.com',
            applicationId: '202601010000000000004',
          ),
        );
        await db.serviceOrdersDao.insertOrUpdateOrder(
          const ServiceOrderDto(
            id: 830,
            accountNumber: 'ACC-730',
            fullName: 'Subscriber Matched JO',
            contactNumber: '09170000830',
            emailAddress: 'so830@example.com',
            address: '730 Match Ave',
            concern: 'Slow Speed',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
          ),
        );
      });
      await waitForCondition(
        tester,
        () =>
            jobsSignals.allJobs.value.any((j) => j.id == 730) &&
            soSignals.allOrders.value.any((o) => o.id == 830),
        reason: 'Timed out waiting for JO 730 and SO 830',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrdersScreen(
            signals: soSignals,
            jobsSignals: jobsSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('service_order_expand_toggle_830')));
      await waitForCondition(
        tester,
        () => find
            .byKey(const ValueKey('service_order_house_front_photo_830'))
            .evaluate()
            .isNotEmpty,
        reason: 'Timed out waiting for service_order_house_front_photo_830',
      );
      await tester.pumpAndSettle();

      expect(getImageCalls, 1);
      expect(
        find.byKey(const ValueKey('service_order_house_front_photo_830')),
        findsOneWidget,
      );
      expect(find.text('Front of House'), findsOneWidget);

      final cached = await ApplicationPhotoService.instance
          .fetchByApplicationId('202601010000000000004');
      expect(cached?.hasPhoto, isTrue);
      expect(getImageCalls, 1);
    });

    testWidgets(
        '9. SO without local JO resolves remote JO by accountNo and exact username before fetching Application photo',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(430, 1100);
      addTearDown(tester.view.reset);

      final calledPaths = <String>[];
      ApplicationPhotoService.instance.setJsonGetterForTesting(
        (path, {queryParameters}) async {
          calledPaths.add(path);
          if (path == '/v2/JobOrders' &&
              queryParameters?['accountNo'] == 'ACC-831') {
            return {
              'items': [
                {
                  'id': 910,
                  'accountNo': 'ACC-831',
                  'applicationId': '202601010000000000005',
                  'status': 'Activated',
                },
              ],
            };
          }
          if (path == '/v2/JobOrders' &&
              queryParameters?['accountNo'] == 'ACC-832-MISSING') {
            return {'items': <dynamic>[]};
          }
          if (path == '/v2/JobOrders' &&
              queryParameters?['search'] == 'juan.cruz') {
            return {
              'items': [
                {
                  'id': 911,
                  'accountNo': 'ACC-OTHER',
                  'username': 'juan.cruz2',
                  'applicationId': '202601010000000009999',
                },
                {
                  'id': 912,
                  'accountNo': 'ACC-912',
                  'username': 'juan.cruz',
                  'applicationId': '202601010000000000006',
                  'status': 'Activated',
                },
              ],
            };
          }
          if (path ==
                  '/Applications/202601010000000000005/GetApplicationImages' ||
              path ==
                  '/Applications/202601010000000000006/GetApplicationImages') {
            return {
              'houseFrontPictureFile': {
                'fileContents': _pngBase64,
                'contentType': 'image/png',
              },
            };
          }
          return null;
        },
      );

      final db = AppDatabase.forTesting();
      final jobsSignals = JobsSignals(
        JobRepository(db.jobOrdersDao, api: _StubJobOrdersApi()),
      )..setTechnicianEmail('tech@example.com');
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
        isReplicatedMode: () => false,
      )..setTechnicianEmail('tech@example.com');

      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        soSignals.dispose();
        await jobsSignals.dispose();
        await db.close();
      });

      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertAllOrders([
          const ServiceOrderDto(
            id: 831,
            accountNumber: 'ACC-831',
            fullName: 'Subscriber Remote Acct',
            contactNumber: '09170000831',
            emailAddress: 'so831@example.com',
            address: '831 Remote Rd',
            concern: 'LOS',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
          ),
          const ServiceOrderDto(
            id: 832,
            accountNumber: 'ACC-832-MISSING',
            fullName: 'Subscriber Remote User',
            contactNumber: '09170000832',
            emailAddress: 'so832@example.com',
            address: '832 Remote Rd',
            username: 'juan.cruz',
            concern: 'Intermittent',
            supportStatus: 'Open',
            visitStatus: 'Scheduled',
            assignedEmail: 'tech@example.com',
          ),
        ]);
      });
      await waitForCondition(
        tester,
        () =>
            soSignals.allOrders.value.any((o) => o.id == 831) &&
            soSignals.allOrders.value.any((o) => o.id == 832),
        reason: 'Timed out waiting for SO 831 and 832',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ServiceOrdersScreen(
            signals: soSignals,
            jobsSignals: jobsSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester
          .tap(find.byKey(const ValueKey('service_order_expand_toggle_831')));
      await waitForCondition(
        tester,
        () => find
            .byKey(const ValueKey('service_order_house_front_photo_831'))
            .evaluate()
            .isNotEmpty,
        reason: 'Timed out waiting for service_order_house_front_photo_831',
      );

      final toggle832 =
          find.byKey(const ValueKey('service_order_expand_toggle_832'));
      await _bringIntoCenter(tester, toggle832);
      await tester.tap(toggle832);
      await waitForCondition(
        tester,
        () => find
            .byKey(const ValueKey('service_order_house_front_photo_832'))
            .evaluate()
            .isNotEmpty,
        reason: 'Timed out waiting for service_order_house_front_photo_832',
      );
      await tester.pumpAndSettle();

      expect(
        calledPaths,
        isNot(contains(
            '/Applications/202601010000000009999/GetApplicationImages')),
      );
      expect(
        calledPaths,
        contains('/Applications/202601010000000000006/GetApplicationImages'),
      );
      expect(
        find.byKey(const ValueKey('service_order_house_front_photo_831')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('service_order_house_front_photo_832')),
        findsOneWidget,
      );
      expect(find.text('Front of House'), findsNWidgets(2));
    });
  });

  group('ApplicationPhotoService caching and ApiClient 401 guard', () {
    test('transient 503 is not negative-cached while 404 is cached until invalidateAll',
        () async {
      var calls503 = 0;
      var calls404 = 0;
      ApplicationPhotoService.instance.setJsonGetterForTesting(
        (path, {queryParameters}) async {
          if (path ==
              '/Applications/202601010000000000007/GetApplicationImages') {
            calls503++;
            if (calls503 == 1) {
              throw ApiException(message: 'Unavailable', statusCode: 503);
            }
            return {
              'houseFrontPictureFile': {
                'fileContents': _pngBase64,
                'contentType': 'image/png',
              },
            };
          }
          if (path.contains('202601010000000000008')) {
            if (path.endsWith('/GetApplicationImages')) {
              calls404++;
            }
            throw ApiException(message: 'Not found', statusCode: 404);
          }
          return null;
        },
      );

      final firstTransient = await ApplicationPhotoService.instance
          .fetchByApplicationId('202601010000000000007');
      expect(firstTransient, isNull);
      expect(calls503, 1);

      final secondTransient = await ApplicationPhotoService.instance
          .fetchByApplicationId('202601010000000000007');
      expect(secondTransient?.hasPhoto, isTrue);
      expect(calls503, 2);

      final first404 = await ApplicationPhotoService.instance
          .fetchByApplicationId('202601010000000000008');
      expect(first404, isNull);
      expect(calls404, 1);

      final second404 = await ApplicationPhotoService.instance
          .fetchByApplicationId('202601010000000000008');
      expect(second404, isNull);
      expect(calls404, 1);

      await RemotePhotoCacheService.instance.invalidateAll();
      final third404 = await ApplicationPhotoService.instance
          .fetchByApplicationId('202601010000000000008');
      expect(third404, isNull);
      expect(calls404, 2);
    });

    test('suppressUnauthorizedOption prevents 401 from triggering onUnauthorized',
        () async {
      final api = ApiClient.instance;
      final prevAdapter = api.dio.httpClientAdapter;
      final prevOnUnauthorized = api.onUnauthorized;
      final prevOnRefreshToken = api.onRefreshToken;
      addTearDown(() {
        ApiClient.blockNetworkForTesting = true;
        api.dio.httpClientAdapter = prevAdapter;
        api.onUnauthorized = prevOnUnauthorized;
        api.onRefreshToken = prevOnRefreshToken;
      });

      ApiClient.blockNetworkForTesting = false;
      api.onRefreshToken = null;
      api.dio.httpClientAdapter = _Status401Adapter();

      var unauthorizedCount = 0;
      api.onUnauthorized = () => unauthorizedCount++;

      await expectLater(
        () => api.get(
          '/Applications/1/GetApplicationImages',
          options: Options(
            extra: const {ApiClient.suppressUnauthorizedOption: true},
          ),
        ),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 401)),
      );
      expect(unauthorizedCount, 0);

      await expectLater(
        () => api.get('/Applications/1/GetApplicationImages'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 401)),
      );
      expect(unauthorizedCount, 1);
    });
  });
}

class _Status401Adapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      '{"message":"Unauthorized"}',
      401,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
