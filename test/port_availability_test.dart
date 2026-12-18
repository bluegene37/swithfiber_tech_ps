// Gene - Dec, 13, 2026: Unit and widget tests for LCP-NAP-PORT availability, used_ports offline sync, fallback rules, disabled pickers, and pre-submit checks.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:powersync/powersync.dart' hide Column;
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/port_availability_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/lookups_sync_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/widgets/port_tile_grid.dart';
import 'package:swithfiber_tech_ps/core/widgets/searchable_picker_sheet.dart';
import 'package:swithfiber_tech_ps/features/auth/services/auth_service.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/models/lcp_nap_model.dart';
import 'package:swithfiber_tech_ps/features/reports/screens/create_report_screen.dart';
import 'package:swithfiber_tech_ps/features/reports/signals/report_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/screens/service_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';

class _CapturedGatewayRequest {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;

  const _CapturedGatewayRequest({
    required this.method,
    required this.uri,
    required this.headers,
  });
}

class _MockPortGatewayAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedGatewayRequest req) handler;
  final List<_CapturedGatewayRequest> requests = [];

  _MockPortGatewayAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final req = _CapturedGatewayRequest(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: options.headers,
    );
    requests.add(req);
    return handler(req);
  }

  @override
  void close({bool force = false}) {}
}

class _StubServiceOrdersApi extends ServiceOrdersApi {
  int updateCalls = 0;

  @override
  Future<bool> updateServiceOrder(int id, Map<String, dynamic> payload) async {
    updateCalls++;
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
  }) async =>
      true;
  */
  // Gene - Dec, 13, 2026: legacy updateTiming override removed after Work Clocks v2 migration
}

