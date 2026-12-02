// Gene - Dec, 2, 2026: regression tests for Dec 2 mobile QA fixes
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/services/location_service.dart';
import 'package:swithfiber_tech_ps/core/widgets/status_rail_row.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/job_history_tile.dart';
import 'package:swithfiber_tech_ps/features/reports/signals/report_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/widgets/service_order_history_tile.dart';

class _StubJobsApi extends JobOrdersApi {
  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async => [];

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
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> body) async =>
      true;
}

void main() {
  group('Dec 2 QA Mobile Fixes', () {
    test('JobOrderDto resolves numeric planId string to planName via catalog',
        () {
      JobOrderDto.clearMemoryCaches();
      final job = JobOrderDto.fromJson({
        'id': 4329,
        'ticketNumber': 'JO-4329',
        'firstName': 'QATest',
        'lastName': 'SwitchFiber',
        'address': '123 Test St',
        'planId': '2',
        'status': 'Completed',
      });
      expect(job.planId, 2);
      expect(job.planName, 'SwitchConnect - P799');
    });

    test(
        'JobOrderDto.landmarkRemarks ignores placeholder Online Application and keeps real landmarks',
        () {
      final placeholderOnly = JobOrderDto(
        id: 1,
        ticketNumber: 'JO-1',
        customerName: 'Test',
        address: 'Addr',
        remarks: 'Online Application - GPS(lat, lng) 14.47, 121.19',
      );
      expect(placeholderOnly.landmarkRemarks, isNull);

      final withRealLandmark = JobOrderDto.fromJson({
        'id': 2,
        'ticketNumber': 'JO-2',
        'firstName': 'A',
        'lastName': 'B',
        'address': 'Addr',
        'remarks': 'Online Application - auto',
        'firstNearestLandmark': 'Across Blue Gate',
      });
      expect(withRealLandmark.landmarkRemarks, 'Across Blue Gate');
    });

    test(
        'JobOrderDto and JobOrdersDao persist lcpId, lcp_id, vlanId, portId, BoxReadingImage, and items',
        () async {
      final db = AppDatabase.forTesting();
      addTearDown(db.close);

      await db.jobOrdersDao.insertOrUpdateJob(JobOrderDto(
        id: 4329,
        ticketNumber: 'JO-4329',
        customerName: 'QA User',
        address: 'Binangonan',
        status: 'Scheduled',
      ));

      await db.jobOrdersDao.updateJobCompletion(
        id: 4329,
        status: 'Completed',
        onsiteStatus: 'Done',
        onsiteRemarks: 'Installed cleanly',
        modemRouterSN: 'ONT-QA-20261202',
        routerModel: 'Huawei 5v5',
        nap: 'NAP 001',
        lcp: 'LCP 01',
        port: 'PORT 001',
        vlan: '1000',
        vlanId: 1000,
        materialsUsed: const {
          'Drop Cable (m)': 50,
          'SC/APC Fast Connector': 2,
        },
        isSynced: false,
      );

      final rawRow = await db.db.get(
        'SELECT lcp, lcp_id, nap, nap_id, port, port_id, vlan, vlan_id, item_name_2, item_quantity_2 FROM job_orders WHERE id = 4329',
      );
      expect(rawRow['lcp'], 'LCP 01');
      expect(rawRow['lcp_id'], 'LCP 01');
      expect(rawRow['nap'], 'NAP 001');
      expect(rawRow['nap_id'], 'NAP 001');
      expect(rawRow['port'], 'PORT 001');
      expect(rawRow['port_id'], 'PORT 001');
      expect(rawRow['vlan_id'], '1000');
      expect(rawRow['item_name_2'], 'SC/APC Fast Connector');
      expect(rawRow['item_quantity_2'], '2');

      const tinyPngDataUrl =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
      final dto = JobOrderDto(
        id: 4329,
        ticketNumber: 'JO-4329',
        customerName: 'QA User',
        address: 'Binangonan',
        lcp: 'LCP 01',
        nap: 'NAP 001',
        port: 'PORT 001',
        vlan: '1000',
        boxReadingImage: tinyPngDataUrl,
        materialsUsed: const {
          'Drop Cable (m)': 50,
          'SC/APC Fast Connector': 2,
        },
      );
      final apiJson = dto.toApiJson();
      expect(apiJson['lcpId'], 'LCP 01');
      expect(apiJson['napId'], 'NAP 001');
      expect(apiJson['portId'], 'PORT 001');
      expect(apiJson['vlanId'], '1000');
      expect(apiJson['itemName2'], 'SC/APC Fast Connector');
      expect(apiJson['itemQuantity2'], '2');

      final FormData form = await dto.toMultipartFormData();
      expect(form.files.any((f) => f.key == 'BoxReadingImage'), isTrue);
    });

    test('LocationService clamps >=100km to >99 km and deduplicates places',
        () {
      final loc = LocationService();
      expect(loc.formatDistance(85), '85 m');
      expect(loc.formatDistance(1500), '1.5 km');
      expect(loc.formatDistance(11263000), '>99 km');
      expect(
        LocationService.formatDisplayPlace(
          'Batingan',
          barangay: 'Batingan',
          city: 'Binangonan',
        ),
        'Batingan, Binangonan',
      );
      expect(
        LocationService.formatDisplayPlace(
          '123 Mabini St, Batingan',
          barangay: 'batingan',
          city: 'Binangonan',
        ),
        '123 Mabini St, Batingan, Binangonan',
      );
    });

    test('JobHistoryTile uses local time when formatting UTC historyDate', () {
      final utcDate = DateTime.utc(2026, 12, 1, 22, 30);
      final expected = DateFormat('MMM d, yyyy').format(utcDate.toLocal());
      final job = JobOrderDto(
        id: 99,
        ticketNumber: 'JO-99',
        customerName: 'Local Date Check',
        address: 'Binangonan',
        status: 'Completed',
        dateInstalled: utcDate,
      );
      expect(JobHistoryTile.dateLabel(job), expected);
    });

    test('ReportSignals does not write default -19.5 dBm when untouched',
        () async {
      final db = AppDatabase.forTesting();
      final repo = JobRepository(db.jobOrdersDao, api: _StubJobsApi());
      addTearDown(db.close);

      await db.jobOrdersDao.insertOrUpdateJob(JobOrderDto(
        id: 500,
        ticketNumber: 'JO-500',
        customerName: 'Signal Test',
        address: 'Binangonan',
        status: 'Scheduled',
      ));

      final signals = ReportSignals();
      signals.setJobOrder((await db.jobOrdersDao.getJobById(500))!);
      expect(signals.opticalPowerRecorded.value, isFalse);

      signals.routerSerial.value = 'SN-TEST';
      signals.signature.value =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
      await signals.submitReport(repo);

      final saved = await db.jobOrdersDao.getJobById(500);
      expect(saved?.opticalPower, isNull);

      signals.setOpticalPower(-18.4);
      expect(signals.opticalPowerRecorded.value, isTrue);
      await signals.submitReport(repo);
      final updated = await db.jobOrdersDao.getJobById(500);
      expect(updated?.opticalPower, -18.4);
    });

    testWidgets(
        'ServiceOrderHistoryTile hides legacy numeric repairCategory ID and deduplicates barangay',
        (tester) async {
      final order = ServiceOrderDto(
        id: 884,
        accountNumber: '1234',
        fullName: 'Test Subscriber',
        contactNumber: '09171234567',
        emailAddress: 'qa@example.com',
        address: 'Batingan',
        barangay: 'Batingan',
        city: 'Binangonan',
        concern: 'Slow Internet',
        repairCategory: '20260822153143',
        visitStatus: 'Done',
        supportStatus: 'Resolved',
        modifiedDate: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ServiceOrderHistoryTile(order: order),
          ),
        ),
      );

      expect(find.text('Batingan, Binangonan'), findsOneWidget);
      expect(find.textContaining('20260822153143'), findsNothing);
      expect(find.textContaining('Slow Internet'), findsOneWidget);
    });

    testWidgets(
        'ServiceOrderDetailScreen falls back from numeric repairCategory ID and StatusRailRow scales distance cleanly',
        (tester) async {
      final db = AppDatabase.forTesting();
      final soSignals = ServiceOrdersSignals(
        api: _StubServiceOrdersApi(),
        dao: db.serviceOrdersDao,
      );
      addTearDown(() async {
        soSignals.dispose();
        await db.close();
      });

      final order = ServiceOrderDto(
        id: 884,
        accountNumber: '1234',
        fullName: 'Test Subscriber',
        contactNumber: '09171234567',
        emailAddress: 'qa@example.com',
        address: 'Batingan',
        barangay: 'Batingan',
        city: 'Binangonan',
        concern: 'Slow Internet',
        repairCategory: '20260822153143',
        visitStatus: 'Done',
        supportStatus: 'Resolved',
        rawJson: jsonEncode({'id': 884, 'concern': 'Slow Internet'}),
      );
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(order);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      soSignals.allOrders.value = [order];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const StatusRailRow(
                  leading: '>99 km',
                  railColor: Colors.blue,
                  title: 'Test Row',
                  statusLabel: 'Scheduled',
                ),
                Expanded(
                  child: ServiceOrderDetailScreen(
                    orderId: 884,
                    signals: soSignals,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('>99 km'), findsOneWidget);
      expect(find.text('20260822153143'), findsNothing);
    });
  });
}
