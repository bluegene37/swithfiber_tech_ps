import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/utils/data_url.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_card.dart';

class _MockApi extends ServiceOrdersApi {
  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async => [];

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> body) async {
    return true;
  }
}

void main() {
  late AppDatabase db;
  late Directory tempDir;

  setUp(() {
    db = AppDatabase.forTesting();
    tempDir =
        Directory.systemTemp.createTempSync('service_orders_concern_test_');
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  const samplePullout = ServiceOrderDto(
    id: 101,
    accountNumber: 'SO-101',
    fullName: 'Alice Johnson',
    contactNumber: '09171111111',
    emailAddress: 'alice@example.com',
    address: '101 Apple St',
    concern: 'Pullout',
    priorityLevel: 'Normal',
    visitStatus: 'Scheduled',
    isSynced: true,
  );

  const sampleNoConnection = ServiceOrderDto(
    id: 102,
    accountNumber: 'SO-102',
    fullName: 'Bob Smith',
    contactNumber: '09172222222',
    emailAddress: 'bob@example.com',
    address: '102 Banana St',
    concern: 'No Connection',
    priorityLevel: 'Urgent',
    visitStatus: 'Scheduled',
    isSynced: false,
  );

  const sampleHighLoss = ServiceOrderDto(
    id: 103,
    accountNumber: 'SO-103',
    fullName: 'Charlie Davis',
    contactNumber: '09173333333',
    emailAddress: 'charlie@example.com',
    address: '103 Cherry St',
    concern: 'High Loss',
    priorityLevel: 'High',
    visitStatus: 'Scheduled',
    isSynced: true,
  );

  group('Concern Filtering in ServiceOrdersSignals', () {
    test('filters orders by concern accurately', () {
      final signals = ServiceOrdersSignals(dao: db.serviceOrdersDao);
      addTearDown(signals.dispose);

      signals.allOrders.value = [
        samplePullout,
        sampleNoConnection,
        sampleHighLoss,
      ];

      expect(signals.filteredOrders.value.length, 3);

      // Filter by Pullout
      signals.concernFilter.value = 'Pullout';
      expect(signals.filteredOrders.value.length, 1);
      expect(signals.filteredOrders.value.single.id, 101);

      // Filter by No Connection
      signals.concernFilter.value = 'No Connection';
      expect(signals.filteredOrders.value.length, 1);
      expect(signals.filteredOrders.value.single.id, 102);

      // Filter by High Loss
      signals.concernFilter.value = 'High Loss';
      expect(signals.filteredOrders.value.length, 1);
      expect(signals.filteredOrders.value.single.id, 103);

      // Combined with priority
      signals.concernFilter.value = 'All';
      signals.priorityFilter.value = 'Urgent';
      expect(signals.filteredOrders.value.length, 1);
      expect(signals.filteredOrders.value.single.id, 102);

      // Reset
      signals.priorityFilter.value = 'All';
      signals.concernFilter.value = 'All';
      expect(signals.filteredOrders.value.length, 3);
    });
  });

  group('ServiceOrderCard UI indicators', () {
    testWidgets('shows cloud_upload icon when isSynced is false',
        (tester) async {
      final signals = ServiceOrdersSignals(dao: db.serviceOrdersDao);
      addTearDown(signals.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ServiceOrderCard(
              order: sampleNoConnection, // isSynced == false
              signals: signals,
            ),
          ),
        ),
      );

      expect(find.byIcon(CupertinoIcons.cloud_upload), findsOneWidget);
    });

    testWidgets('hides cloud_upload icon when isSynced is true',
        (tester) async {
      final signals = ServiceOrdersSignals(dao: db.serviceOrdersDao);
      addTearDown(signals.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ServiceOrderCard(
              order: samplePullout, // isSynced == true
              signals: signals,
            ),
          ),
        ),
      );

      expect(find.byIcon(CupertinoIcons.cloud_upload), findsNothing);
    });
  });

  group('ServiceOrderDetailScreen Pullout Remarks', () {
    testWidgets(
        'renders pullout remarks text field and persists pullout remarks',
        (tester) async {
      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = const Size(402 * 3.0, 874 * 3.0);
      addTearDown(tester.view.reset);

      final mockApi = _MockApi();
      final signals =
          ServiceOrdersSignals(api: mockApi, dao: db.serviceOrdersDao);
      addTearDown(signals.dispose);

      // Gene - Dec, 14, 2026: valid 1x1 PNG for required SO photos in pullout test
      const validPngDataUrl =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

      // Gene - Nov, 25, 2026: Seed active Start timestamp so pullout remarks editing and completion are unlocked.
      await tester.runAsync(() async {
        /*
        await db.serviceOrdersDao.insertOrUpdateOrder(
            samplePullout.copyWith(
                startTimestamp: DateTime.utc(2026, 11, 25, 8, 0)),
            synced: true);
        */
        // Gene - Dec, 14, 2026: fill required SO Done fields for pullout remarks test
        await db.serviceOrdersDao.insertOrUpdateOrder(
            samplePullout.copyWith(
              repairCategory: 'Pullout',
              visitRemarks: 'Pulled out ONU',
              connectionRemarks: 'Disconnected',
              image1: validPngDataUrl,
              image2: validPngDataUrl,
              image3: validPngDataUrl,
              houseFrontPicture: validPngDataUrl,
              clientSignature: validPngDataUrl,
              startTimestamp: DateTime.utc(2026, 11, 25, 8, 0),
            ),
            synced: true);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: ServiceOrderDetailScreen(
            orderId: 101,
            signals: signals,
          ),
        ),
      );
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      // Pullout uses unified Technician / Pullout Remarks instead of a duplicate pullout_remarks_field
      expect(find.byKey(const ValueKey('pullout_remarks_field')), findsNothing);
      final remarksFinder =
          find.byKey(const ValueKey('technician_remarks_field'));
      await tester.scrollUntilVisible(
        remarksFinder,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(remarksFinder, findsOneWidget);
      expect(find.text('Technician / Pullout Remarks'), findsWidgets);

      // Enter remarks
      await tester.enterText(
          remarksFinder, 'Recovered ONU SN HWTC123 with 12V adapter.');
      await tester.pump();

      // Complete service order
      final completeButton = find.text('Complete service order');
      expect(completeButton, findsOneWidget);
      await tester.tap(completeButton);
      await tester.pump();

      // Check SQLite order was updated with pulloutRemarks
      // The tap's write and this read both run on PowerSync's isolate, on
      // real time, so poll cleanly across async frames until SQLite persists.
      ServiceOrderDto? updatedInDb;
      /*
      for (var i = 0; i < 40; i++) {
      */
      // Gene - Dec, 14, 2026: allow enough poll headroom for 5 local photo writes on macOS
      for (var i = 0; i < 80; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          updatedInDb = await db.serviceOrdersDao.getOrderById(101);
        });
        await tester.pump();
        if (updatedInDb?.visitStatus == 'Done' &&
            updatedInDb?.pulloutRemarks != null) {
          break;
        }
      }
      await tester.pumpAndSettle();
      expect(updatedInDb, isNotNull);
      expect(updatedInDb!.pulloutRemarks,
          'Recovered ONU SN HWTC123 with 12V adapter.');
      expect(updatedInDb!.visitRemarks,
          'Recovered ONU SN HWTC123 with 12V adapter.');
      expect(updatedInDb!.visitStatus, 'Done');
    });

    test(
        'submitCompletion offloads and saves houseFrontPicture to the local database',
        () async {
      final mockApi = _MockApi();
      final signals =
          ServiceOrdersSignals(api: mockApi, dao: db.serviceOrdersDao);
      addTearDown(signals.dispose);

      final dummyPngBytes =
          Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final houseFrontDataUrl =
          DataUrl.encode(dummyPngBytes, mimeType: 'image/png');

      final updated = samplePullout.copyWith(
        houseFrontPicture: houseFrontDataUrl,
        visitStatus: 'Done',
      );

      final success = await signals.submitCompletion(updated);
      expect(success, isTrue);

      final saved = await db.serviceOrdersDao.getOrderById(101);
      expect(saved, isNotNull);
      expect(saved!.houseFrontPicture, isNotNull);
      expect(saved.houseFrontPicture, contains('house_front'));
      expect(File(saved.houseFrontPicture!).existsSync(), isTrue);
    });
  });
}