ResponseBody _jsonBody(
  Object body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...?headers,
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Gene - Dec, 14, 2026: reusable 1x1 PNG fixture for required report media checks
  const validPngDataUrl =
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

  late Directory tempDir;
  var dbSeq = 0;

  setUp(() {
    ApiClient.blockNetworkForTesting = true;
    tempDir = Directory.systemTemp.createTempSync('sf_port_avail_test_');
    FlutterSecureStorage.setMockInitialValues({});
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
  });

  tearDown(() {
    ApiClient.blockNetworkForTesting = false;
    PhotoStorageService.instance.setDirectoryForTesting(null);
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<AppDatabase> openLocalDb() async {
    final psDb = Zone.root.run(
      () => PowerSyncDatabase(
        schema: powerSyncSchema,
        path: p.join(tempDir.path, 'port_avail_${++dbSeq}.db'),
      ),
    );
    await psDb.initialize();
    return AppDatabase(psDb);
  }

  Future<void> seedCatalogAndBoxes(AppDatabase db) async {
    await db.lookupsDao.replaceAllLookups({
      'plans': [
        {'id': 1, 'name': 'SwitchLite - P699', 'amount': 699},
      ],
      'lcp': [
        {'id': 14, 'name': 'LCP 014'},
        {'id': 15, 'name': 'LCP 015'},
      ],
      'nap': [
        {'id': 4, 'name': 'NAP 004'},
        {'id': 5, 'name': 'NAP 005'},
      ],
      'ports': [
        for (var i = 1; i <= 16; i++)
          {'id': i, 'name': 'PORT ${i.toString().padLeft(3, '0')}'},
      ],
      'used_ports': [
        {
          'id': '101',
          'lcp': 'LCP 014',
          'nap': 'NAP 004',
          'port': 'PORT 001',
          'lcp_nap': 'LCP 014 NAP 004',
          'lcp_nap_port': 'LCP 014 NAP 004 PORT 001',
          'billing_status': 'Active',
          'billing_status_code': 'BILL_ACT',
        },
        {
          'id': '102',
          'lcp': 'lcp 14',
          'nap': 'nap 4',
          'port': 'Port 3',
          'lcp_nap': 'LCP 014 NAP 004',
          'lcp_nap_port': 'LCP 014 NAP 004 PORT 003',
          'billing_status': 'Freeze',
          'billing_status_code': 'BILL_FRZ',
        },
        // Box LCP 015 NAP 005 is an 8-port box with overflow occupied PORT 011
        {
          'id': '201',
          'lcp': 'LCP 015',
          'nap': 'NAP 005',
          'port': 'PORT 011',
          'billing_status': 'VIP',
          'billing_status_code': 'BILL_VIP',
        },
        // Full 16-port box LCP 014 NAP 005
        for (var i = 1; i <= 16; i++)
          {
            'id': '${300 + i}',
            'lcp': 'LCP 014',
            'nap': 'NAP 005',
            'port': 'PORT ${i.toString().padLeft(3, '0')}',
            'billing_status': 'Active',
            'billing_status_code': 'BILL_ACT',
          },
      ],
    });

    await db.lcpNapLocationsDao.insertAllLocations([
      LcpNapDto(
        id: 1,
        lcp: 'LCP 014',
        nap: 'NAP 004',
        lcpNap: 'LCP 014 NAP 004',
        portTotal: 8,
      ),
      LcpNapDto(
        id: 2,
        lcp: 'LCP 015',
        nap: 'NAP 005',
        lcpNap: 'LCP 015 NAP 005',
        portTotal: 8,
      ),
      LcpNapDto(
        id: 3,
        lcp: 'LCP 014',
        nap: 'NAP 005',
        lcpNap: 'LCP 014 NAP 005',
        portTotal: 16,
      ),
    ]);
  }

  group('Schema, Lookups, and Subset used_ports Refresh', () {
    test('Schema defines local-only used_ports table with required indexes', () {
      /*
      expect(powerSyncSchema.tables.length, 25);
      expect(powerSyncReplicatedSchema.tables.length, 25);
      */
      // Gene - Dec, 17, 2026: PowerSync v17 adds team_transfer_forms & team_transfer_form_items (37 total)
      expect(powerSyncSchema.tables.length, 37);
      expect(powerSyncReplicatedSchema.tables.length, 37);
      expect(() => powerSyncSchema.validate(), returnsNormally);
      expect(() => powerSyncReplicatedSchema.validate(), returnsNormally);

      final usedPorts = powerSyncReplicatedSchema.tables
          .firstWhere((t) => t.name == 'used_ports');
      expect(usedPorts.localOnly, isTrue);
      expect(
        usedPorts.columns.map((c) => c.name).toList(),
        [
          'lcp',
          'nap',
          'port',
          'lcp_nap',
          'lcp_nap_port',
          'billing_status',
          'billing_status_code',
        ],
      );
      expect(
        usedPorts.indexes.map((i) => i.name),
        containsAll(['idx_used_ports_lcp_nap_port', 'idx_used_ports_combo']),
      );
    });

    test(
        'LookupsSyncService keeps used_ports intact on older gateways and refreshes subset with separate ETag',
        () async {
      final db = await openLocalDb();
      var callStep = 0;
      final adapter = _MockPortGatewayAdapter((req) async {
        callStep++;
        expect(req.uri.path, '/api/sync/lookups');
        if (callStep == 1) {
          return _jsonBody(
            {
              'tables': {
                'plans': [
                  {'id': 1, 'name': 'Fiber 699', 'amount': 699},
                ],
                'used_ports': [
                  {
                    'id': '1',
                    'lcp': 'LCP 014',
                    'nap': 'NAP 004',
                    'port': 'PORT 002',
                    'billing_status': 'Active',
                    'billing_status_code': 'BILL_ACT',
                  },
                ],
              },
            },
            headers: {
              'etag': ['"full-etag-1"'],
            },
          );
        }
        if (callStep == 2) {
          // Simulates older gateway without used_ports key.
          return _jsonBody(
            {
              'tables': {
                'plans': [
                  {'id': 2, 'name': 'Fiber 999', 'amount': 999},
                ],
              },
            },
            headers: {
              'etag': ['"full-etag-legacy"'],
            },
          );
        }
        expect(req.uri.queryParameters['tables'], 'used_ports');
        return _jsonBody(
          {
            'tables': {
              'used_ports': [
                {
                  'id': '9',
                  'lcp': 'LCP 014',
                  'nap': 'NAP 004',
                  'port': 'PORT 006',
                  'billing_status': 'Active',
                  'billing_status_code': 'BILL_ACT',
                },
              ],
            },
          },
          headers: {
            'etag': ['"used-ports-etag-1"'],
          },
        );
      });

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-token',
        });
        final gateway = PowerSyncGatewayClient(
          baseUrl: 'https://gateway.example.com',
          dio: Dio()..httpClientAdapter = adapter,
        );
        final syncSvc = LookupsSyncService(
          lookupsDao: db.lookupsDao,
          gatewayClient: gateway,
          authService: AuthService(gatewayClient: gateway),
        );

        // 1. Full lookups sync stores full ETag + used_ports row.
        expect(await syncSvc.sync(), isTrue);
        expect(
          await SecureStorageService.instance.read(AppConstants.keyLookupsEtag),
          '"full-etag-1"',
        );
        expect((await db.lookupsDao.getRawTable('used_ports')).length, 1);

        // 2. Full sync without used_ports key preserves existing used_ports rows.
        expect(await syncSvc.sync(ignoreEtag: true), isTrue);
        final plansAfterLegacy = await db.lookupsDao.getPlans();
        expect(plansAfterLegacy.single.name, 'Fiber 999');
        expect((await db.lookupsDao.getRawTable('used_ports')).length, 1);

        // 3. Targeted refreshUsedPorts() uses keyUsedPortsEtag without clobbering keyLookupsEtag or plans.
        expect(await syncSvc.refreshUsedPorts(), isTrue);
        expect(
          await SecureStorageService.instance.read(AppConstants.keyLookupsEtag),
          '"full-etag-legacy"',
        );
        expect(
          await SecureStorageService.instance
              .read(AppConstants.keyUsedPortsEtag),
          '"used-ports-etag-1"',
        );
        final usedRows = await db.lookupsDao.getRawTable('used_ports');
        expect(usedRows.single['port'], 'PORT 006');
        expect(usedRows.single['lcp_nap_port'], 'LCP 014 NAP 004 PORT 006');
        expect((await db.lookupsDao.getPlans()).single.name, 'Fiber 999');
      } finally {
        await db.close();
      }
    });
  });

  group('PortAvailabilityService Offline & Online-First Logic', () {
    test(
        'Handles 8-port, 16-port full, 8-port overflow to PORT 011, and missing location fallback offline',
        () async {
      final db = await openLocalDb();
      try {
        await seedCatalogAndBoxes(db);
        final service = PortAvailabilityService.custom(
          database: db,
          gatewayClient: PowerSyncGatewayClient(baseUrl: ''),
          isOnline: () => false,
        );

        // 1. 8-port box with 2 occupied ports (trimmed + case-insensitive matching, zero self-exclusion).
        final box8 = await service.getPortsForBox(
          lcp: '  LCP 014 ',
          nap: 'nap 004',
        );
        expect(box8, isNotNull);
        expect(box8!.fromLiveGateway, isFalse);
        expect(box8.boxPortTotal, 8);
        expect(box8.portTotal, 8);
        expect(box8.usedCount, 2);
        expect(box8.availableCount, 6);
        expect(box8.isFull, isFalse);
        expect(box8.findPort('PORT 001')?.disabled, isTrue);
        expect(box8.findPort('PORT 001')?.billingStatus, 'Active');
        expect(box8.findPort('PORT 003')?.disabled, isTrue);
        expect(box8.findPort('PORT 002')?.disabled, isFalse);

        // 2. 16-port full box.
        final fullBox = await service.getPortsForBox(
          lcp: 'LCP 014',
          nap: 'NAP 005',
        );
        expect(fullBox!.portTotal, 16);
        expect(fullBox.usedCount, 16);
        expect(fullBox.availableCount, 0);
        expect(fullBox.isFull, isTrue);

        // 3. 8-port box with occupied PORT 011 expands to 16 so PORT 011 is shown & disabled.
        final overflowBox = await service.getPortsForBox(
          lcp: 'LCP 015',
          nap: 'NAP 005',
        );
        expect(overflowBox!.boxPortTotal, 8);
        expect(overflowBox.portTotal, 16);
        expect(overflowBox.usedCount, 1);
        expect(overflowBox.availableCount, 15);
        expect(overflowBox.findPort('PORT 011')?.disabled, isTrue);

        // 4. Missing lcp_nap_locations entry defaults cleanly to 16 ports.
        final missingLocBox = await service.getPortsForBox(
          lcp: 'LCP 999',
          nap: 'NAP 999',
        );
        expect(missingLocBox!.portTotal, 16);
        expect(missingLocBox.availableCount, 16);

        // 5. Offline single-port pre-submit checks.
        final occupiedCheck = await service.checkPortAvailable(
          lcp: 'LCP 014',
          nap: 'NAP 004',
          port: 'PORT 001',
        );
        expect(occupiedCheck!.disabled, isTrue);
        expect(occupiedCheck.isAvailable, isFalse);

        final freeCheck = await service.checkPortAvailable(
          lcp: 'LCP 014',
          nap: 'NAP 004',
          port: 'PORT 005',
        );
        expect(freeCheck!.disabled, isFalse);
        expect(freeCheck.isAvailable, isTrue);
      } finally {
        await db.close();
      }
    });

    test(
        'Calls live gateway online and falls back seamlessly to local SQLite on 503 or timeout',
        () async {
      final db = await openLocalDb();
      try {
        await seedCatalogAndBoxes(db);
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'live-token',
        });

        var return503 = false;
        final adapter = _MockPortGatewayAdapter((req) async {
          if (return503) {
            return _jsonBody(
              {'error': 'DB unavailable', 'code': 'DB_UNAVAILABLE'},
              statusCode: 503,
            );
          }
          if (req.uri.path == '/api/ports/availability') {
            return _jsonBody({
              'lcp': 'LCP 014',
              'nap': 'NAP 004',
              'lcpNap': 'LCP 014 NAP 004',
              'boxPortTotal': 8,
              'portTotal': 8,
              'usedCount': 1,
              'availableCount': 7,
              'isFull': false,
              'ports': [
                {
                  'port': 'PORT 004',
                  'lcpNapPort': 'LCP 014 NAP 004 PORT 004',
                  'isUsed': true,
                  'isAvailable': false,
                  'disabled': true,
                  'billingStatus': 'Active',
                },
                {
                  'port': 'PORT 005',
                  'lcpNapPort': 'LCP 014 NAP 004 PORT 005',
                  'isUsed': false,
                  'isAvailable': true,
                  'disabled': false,
                  'billingStatus': null,
                },
              ],
            });
          }
          return _jsonBody({
            'lcp': 'LCP 014',
            'nap': 'NAP 004',
            'port': 'PORT 004',
            'lcpNap': 'LCP 014 NAP 004',
            'lcpNapPort': 'LCP 014 NAP 004 PORT 004',
            'isUsed': true,
            'isAvailable': false,
            'disabled': true,
            'billingStatus': 'Active',
          });
        });

        final service = PortAvailabilityService.custom(
          database: db,
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
          isOnline: () => true,
        );

        final liveBox = await service.getPortsForBox(
          lcp: 'LCP 014',
          nap: 'NAP 004',
        );
        expect(liveBox!.fromLiveGateway, isTrue);
        expect(liveBox.availableCount, 7);
        expect(liveBox.isPortDisabled('PORT 004'), isTrue);

        final liveCheck = await service.checkPortAvailable(
          lcp: 'LCP 014',
          nap: 'NAP 004',
          port: 'PORT 004',
        );
        expect(liveCheck!.fromLiveGateway, isTrue);
        expect(liveCheck.disabled, isTrue);

        // Gateway returns 503 -> falls back cleanly to SQLite used_ports.
        return503 = true;
        final fallbackBox = await service.getPortsForBox(
          lcp: 'LCP 014',
          nap: 'NAP 004',
        );
        expect(fallbackBox!.fromLiveGateway, isFalse);
        expect(fallbackBox.portTotal, 8);
        expect(fallbackBox.isPortDisabled('PORT 001'), isTrue);
        expect(fallbackBox.isPortDisabled('PORT 005'), isFalse);

        final fallbackCheck = await service.checkPortAvailable(
          lcp: 'LCP 014',
          nap: 'NAP 004',
          port: 'PORT 001',
        );
        expect(fallbackCheck!.fromLiveGateway, isFalse);
        expect(fallbackCheck.disabled, isTrue);
      } finally {
        await db.close();
      }
    });
  });

  group('Port Picker Widgets & Form Validation', () {
    testWidgets(
        'PortTileGrid and SearchablePickerSheet disable occupied ports and pass 200% text scale',
        (tester) async {
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(402 * 2.0, 900 * 2.0);
      addTearDown(tester.view.reset);

      String? pickedGridPort;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: PortTileGrid(
                ports: const ['PORT 001', 'PORT 002', 'PORT 003', 'PORT 004'],
                selected: 'PORT 002',
                unavailable: const {'PORT 001'},
                onSelected: (p) => pickedGridPort = p,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('In Use'), findsOneWidget);
      await tester.tap(find.text('01'));
      await tester.pump();
      expect(pickedGridPort, isNull);

      await tester.tap(find.text('04'));
      await tester.pump();
      expect(pickedGridPort, 'PORT 004');

      // Re-verify PortTileGrid at 200% text scale with zero overflow.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: PortTileGrid(
                  ports: const ['PORT 001', 'PORT 002', 'PORT 003', 'PORT 004'],
                  selected: 'PORT 002',
                  unavailable: const {'PORT 001'},
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // SearchablePickerSheet disables occupied ports and selects free ports.
      PortStatusItem? sheetResult;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  sheetResult = await SearchablePickerSheet.show<PortStatusItem>(
                    context,
                    title: 'Select New Port',
                    icon: Icons.settings_ethernet_rounded,
                    searchHint: 'Filter ports...',
                    items: const [
                      PortStatusItem(
                        port: 'PORT 001',
                        lcpNapPort: 'LCP 014 NAP 004 PORT 001',
                        isUsed: true,
                        isAvailable: false,
                        disabled: true,
                        billingStatus: 'Active',
                      ),
                      PortStatusItem(
                        port: 'PORT 002',
                        lcpNapPort: 'LCP 014 NAP 004 PORT 002',
                        isUsed: false,
                        isAvailable: true,
                        disabled: false,
                      ),
                    ],
                    titleOf: (p) => p.port,
                    subtitleOf: (p) =>
                        p.disabled ? 'Occupied (${p.billingStatus})' : 'Available',
                    matches: (p, q) => p.port.toLowerCase().contains(q),
                    isSelected: (_) => false,
                    isDisabled: (p) => p.disabled,
                    badgeOf: (p) => p.disabled ? 'In Use' : null,
                    emptyMessage: (q) => 'No port "$q"',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('In Use'), findsOneWidget);
      await tester.tap(find.text('PORT 001'));
      await tester.pumpAndSettle();
      expect(find.text('PORT 001'), findsOneWidget);
      expect(sheetResult, isNull);

      await tester.tap(find.text('PORT 002'));
      await tester.pumpAndSettle();
      expect(sheetResult?.port, 'PORT 002');
    });

    // Gene - Dec, 18, 2026: wait on real async SQLite queries instead of short fixed delays
    Future<void> pumpUntil(
      WidgetTester tester,
      bool Function() condition, {
      Duration timeout = const Duration(seconds: 6),
      Duration pollInterval = const Duration(milliseconds: 25),
    }) async {
      final deadline = DateTime.now().add(timeout);
      await tester.pump();
      while (!condition() && DateTime.now().isBefore(deadline)) {
        await tester.runAsync(() => Future<void>.delayed(pollInterval));
        await tester.pump();
      }
    }

    testWidgets(
        'CreateReportScreen shows box availability, resets invalid port on NAP change, and blocks submitting occupied port',
        (tester) async {
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(402 * 2.0, 900 * 2.0);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late JobsSignals jobsSignals;
      late PortAvailabilityService portService;

      await tester.runAsync(() async {
        db = await openLocalDb();
        await seedCatalogAndBoxes(db);
        portService = PortAvailabilityService.custom(
          database: db,
          gatewayClient: PowerSyncGatewayClient(baseUrl: ''),
          isOnline: () => false,
        );
        jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await jobsSignals.dispose();
          await db.close();
        });
      });

      final job = JobOrderDto(
        id: 501,
        ticketNumber: 'JO-501',
        customerName: 'Test Subscriber',
        address: '10 Fiber Rd',
        status: 'Scheduled',
        lcp: 'LCP 014',
        nap: 'NAP 004',
        port: 'PORT 001', // Occupied in used_ports
        startTimeStamp: DateTime.utc(2026, 12, 13, 8, 0),
      );
      /*
      final rep = ReportSignals()
        ..setJobOrder(job)
        ..routerSerial.value = 'SN-501'
        ..setSignature('data:image/png;base64,abc');
      */
      // Gene - Dec, 15, 2026: attach required 4 photos (including Port Label) so Save report reaches occupied-port check
      final rep = ReportSignals()
        ..setJobOrder(job)
        ..routerModel.value = 'Huawei 5v5'
        ..routerSerial.value = 'SN-501'
        ..setPhoto(JobPhoto.setup, validPngDataUrl)
        ..setPhoto(JobPhoto.boxReading, validPngDataUrl)
        ..setPhoto(JobPhoto.routerReading, validPngDataUrl)
        ..setPhoto(JobPhoto.portLabel, validPngDataUrl)
        ..setSignature(validPngDataUrl);

      var submitted = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: CreateReportScreen(
            jobsSignals: jobsSignals,
            reportSignals: rep,
            portAvailabilityService: portService,
            pickImage: (_) async => null,
            onReportSubmitted: () => submitted = true,
          ),
        ),
      );
      /*
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      */
      // Gene - Dec, 18, 2026: wait for initial port availability label to render
      await pumpUntil(
        tester,
        () => find.text('6 of 8 ports available').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.text('6 of 8 ports available'), findsOneWidget);

      // Trying to submit while PORT 001 is occupied must block cleanly.
      await tester.tap(find.text('Save report'));
      /*
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();
      */
      // Gene - Dec, 18, 2026: wait for both checkPortAvailable and the unawaited refresh reset to finish
      await pumpUntil(
        tester,
        () =>
            rep.napPort.value.isEmpty &&
            find.textContaining('already in use').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(submitted, isFalse);
      expect(rep.napPort.value, '');
      expect(find.textContaining('already in use'), findsOneWidget);
    });

    testWidgets(
        'ServiceOrderDetailScreen blocks occupied relocation port but allows normal remark updates without new port',
        (tester) async {
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(402 * 2.0, 900 * 2.0);
      addTearDown(tester.view.reset);

      late AppDatabase db;
      late _StubServiceOrdersApi api;
      late ServiceOrdersSignals signals;
      late PortAvailabilityService portService;
      var simulateOnline = false;
      var failCheckAsOccupied = false;

      /*
      const so = ServiceOrderDto(
        id: 601,
        accountNumber: 'ACC-601',
        fullName: 'Repair Tech Test',
        contactNumber: '09170000601',
        emailAddress: 'sub601@example.com',
        address: '20 Repair St',
        concern: 'Relocation',
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        lcp: 'LCP 014',
        nap: 'NAP 004',
        port: 'PORT 001',
        startTimestamp: null,
      );
      */
      // Gene - Dec, 14, 2026: populate required SO Done fields for relocation port check
      const so = ServiceOrderDto(
        id: 601,
        accountNumber: 'ACC-601',
        fullName: 'Repair Tech Test',
        contactNumber: '09170000601',
        emailAddress: 'sub601@example.com',
        address: '20 Repair St',
        concern: 'Relocation',
        repairCategory: 'Transfer LCP / NAP / PORT',
        visitRemarks: 'Checked port',
        connectionRemarks: 'Rx -18 dBm',
        image1: validPngDataUrl,
        image2: validPngDataUrl,
        image3: validPngDataUrl,
        houseFrontPicture: validPngDataUrl,
        clientSignature: validPngDataUrl,
        supportStatus: 'Open',
        visitStatus: 'Scheduled',
        lcp: 'LCP 014',
        nap: 'NAP 004',
        port: 'PORT 001',
        startTimestamp: null,
      );

      await tester.runAsync(() async {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-token',
        });
        db = await openLocalDb();
        await seedCatalogAndBoxes(db);
        final gwAdapter = _MockPortGatewayAdapter((req) async {
          if (req.uri.path.endsWith('/api/ports/check')) {
            return _jsonBody({
              'lcp': 'LCP 014',
              'nap': 'NAP 004',
              'port': req.uri.queryParameters['port'] ?? 'PORT 004',
              'lcpNap': 'LCP 014 NAP 004',
              'lcpNapPort':
                  'LCP 014 NAP 004 ${req.uri.queryParameters['port'] ?? 'PORT 004'}',
              'isUsed': failCheckAsOccupied,
              'isAvailable': !failCheckAsOccupied,
              'disabled': failCheckAsOccupied,
              'billingStatus': failCheckAsOccupied ? 'Active' : null,
              'billingStatusCode': failCheckAsOccupied ? 'BILL_ACT' : null,
            });
          }
          if (req.uri.path.endsWith('/api/ports/availability')) {
            return _jsonBody({
              'lcp': 'LCP 014',
              'nap': 'NAP 004',
              'lcpNap': 'LCP 014 NAP 004',
              'boxPortTotal': 8,
              'portTotal': 8,
              'usedCount': failCheckAsOccupied ? 3 : 2,
              'availableCount': failCheckAsOccupied ? 5 : 6,
              'isFull': false,
              'ports': [
                for (var i = 1; i <= 8; i++)
                  {
                    'port': 'PORT ${i.toString().padLeft(3, '0')}',
                    'lcpNapPort':
                        'LCP 014 NAP 004 PORT ${i.toString().padLeft(3, '0')}',
                    'isUsed':
                        i == 1 || i == 3 || (failCheckAsOccupied && i == 4),
                    'isAvailable':
                        !(i == 1 || i == 3 || (failCheckAsOccupied && i == 4)),
                    'disabled':
                        i == 1 || i == 3 || (failCheckAsOccupied && i == 4),
                    'billingStatus':
                        (i == 1 || i == 3 || (failCheckAsOccupied && i == 4))
                            ? 'Active'
                            : null,
                  },
              ],
            });
          }
          return _jsonBody({'tables': {}});
        });
        final gateway = PowerSyncGatewayClient(
          baseUrl: 'https://gw.example.com',
          dio: Dio(BaseOptions(baseUrl: 'https://gw.example.com'))
            ..httpClientAdapter = gwAdapter,
        );
        portService = PortAvailabilityService.custom(
          database: db,
          gatewayClient: gateway,
          storage: SecureStorageService.instance,
          authService: AuthService(gatewayClient: gateway),
          isOnline: () => simulateOnline,
        );
        api = _StubServiceOrdersApi();
        signals = ServiceOrdersSignals(api: api, dao: db.serviceOrdersDao);
        await db.serviceOrdersDao.insertOrUpdateOrder(
          so.copyWith(startTimestamp: DateTime.utc(2026, 12, 13, 8, 0)),
          synced: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          signals.dispose();
          await db.close();
        });
      });

      Widget buildHost() => MaterialApp(
            theme: AppTheme.lightTheme,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ServiceOrderDetailScreen(
                            orderId: 601,
                            signals: signals,
                            portAvailabilityService: portService,
                            pickImage: (_) async => null,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open SO'),
                  ),
                ),
              ),
            ),
          );

      await tester.pumpWidget(buildHost());
      await tester.tap(find.text('Open SO'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();

      // 1. Even though existing LCP 014 / NAP 004 / PORT 001 is occupied in SQLite,
      //    submitting a normal update WITHOUT changing new_lcp/new_nap/new_port must succeed.
      await tester.tap(find.text('Complete service order'));
      await tester.pump();
      /*
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      */
      /*
      // Gene - Dec, 13, 2026: poll async SQLite + sync worker completion so teardown never closes db mid-submit
      for (var i = 0;
          i < 40 &&
              (api.updateCalls < 1 || signals.syncWorker?.isSyncing.value == true);
          i++) {
      */
      // Gene - Dec, 14, 2026: allow enough poll headroom for 5 local photo writes on macOS
      for (var i = 0;
          i < 80 &&
              (api.updateCalls < 1 || signals.syncWorker?.isSyncing.value == true);
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(api.updateCalls, 1);

      // 2. Re-open SO in Relocation mode: verify occupied ports show 'In Use' & stay unselectable,
      //    and live pre-submit check blocks if a chosen new port becomes occupied before save.
      await tester.runAsync(() async {
        await db.serviceOrdersDao.insertOrUpdateOrder(
          so.copyWith(startTimestamp: DateTime.utc(2026, 12, 13, 8, 0)),
          synced: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.tap(find.text('Open SO'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      final portPickerField =
          find.byKey(const ValueKey('service_order_new_port_field'));
      for (var i = 0; i < 10; i++) {
        if (portPickerField.evaluate().isNotEmpty &&
            tester.getCenter(portPickerField).dy < 700) {
          break;
        }
        await tester.drag(find.byType(ListView).first, const Offset(0, -400));
        await tester.pumpAndSettle();
      }
      expect(portPickerField, findsOneWidget);
      await tester.tap(portPickerField);
      /*
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      */
      // Gene - Dec, 18, 2026: wait for port picker sheet availability data
      await pumpUntil(
        tester,
        () => find.text('In Use').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(find.text('In Use'), findsWidgets);
      expect(
        find.text('6 of 8 ports available (LCP 014 NAP 004)'),
        findsOneWidget,
      );

      // Tapping an occupied port must NOT dismiss the sheet or select it.
      await tester.tap(find.text('PORT 001'));
      await tester.pumpAndSettle();
      expect(
        find.text('6 of 8 ports available (LCP 014 NAP 004)'),
        findsOneWidget,
      );

      // Tapping a free port selects it and closes the picker.
      await tester.tap(find.text('PORT 004'));
      await tester.pumpAndSettle();
      expect(find.text('PORT 004'), findsWidgets);

      // Now simulate PORT 004 being claimed online just before tapping Complete.
      simulateOnline = true;
      failCheckAsOccupied = true;
      final completeBtn = find.text('Complete service order');
      await tester.tap(completeBtn);
      /*
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();
      */
      // Gene - Dec, 18, 2026: wait for occupied-port snackbar before asserting
      await pumpUntil(
        tester,
        () => find.textContaining('already in use').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();

      expect(api.updateCalls, 1);
      expect(find.textContaining('already in use'), findsOneWidget);
    });
  });
}
