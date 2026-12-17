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
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/inventory/models/inventory_models.dart';
import 'package:swithfiber_tech_ps/features/inventory/screens/my_van_stock_screen.dart';
import 'package:swithfiber_tech_ps/features/inventory/signals/inventory_signals.dart';
import 'package:swithfiber_tech_ps/features/reports/widgets/signature_pad.dart';
import 'package:swithfiber_tech_ps/features/teams/models/team_models.dart';

class _CapturedInvRequest {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String rawBody;

  const _CapturedInvRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.rawBody,
  });

  Map<String, dynamic> get jsonBody => rawBody.trim().isEmpty
      ? const <String, dynamic>{}
      : Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
}

class _MockInvGatewayAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedInvRequest req) handler;
  final List<_CapturedInvRequest> requests = [];

  _MockInvGatewayAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        chunks.addAll(chunk);
      }
    }
    final rawBody =
        chunks.isEmpty ? '' : utf8.decode(chunks, allowMalformed: true);
    final req = _CapturedInvRequest(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: Map<String, dynamic>.from(options.headers),
      rawBody: rawBody,
    );
    requests.add(req);
    return handler(req);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _invJsonResp(dynamic data, {int statusCode = 200}) =>
    ResponseBody.fromString(
      data == null ? '' : jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final uuidV4Pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  late Directory tempDir;
  var dbSeq = 0;

  setUp(() async {
    ApiClient.blockNetworkForTesting = false;
    tempDir = Directory.systemTemp.createTempSync('sf_inventory_v2_');
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() async {
    ApiClient.blockNetworkForTesting = true;
    AuthSignals.instance.currentUser.value = null;
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<PowerSyncDatabase> openReplicatedDb() async {
    final db = Zone.root.run(
      () => PowerSyncDatabase(
        schema: powerSyncReplicatedSchema,
        path: p.join(tempDir.path, 'inv_v16_${++dbSeq}.db'),
      ),
    );
    await db.initialize();
    return db;
  }

  Future<void> seedSampleInventory(AppDatabase db) async {
    await db.lookupsDao.replaceAllLookups({
      'inv_categories': [
        {
          'id': 1,
          'code': 'FOC',
          'name': 'FOC',
          'description': 'Fiber Optic Cables',
          'default_tracking_mode': 'CONSUMABLE',
          'default_field_scope': 'FTTH',
          'sort_order': 1,
          'is_active': true,
        },
        {
          'id': 2,
          'code': 'FTTH',
          'name': 'FTTH',
          'description': 'FTTH Installation Hardware & Modems',
          'default_tracking_mode': 'CONSUMABLE',
          'default_field_scope': 'FTTH',
          'sort_order': 2,
          'is_active': true,
        },
        {
          'id': 3,
          'code': 'OSP',
          'name': 'OSP',
          'description': 'Outside Plant Hardware',
          'default_tracking_mode': 'CONSUMABLE',
          'default_field_scope': 'OSP',
          'sort_order': 3,
          'is_active': true,
        },
      ],
      'inv_items': [
        {
          'id': 10,
          'sku_code': 'FOC-1C',
          'legacy_appsheet_row_id': '2023100420230022',
          'category_id': 1,
          'item_name': '1 CORE',
          'item_description': '1KM FIBER OPTIC CABLE',
          'display_name': '1 CORE — 1KM FIBER OPTIC CABLE',
          'tracking_mode': 'CONSUMABLE',
          'field_scope': 'FTTH',
          'stock_unit': 'DRUM',
          'consume_unit': 'METER',
          'conversion_factor': 1000.0,
          'reorder_level_base': 500.0,
          'max_per_order_threshold': 300.0,
          'is_active': true,
        },
        {
          'id': 11,
          'sku_code': 'FTTH-SC-SUM',
          'legacy_appsheet_row_id': '20240517155217000',
          'category_id': 2,
          'item_name': 'SUMITOMO SC CONNECTOR',
          'item_description': 'SUMITOMO SC CONNECTOR',
          'display_name': 'SUMITOMO SC CONNECTOR',
          'tracking_mode': 'CONSUMABLE',
          'field_scope': 'FTTH',
          'stock_unit': 'PCS',
          'consume_unit': 'PCS',
          'conversion_factor': 1.0,
          'reorder_level_base': 20.0,
          'is_active': true,
        },
        {
          'id': 12,
          'sku_code': 'OSP-JHOOK',
          'legacy_appsheet_row_id': '2023100420230042',
          'category_id': 3,
          'item_name': 'J-HOOK',
          'item_description': 'J-HOOK',
          'display_name': 'J-HOOK',
          'tracking_mode': 'CONSUMABLE',
          'field_scope': 'OSP',
          'stock_unit': 'PCS',
          'consume_unit': 'PCS',
          'conversion_factor': 1.0,
          'reorder_level_base': 10.0,
          'is_active': true,
        },
        {
          'id': 13,
          'sku_code': 'ONT-HW-8145',
          'legacy_appsheet_row_id': '20240221103223000',
          'category_id': 2,
          'item_name': 'HUAWEI EG8145V5',
          'item_description': 'DUAL BAND GPON MODEM',
          'display_name': 'HUAWEI EG8145V5 — DUAL BAND GPON MODEM',
          'tracking_mode': 'SERIALIZED_CPE',
          'field_scope': 'FTTH',
          'stock_unit': 'PCS',
          'consume_unit': 'PCS',
          'conversion_factor': 1.0,
          'router_id': 3,
          'is_active': true,
        },
        {
          'id': 14,
          'sku_code': 'TOOL-FUSION',
          'legacy_appsheet_row_id': '2023100420230035',
          'category_id': 3,
          'item_name': 'FUSION MACHINE',
          'item_description': 'FUSION MACHINE',
          'display_name': 'FUSION MACHINE',
          'tracking_mode': 'BORROWABLE_TOOL',
          'field_scope': 'BOTH',
          'stock_unit': 'PCS',
          'consume_unit': 'PCS',
          'conversion_factor': 1.0,
          'is_active': true,
        },
      ],
      'inv_locations': [
        {
          'id': 1,
          'code': 'MAIN_WAREHOUSE',
          'name': 'Main Warehouse',
          'location_type': 'WAREHOUSE',
          'allow_negative_on_field_usage': 0,
          'is_active': 1,
        },
        {
          'id': 2,
          'code': 'VAN_TECH1',
          'name': 'Tech 1 Van',
          'location_type': 'TEAM_VAN',
          'team_id': 5,
          'allow_negative_on_field_usage': 1,
          'is_active': 1,
        },
      ],
      'inv_kits': [
        {
          'id': 1,
          'code': 'FTTH_STD_INSTALL',
          'name': 'Standard FTTH Install Kit',
          'kit_type': 'FTTH_INSTALL',
          'is_active': 1,
        },
      ],
      'inv_kit_items': [
        {
          'id': 1,
          'kit_id': 1,
          'item_id': 10,
          'default_quantity': 50,
          'unit': 'METER',
          'sort_order': 1,
        },
        {
          'id': 2,
          'kit_id': 1,
          'item_id': 11,
          'default_quantity': 2,
          'unit': 'PCS',
          'sort_order': 2,
        },
      ],
    });
  }

  group('1. PowerSync v17 Schema & LookupsDao Hydration', () {
    test(
        'Schema v17 validates 37 tables, marks synced vs localOnly inventory/MTF tables, and exposes indexes',
        () {
      expect(() => powerSyncSchema.validate(), returnsNormally);
      expect(() => powerSyncReplicatedSchema.validate(), returnsNormally);
      expect(powerSyncSchema.tables.length, 37);
      expect(powerSyncReplicatedSchema.tables.length, 37);

      final repByName = {
        for (final t in powerSyncReplicatedSchema.tables) t.name: t,
      };
      for (final syncedName in const [
        'team_stock_balances',
        'team_serialized_units',
        'team_borrowed_logs',
        'order_materials',
        'team_transfer_forms',
        'team_transfer_form_items',
      ]) {
        expect(repByName[syncedName]!.localOnly, isFalse, reason: syncedName);
      }
      for (final lookupName in const [
        'inv_categories',
        'inv_items',
        'inv_locations',
        'inv_kits',
        'inv_kit_items',
      ]) {
        expect(repByName[lookupName]!.localOnly, isTrue, reason: lookupName);
      }

      expect(
        repByName['order_materials']!.indexes.map((i) => i.name),
        contains('idx_om_entity'),
      );
      expect(
        repByName['team_serialized_units']!.indexes.map((i) => i.name),
        contains('idx_tsu_sn'),
      );
      expect(
        repByName['inv_items']!.indexes.map((i) => i.name),
        contains('idx_inv_items_legacy'),
      );
      expect(
        repByName['team_transfer_forms']!.indexes.map((i) => i.name),
        contains('idx_ttf_team_status'),
      );
      expect(
        repByName['team_transfer_form_items']!.indexes.map((i) => i.name),
        contains('idx_ttfi_uid'),
      );
    });

    test(
        'LookupsDao hydrates all 5 inv_* tables, preserves legacy inventory_items.item_id as TEXT, and keeps omitted inv_* intact',
        () async {
      final db = AppDatabase.forTesting();
      addTearDown(db.close);

      await db.lookupsDao.replaceAllLookups({
        'inventory_items': [
          {'id': 1, 'item_id': 'LEGACY-ROW-001', 'name': 'Old Cable'},
        ],
      });
      final legacyRows = await db.getAll('SELECT * FROM inventory_items');
      expect(legacyRows.single['item_id'], 'LEGACY-ROW-001');

      await seedSampleInventory(db);

      final items = await db.inventoryRepository.getAllActiveItems();
      expect(items, hasLength(5));
      final cable = items.firstWhere((i) => i.id == 10);
      expect(cable.conversionFactor, 1000.0);
      expect(cable.formatBaseQty(1500), '1,500 METER (1.5 DRUM)');

      // Older gateway response omitting inv_* keys must not wipe synced inv_* tables.
      await db.lookupsDao.replaceAllLookups({
        'plans': [
          {'id': 1, 'name': 'Plan 999', 'amount': 999},
        ],
      });
      expect(await db.inventoryRepository.getAllActiveItems(), hasLength(5));
    });
  });

  group('2. InventoryRepository Queries, Alias Mapping, & Soft Reversal', () {
    test(
        'Filters FTTH vs OSP consumables, computes team stock, matches serials & routers, loads kits, and maps aliases',
        () async {
      final db = AppDatabase.forTesting();
      addTearDown(db.close);
      await seedSampleInventory(db);

      await db.execute(
        'INSERT INTO team_stock_balances '
        '(id, location_id, team_id, item_id, qty_on_hand_base, qty_reserved_base, total_stock_in_base) '
        'VALUES (?, ?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?, ?)',
        [
          'bal-1',
          2,
          5,
          10,
          1500.0,
          0.0,
          2000.0,
          'bal-2',
          2,
          5,
          11,
          12.0,
          0.0,
          50.0,
        ],
      );
      await db.execute(
        'INSERT INTO team_serialized_units '
        '(id, item_id, serial_number, mac_address, status, current_location_id, current_team_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          'su-1',
          13,
          'HWTC2026AAA',
          'AA:BB:CC:DD:EE:FF',
          'ISSUED_TO_TEAM',
          2,
          5
        ],
      );

      final repo = db.inventoryRepository;

      final ftthOnly = await repo.getFieldItems(includeOsp: false);
      expect(ftthOnly.map((i) => i.id).toSet(), {10, 11});

      final withOsp = await repo.getFieldItems(includeOsp: true);
      expect(withOsp.map((i) => i.id).toSet(), {10, 11, 12});

      final stockMap = await repo.getTeamStockMap(teamIds: {5});
      expect(stockMap[10], 1500.0);
      expect(stockMap[11], 12.0);

      final serialMatch = await repo.matchSerializedUnit(' hwtc2026aaa ');
      expect(serialMatch, isNotNull);
      expect(serialMatch!.itemId, 13);
      expect(serialMatch.routerId, 3);

      final routerSku = await repo.resolveSerializedItemForRouterModel(
        'Huawei 5v5',
      );
      expect(routerSku?.id, 13);

      final kit = await repo.getKitItems('FTTH_STD_INSTALL');
      expect(kit, hasLength(2));
      expect(kit.first.itemId, 10);
      expect(kit.first.defaultQuantity, 50.0);

      final mappedCable =
          await repo.resolveItemByLegacyNameOrAlias('Drop Cable (m)');
      expect(mappedCable?.id, 10);
    });

    test(
        'saveOrderMaterials inserts UUID rows, updates modified quantities in place, and soft-reverses removed lines',
        () async {
      final db = AppDatabase.forTesting();
      addTearDown(db.close);
      await seedSampleInventory(db);
      final repo = db.inventoryRepository;

      // 1. Initial save: 1 consumable + 1 INSTALLED modem
      await repo.saveOrderMaterials(
        entityType: 'JOB_ORDER',
        entityId: 501,
        teamId: 5,
        recordedByUserId: 7,
        recordedByEmail: 'tech@switchfiber.ph',
        drafts: const [
          OrderMaterialDraft(
            itemId: 10,
            displayName: '1 CORE — 1KM FIBER OPTIC CABLE',
            quantityInput: 45,
            inputUnit: 'METER',
            actionType: 'CONSUMED',
          ),
          OrderMaterialDraft(
            itemId: 13,
            displayName: 'HUAWEI EG8145V5 — DUAL BAND GPON MODEM',
            quantityInput: 1,
            inputUnit: 'PCS',
            serialNumber: 'HWTC2026AAA',
            actionType: 'INSTALLED',
          ),
        ],
      );

      final initialRows = await repo.getOrderMaterials('JOB_ORDER', 501);
      expect(initialRows, hasLength(2));
      final cableRow1 = initialRows.firstWhere((r) => r.itemId == 10);
      final modemRow1 = initialRows.firstWhere((r) => r.itemId == 13);
      expect(uuidV4Pattern.hasMatch(cableRow1.id), isTrue);
      expect(cableRow1.quantityBase, 45.0);
      expect(cableRow1.status, 'POSTED');
      expect(cableRow1.source, 'MOBILE_TECH_APP');
      expect(modemRow1.actionType, 'INSTALLED');
      expect(modemRow1.serialNumber, 'HWTC2026AAA');

      // 2. Update cable qty (45 -> 60) and remove modem line -> modem becomes REVERSED (qty=0)
      await repo.saveOrderMaterials(
        entityType: 'JOB_ORDER',
        entityId: 501,
        teamId: 5,
        recordedByUserId: 7,
        recordedByEmail: 'tech@switchfiber.ph',
        drafts: const [
          OrderMaterialDraft(
            itemId: 10,
            displayName: '1 CORE — 1KM FIBER OPTIC CABLE',
            quantityInput: 60,
            inputUnit: 'METER',
            actionType: 'CONSUMED',
          ),
        ],
      );

      final activeAfter = await repo.getOrderMaterials('JOB_ORDER', 501);
      expect(activeAfter, hasLength(1));
      expect(activeAfter.single.id, cableRow1.id); // Same UUID updated in place
      expect(activeAfter.single.quantityBase, 60.0);

      final allDbRows = await db.getAll(
        'SELECT * FROM order_materials WHERE entity_id = 501',
      );
      expect(allDbRows, hasLength(2));
      final reversedRow = allDbRows.firstWhere((r) => r['id'] == modemRow1.id);
      expect(reversedRow['status'], 'REVERSED');
      expect(reversedRow['quantity_input'], 0.0);
      expect(reversedRow['quantity_base'], 0.0);
    });
  });

  group('3. PowerSyncBackendConnector uploadData for order_materials', () {
    test(
        'Coalesces offline PUT + PATCH into 1 PUT with Idempotency-Key and uploads standalone soft-reversal PATCH',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      final adapter = _MockInvGatewayAdapter(
        (req) async => _invJsonResp({'ok': true}),
      );
      final gwClient = PowerSyncGatewayClient(
        baseUrl: 'https://gateway.example.com',
        dio: Dio()..httpClientAdapter = adapter,
      );
      final connector = SwitchFiberBackendConnector(
        storage: SecureStorageService.instance,
        endpoint: 'https://powersync.example.com',
        gatewayClient: gwClient,
      );

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v16-token',
        });
        await seedSampleInventory(appDb);

        await appDb.inventoryRepository.saveOrderMaterials(
          entityType: 'JOB_ORDER',
          entityId: 701,
          teamId: 5,
          drafts: const [
            OrderMaterialDraft(
              itemId: 10,
              displayName: '1 CORE — 1KM FIBER OPTIC CABLE',
              quantityInput: 40,
              inputUnit: 'METER',
              actionType: 'CONSUMED',
            ),
          ],
        );
        // Edit qty offline -> generates PATCH queued right behind PUT in ps_crud
        await appDb.inventoryRepository.saveOrderMaterials(
          entityType: 'JOB_ORDER',
          entityId: 701,
          teamId: 5,
          drafts: const [
            OrderMaterialDraft(
              itemId: 10,
              displayName: '1 CORE — 1KM FIBER OPTIC CABLE',
              quantityInput: 55,
              inputUnit: 'METER',
              actionType: 'CONSUMED',
            ),
          ],
        );

        await connector.uploadData(db);

        expect(adapter.requests, hasLength(1));
        final req = adapter.requests.single;
        expect(req.uri.path, '/api/powersync/upload');
        expect(req.headers['Idempotency-Key'], isNotEmpty);
        final ops =
            (req.jsonBody['operations'] as List).cast<Map<String, dynamic>>();
        expect(ops, hasLength(1));
        expect(ops.single['op'], 'PUT');
        expect(ops.single['table'], 'order_materials');
        final data = ops.single['data'] as Map<String, dynamic>;
        expect(data['quantity_input'], 55.0);
        expect(data['status'], 'POSTED');
        expect(await db.getCrudBatch(limit: 10), isNull);

        // Standalone soft-reversal emits PATCH status='REVERSED'
        adapter.requests.clear();
        await appDb.inventoryRepository.saveOrderMaterials(
          entityType: 'JOB_ORDER',
          entityId: 701,
          teamId: 5,
          drafts: const [],
        );
        await connector.uploadData(db);

        expect(adapter.requests, hasLength(1));
        final revOps = (adapter.requests.single.jsonBody['operations'] as List)
            .cast<Map<String, dynamic>>();
        expect(revOps.single['op'], 'PATCH');
        expect(revOps.single['table'], 'order_materials');
        expect(
          (revOps.single['data'] as Map<String, dynamic>)['status'],
          'REVERSED',
        );
      } finally {
        await appDb.close();
      }
    });

    test(
        'Logs 409 ORDER_MATERIALS_LOCKED and 403 NOT_ASSIGNED to sync_conflicts, removes rejected local PUT, and never blocks ps_crud',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      var statusCode = 409;
      var code = 'ORDER_MATERIALS_LOCKED';

      final adapter = _MockInvGatewayAdapter((req) async {
        final ops = (req.jsonBody['operations'] as List?) ?? const [];
        if (ops.isNotEmpty &&
            (ops.first as Map)['op']?.toString().toUpperCase() == 'DELETE') {
          return _invJsonResp({
            'ok': true,
            'skipped': true,
            'reason': 'ALREADY_ABSENT',
          });
        }
        return _invJsonResp(
          {'code': code, 'message': 'Blocked ($code)'},
          statusCode: statusCode,
        );
      });
      final gwClient = PowerSyncGatewayClient(
        baseUrl: 'https://gateway.example.com',
        dio: Dio()..httpClientAdapter = adapter,
      );
      final connector = SwitchFiberBackendConnector(
        storage: SecureStorageService.instance,
        endpoint: 'https://powersync.example.com',
        gatewayClient: gwClient,
        syncConflicts: appDb.syncConflictsDao,
        errorLog: appDb.syncErrorLogsDao,
      );

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v16-token',
        });
        await seedSampleInventory(appDb);

        for (final scenario in const [
          (409, 'ORDER_MATERIALS_LOCKED', 801),
          (403, 'NOT_ASSIGNED', 802),
        ]) {
          statusCode = scenario.$1;
          code = scenario.$2;

          await appDb.inventoryRepository.saveOrderMaterials(
            entityType: 'SERVICE_ORDER',
            entityId: scenario.$3,
            teamId: 5,
            drafts: const [
              OrderMaterialDraft(
                itemId: 11,
                displayName: 'SUMITOMO SC CONNECTOR',
                quantityInput: 2,
                inputUnit: 'PCS',
                actionType: 'CONSUMED',
              ),
            ],
          );

          await connector.uploadData(db);

          // Rejected local PUT row was cleaned up
          expect(
            await appDb.inventoryRepository
                .getOrderMaterials('SERVICE_ORDER', scenario.$3),
            isEmpty,
          );
          expect(await db.getCrudBatch(limit: 10), isNotNull);
        }

        final conflicts = await appDb.syncConflictsDao.getUnresolved();
        expect(conflicts, hasLength(2));
        expect(
          conflicts.map((c) => c.reason).toSet(),
          containsAll(['ORDER_MATERIALS_LOCKED', 'NOT_ASSIGNED']),
        );
      } finally {
        await appDb.close();
      }
    });
  });

  group('4. MyVanStockScreen Widget Tests', () {
    testWidgets(
        'Renders Van Stock, Assigned Modems, and Borrowed Tools segments from SQLite',
        (tester) async {
      late AppDatabase db;
      late InventorySignals signals;

      await tester.runAsync(() async {
        AuthSignals.instance.currentUser.value = UserModel(
          id: 7,
          username: 'tech1',
          email: 'tech1@switchfiber.ph',
          teams: const [
            UserTeamSummary(id: 5, code: 'TEAM_TECH5', name: 'Team Alpha'),
          ],
        );
        db = AppDatabase.forTesting();
        await seedSampleInventory(db);
        await db.execute(
          'INSERT INTO team_stock_balances '
          '(id, location_id, team_id, item_id, qty_on_hand_base, qty_reserved_base, total_stock_in_base) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          ['bal-1', 2, 5, 10, 1500.0, 0.0, 2000.0],
        );
        await db.execute(
          'INSERT INTO team_serialized_units '
          '(id, item_id, serial_number, status, current_location_id, current_team_id) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          ['su-1', 13, 'HWTC2026VAN1', 'ISSUED_TO_TEAM', 2, 5],
        );
        await db.execute(
          'INSERT INTO team_borrowed_logs '
          '(id, item_id, asset_tag_or_serial, quantity, returned_quantity, borrower_team_id, borrower_user_id, expected_return_date, status) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          ['bl-1', 14, 'FS-09', 1, 0, 5, 7, '2099-12-31', 'BORROWED'],
        );

        signals = InventorySignals.create(database: db);
        await signals.refresh();
      });

      addTearDown(() async {
        signals.dispose();
        await db.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MyVanStockScreen(signals: signals),
        ),
      );
      await tester.pump();

      expect(find.text('1 CORE — 1KM FIBER OPTIC CABLE'), findsOneWidget);
      expect(find.text('1,500 METER (1.5 DRUM)'), findsOneWidget);

      await tester.tap(find.text('Modems (1)'));
      await tester.pump();
      expect(find.text('HWTC2026VAN1'), findsOneWidget);

      await tester.tap(find.text('Tools (1)'));
      await tester.pump();
      expect(find.text('FUSION MACHINE'), findsOneWidget);
    });
  });

  group('5. Materials Transfer Forms (MTF) Offline Sync & Receipt Sign-Off',
      () {
    test(
        'Repository reads MTF headers+lines, acknowledges locally, and connector uploads PATCH or logs 409 conflict',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-jwt-mtf',
          AppConstants.keyPowerSyncUserId: 'tech1@switchfiber.ph',
        });

        await db.execute(
          'INSERT INTO team_transfer_forms '
          '(id, server_id, reference_no, transfer_type, status, from_location_id, from_location_name, to_location_id, to_location_name, team_id, team_name, destination_label, transfer_date, released_by_name, released_at_utc, has_received_signature) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            'mtf-uid-1',
            88,
            'MTF-2026-0001',
            'ISSUE_TO_TEAM',
            'PENDING_RECEIPT',
            1,
            'Main Warehouse',
            2,
            'Team Alpha Van',
            5,
            'Team Alpha',
            'Team Alpha Van',
            '2026-12-17',
            'Warehouse Lead',
            '2026-12-17T08:00:00Z',
            0,
          ],
        );
        await db.execute(
          'INSERT INTO team_transfer_form_items '
          '(id, transfer_form_id, transfer_uid, team_id, line_no, item_id, item_sku_code, item_display_name, uom, requested_qty, actual_issued_qty, actual_issued_base, serial_numbers_json) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            'li-1',
            88,
            'mtf-uid-1',
            5,
            1,
            10,
            'FOC-1C-1KM',
            '1 CORE — 1KM FIBER OPTIC CABLE',
            'METER',
            500.0,
            300.0,
            300.0,
            '[]',
          ],
        );

        // Simulate server-synced baseline before technician offline receipt action.
        await db.execute('DELETE FROM ps_crud');

        // Acknowledge receipt locally via InventoryRepository
        await appDb.inventoryRepository.acknowledgeTransferReceipt(
          transferUid: 'mtf-uid-1',
          receivedByName: 'Juan Dela Cruz',
          receivedByUserId: 7,
          receivedBySignatureDataUrl: 'data:image/png;base64,iVBORw0KGgo=',
          receiptRemarks: 'Verified 300m drum',
        );

        final loaded = await appDb.inventoryRepository.getTeamTransferForms(
          teamIds: {5},
        );
        expect(loaded, hasLength(1));
        expect(loaded.single.referenceNo, 'MTF-2026-0001');
        expect(loaded.single.isReceived, isTrue);
        expect(loaded.single.receivedByName, 'Juan Dela Cruz');
        expect(loaded.single.hasReceivedSignature, isTrue);
        expect(loaded.single.items, hasLength(1));
        expect(loaded.single.items.single.requestedQty, 500.0);
        expect(loaded.single.items.single.actualIssuedQty, 300.0);

        // Verify PowerSyncBackendConnector uploads team_transfer_forms PATCH to /api/powersync/upload
        final adapter = _MockInvGatewayAdapter(
          (req) async => _invJsonResp({'ok': true}),
        );
        final gwClient = PowerSyncGatewayClient(
          baseUrl: 'https://gateway.example.com',
          dio: Dio()..httpClientAdapter = adapter,
        );
        final connector = SwitchFiberBackendConnector(
          storage: SecureStorageService.instance,
          endpoint: 'https://powersync.example.com',
          gatewayClient: gwClient,
          syncConflicts: appDb.syncConflictsDao,
          errorLog: appDb.syncErrorLogsDao,
        );

        await connector.uploadData(db);

        expect(adapter.requests, hasLength(1));
        final req = adapter.requests.single;
        expect(req.uri.path, '/api/powersync/upload');
        expect(req.headers['Idempotency-Key'], isNotEmpty);
        final ops =
            (req.jsonBody['operations'] as List).cast<Map<String, dynamic>>();
        expect(ops, hasLength(1));
        expect(ops.single['op'], 'PATCH');
        expect(ops.single['table'], 'team_transfer_forms');
        expect(ops.single['id'], 'mtf-uid-1');
        final opData = ops.single['data'] as Map<String, dynamic>;
        expect(opData['received_by_name'], 'Juan Dela Cruz');
        expect(
          opData['received_by_signature'],
          'data:image/png;base64,iVBORw0KGgo=',
        );

        // Verify non-blocking 409 TRANSFER_CANCELLED logs to sync_conflicts
        await db.execute(
          'UPDATE team_transfer_forms SET receipt_remarks = ? WHERE id = ?',
          ['Retry after cancel', 'mtf-uid-1'],
        );
        final conflictAdapter = _MockInvGatewayAdapter(
          (req) async => _invJsonResp(
            {
              'ok': false,
              'code': 'TRANSFER_CANCELLED',
              'error': 'Transfer form MTF-2026-0001 has been cancelled',
              'serverRecord': {'id': 88, 'status': 'CANCELLED'},
            },
            statusCode: 409,
          ),
        );
        final conflictConnector = SwitchFiberBackendConnector(
          storage: SecureStorageService.instance,
          endpoint: 'https://powersync.example.com',
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: conflictDio(conflictAdapter),
          ),
          syncConflicts: appDb.syncConflictsDao,
          errorLog: appDb.syncErrorLogsDao,
        );
        await conflictConnector.uploadData(db);

        final conflicts = await appDb.syncConflictsDao.getUnresolved();
        expect(
          conflicts.any(
            (c) =>
                c.entityType == 'team_transfer_forms' &&
                c.reason == 'TRANSFER_CANCELLED',
          ),
          isTrue,
        );
      } finally {
        await appDb.close();
      }
    });

    testWidgets(
        'MyVanStockScreen shows Pending MTF banner, MTF tab, and signs receipt with SignaturePad',
        (tester) async {
      late AppDatabase db;
      late InventorySignals signals;

      await tester.runAsync(() async {
        AuthSignals.instance.currentUser.value = UserModel(
          id: 7,
          fname: 'Juan',
          lname: 'Tech',
          username: 'tech1',
          email: 'tech1@switchfiber.ph',
          teams: const [
            UserTeamSummary(id: 5, code: 'TEAM_TECH5', name: 'Team Alpha'),
          ],
        );
        db = AppDatabase.forTesting();
        await seedSampleInventory(db);
        await db.execute(
          'INSERT INTO team_transfer_forms '
          '(id, server_id, reference_no, transfer_type, status, from_location_id, from_location_name, to_location_id, to_location_name, team_id, team_name, destination_label, transfer_date, released_by_name, released_at_utc, has_received_signature) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            'mtf-ui-1',
            99,
            'MTF-2026-0099',
            'ISSUE_TO_TEAM',
            'PENDING_RECEIPT',
            1,
            'Main Warehouse',
            2,
            'Team Alpha Van',
            5,
            'Team Alpha',
            'Team Alpha Van',
            '2026-12-17',
            'Warehouse Custodian',
            '2026-12-17T08:00:00Z',
            0,
          ],
        );
        await db.execute(
          'INSERT INTO team_transfer_form_items '
          '(id, transfer_form_id, transfer_uid, team_id, line_no, item_id, item_sku_code, item_display_name, uom, requested_qty, actual_issued_qty, actual_issued_base, serial_numbers_json) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            'li-ui-1',
            99,
            'mtf-ui-1',
            5,
            1,
            13,
            'HW-EG8145V5',
            'HUAWEI EG8145V5 — DUAL BAND GPON MODEM',
            'PCS',
            2.0,
            2.0,
            2.0,
            '["HWTC2026MTF1","HWTC2026MTF2"]',
          ],
        );

        signals = InventorySignals.create(database: db);
        await signals.refresh();
      });

      addTearDown(() async {
        signals.dispose();
        await db.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MyVanStockScreen(signals: signals),
        ),
      );
      await tester.pump();

      expect(find.text('1 Pending MTF Receipt Sign-Off'), findsOneWidget);
      expect(find.text('MTF (1)'), findsOneWidget);

      await tester.tap(find.text('1 Pending MTF Receipt Sign-Off'));
      await tester.pumpAndSettle();

      expect(find.text('Materials Transfer MTF-2026-0099'), findsOneWidget);
      expect(find.text('SN: HWTC2026MTF1, HWTC2026MTF2'), findsOneWidget);

      final sigFinder = find.byType(SignaturePad);
      expect(sigFinder, findsOneWidget);
      await tester.ensureVisible(sigFinder);
      await tester.pumpAndSettle();
      final sigRect = tester.getRect(sigFinder);
      await tester.dragFrom(
        sigRect.centerLeft + const Offset(20, 0),
        const Offset(120, 20),
      );
      await tester.pump();

      final submitBtn = find.text('Sign & Confirm Receipt');
      await tester.ensureVisible(submitBtn);
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await tester.tap(submitBtn);
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();

      late List<TeamTransferFormDto> updated;
      await tester.runAsync(() async {
        updated =
            await db.inventoryRepository.getTeamTransferForms(teamIds: {5});
      });
      expect(updated.single.isReceived, isTrue);
      expect(updated.single.receivedByName, 'Juan Tech');
      expect(updated.single.hasReceivedSignature, isTrue);
    });
  });
}

Dio conflictDio(HttpClientAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'http://localhost:8081'))
      ..httpClientAdapter = adapter;
