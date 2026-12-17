// Gene - Nov, 28, 2026: DAO managing the PowerSync v12+ local-only lookup tables populated via GET /api/sync/lookups.
import 'package:sqlite_async/sqlite_async.dart' show SqliteWriteContext;

import '../../../features/catalogs/models/catalog_model.dart';
// Gene - Dec, 13, 2026: import LookupUserDto for the v14 users lookup table
import '../../../features/teams/models/team_models.dart';
import '../app_database.dart';
import '../sql_values.dart';

class LookupsDao {
  final AppDatabase _db;

  LookupsDao(this._db);

  AppDatabase get database => _db;

  /*
  static const List<String> allTableNames = [
    'inventory_items',
    'inventory_categories',
    'inventory_logs',
    'plans',
    'lcp',
    'nap',
    'vlans',
    'lcpnap',
    'ports',
    'lcpnap_ports',
    'routers',
  ];
  */
  /*
  // Gene - Dec, 13, 2026: add users as the 12th local-only lookup table synced from GET /api/sync/lookups
  static const List<String> allTableNames = [
    'inventory_items',
    'inventory_categories',
    'inventory_logs',
    'plans',
    'lcp',
    'nap',
    'vlans',
    'lcpnap',
    'ports',
    'lcpnap_ports',
    'routers',
    'users',
  ];
  */
  // Gene - Dec, 17, 2026: add inv_categories, inv_items, inv_locations, inv_kits, inv_kit_items (18 total)
  static const List<String> allTableNames = [
    'inventory_items',
    'inventory_categories',
    'inventory_logs',
    'plans',
    'lcp',
    'nap',
    'vlans',
    'lcpnap',
    'ports',
    'lcpnap_ports',
    'routers',
    'users',
    'used_ports',
    'inv_categories',
    'inv_items',
    'inv_locations',
    'inv_kits',
    'inv_kit_items',
  ];

  static const Map<String, List<String>> tableColumns = {
    'inventory_items': [
      'id',
      'item_id',
      'name',
      'description',
      'category',
      'supplier',
      'quantity',
      'image',
      'user_email',
      'modified_by',
      'modified_date',
    ],
    'inventory_categories': [
      'id',
      'name',
      'description',
      'modified_by',
      'modified_date',
    ],
    'inventory_logs': [
      'id',
      'item_id',
      'quantity',
      'requested_by',
      'requested_with',
      'status',
      'remarks',
      'created_date',
    ],
    'plans': [
      'id',
      'name',
      'description',
      'amount',
      'discount_id',
      'created_by',
      'created_date',
      'modified_by',
      'modified_date',
    ],
    'lcp': [
      'id',
      'name',
      'description',
      'created_by',
      'created_date',
      'modified_by',
      'modified_date',
    ],
    'nap': [
      'id',
      'name',
      'description',
      'created_by',
      'created_date',
      'modified_by',
      'modified_date',
    ],
    'vlans': [
      'id',
      'name',
      'description',
      'created_by',
      'created_date',
      'modified_by',
      'modified_date',
    ],
    'lcpnap': [
      'id',
      'name',
      'description',
      'created_by',
      'created_date',
      'modified_by',
      'modified_date',
    ],
    'ports': [
      'id',
      'name',
      'description',
      'created_by_user_id',
      'created_date',
      'modified_by_user_id',
      'modified_date',
    ],
    'lcpnap_ports': [
      'id',
      'name',
      'description',
      'created_by_user_id',
      'created_date',
      'modified_by_user_id',
      'modified_date',
    ],
    'routers': [
      'id',
      'name',
      'description',
      'brand',
      'model',
      'created_by',
      'created_date',
      'modified_by',
      'modified_date',
    ],
    // Gene - Dec, 13, 2026: v14 users lookup columns (password is never synced or stored)
    'users': [
      'id',
      'first_name',
      'last_name',
      'full_name',
      'username',
      'email',
      'access_level_id',
      'active',
    ],
    // Gene - Dec, 13, 2026: used_ports columns (billing occupancy only, no PII)
    'used_ports': [
      'id',
      'lcp',
      'nap',
      'port',
      'lcp_nap',
      'lcp_nap_port',
      'billing_status',
      'billing_status_code',
    ],
    // Gene - Dec, 17, 2026: v16 Inventory lookup columns
    'inv_categories': [
      'id',
      'code',
      'name',
      'description',
      'default_tracking_mode',
      'default_field_scope',
      'sort_order',
      'is_active',
    ],
    'inv_items': [
      'id',
      'sku_code',
      'legacy_appsheet_row_id',
      'category_id',
      'item_name',
      'item_description',
      'display_name',
      'tracking_mode',
      'field_scope',
      'stock_unit',
      'consume_unit',
      'conversion_factor',
      'reorder_level_base',
      'max_per_order_threshold',
      'router_id',
      'image_url',
      'is_active',
    ],
    'inv_locations': [
      'id',
      'code',
      'name',
      'location_type',
      'team_id',
      'allow_negative_on_field_usage',
      'is_active',
    ],
    'inv_kits': [
      'id',
      'code',
      'name',
      'kit_type',
      'description',
      'is_active',
    ],
    'inv_kit_items': [
      'id',
      'kit_id',
      'item_id',
      'default_quantity',
      'unit',
      'sort_order',
    ],
  };

  /*
  /// Atomically replaces all 12 lookup tables inside a single writeTransaction.
  Future<void> replaceAllLookups(
    Map<String, List<Map<String, dynamic>>> tables,
  ) async {
    final normalizedInput = <String, List<Map<String, dynamic>>>{};
    for (final entry in tables.entries) {
      normalizedInput[entry.key.trim().toLowerCase()] = entry.value;
    }

    await _db.writeTransaction((tx) async {
      for (final table in allTableNames) {
        await tx.execute('DELETE FROM $table');
        final rows = normalizedInput[table] ?? const [];
        if (rows.isEmpty) continue;
        final cols = tableColumns[table]!;
        final sql = insertOrReplaceSql(table, cols);
        for (var i = 0; i < rows.length; i += 200) {
          final chunk = rows.sublist(
            i,
            (i + 200 > rows.length) ? rows.length : i + 200,
          );
          final paramBatches = <List<Object?>>[];
          for (var j = 0; j < chunk.length; j++) {
            paramBatches.add(_extractRowValues(table, chunk[j], cols, i + j));
          }
          await tx.executeBatch(sql, paramBatches);
        }
      }
    });
  }
  */
  // Gene - Dec, 13, 2026: replace lookups atomically while preserving used_ports if omitted by older gateways
  Future<void> replaceAllLookups(
    Map<String, List<Map<String, dynamic>>> tables,
  ) async {
    final normalizedInput = <String, List<Map<String, dynamic>>>{};
    for (final entry in tables.entries) {
      normalizedInput[entry.key.trim().toLowerCase()] = entry.value;
    }

    await _db.writeTransaction((tx) async {
      for (final table in allTableNames) {
        if ((table == 'used_ports' || table.startsWith('inv_')) &&
            !normalizedInput.containsKey(table)) {
          continue;
        }
        final rows = normalizedInput[table] ?? const [];
        await _replaceTableRows(tx, table, rows);
      }
    });
  }

  /// Replaces only `used_ports` inside a single transaction for `?tables=used_ports` refreshes.
  Future<void> replaceUsedPorts(List<Map<String, dynamic>> rows) async {
    await _db.writeTransaction((tx) async {
      await _replaceTableRows(tx, 'used_ports', rows);
    });
  }

  Future<void> _replaceTableRows(
    SqliteWriteContext tx,
    String table,
    List<Map<String, dynamic>> rows,
  ) async {
    await tx.execute('DELETE FROM $table');
    if (rows.isEmpty) return;
    final cols = tableColumns[table]!;
    final sql = insertOrReplaceSql(table, cols);
    for (var i = 0; i < rows.length; i += 200) {
      final chunk = rows.sublist(
        i,
        (i + 200 > rows.length) ? rows.length : i + 200,
      );
      final paramBatches = <List<Object?>>[];
      for (var j = 0; j < chunk.length; j++) {
        paramBatches.add(_extractRowValues(table, chunk[j], cols, i + j));
      }
      await tx.executeBatch(sql, paramBatches);
    }
  }

  static List<Object?> _extractRowValues(
    String table,
    Map<String, dynamic> raw,
    List<String> cols,
    int rowIndex,
  ) {
    final lowerMap = <String, dynamic>{};
    for (final entry in raw.entries) {
      lowerMap[_canonicalKey(entry.key)] = entry.value;
    }

    /*
    final values = <Object?>[];
    for (final col in cols) {
      if (col == 'id') {
        final rawId = lowerMap['id'] ??
            lowerMap['${table}_id'] ??
            lowerMap['itemid'] ??
            'row_$rowIndex';
        values.add(rawId.toString());
        continue;
      }
      final val = lowerMap[col.replaceAll('_', '')] ?? raw[col];
      values.add(_coerceColumnValue(table, col, val));
    }
    return values;
    */
    // Gene - Dec, 13, 2026: map users field aliases (fname/lname/isactive) and derive full_name if omitted
    final values = <Object?>[];
    for (final col in cols) {
      if (col == 'id') {
        final rawId = lowerMap['id'] ??
            lowerMap['${table}_id'] ??
            lowerMap['itemid'] ??
            (table == 'users' ? lowerMap['userid'] : null) ??
            'row_$rowIndex';
        values.add(rawId.toString());
        continue;
      }
      var val = lowerMap[col.replaceAll('_', '')] ?? raw[col];
      if (table == 'users') {
        if (val == null && col == 'first_name') {
          val = lowerMap['fname'];
        } else if (val == null && col == 'last_name') {
          val = lowerMap['lname'];
        } else if (val == null && col == 'active') {
          val = lowerMap['isactive'];
        } else if (col == 'full_name' &&
            (val == null || val.toString().trim().isEmpty)) {
          final first =
              (lowerMap['firstname'] ?? lowerMap['fname'] ?? '').toString().trim();
          final last =
              (lowerMap['lastname'] ?? lowerMap['lname'] ?? '').toString().trim();
          final joined = '$first $last'.trim();
          val = joined.isNotEmpty
              ? joined
              : (lowerMap['username'] ?? lowerMap['email']);
        }
      } else if (table == 'used_ports') {
        if (col == 'lcp_nap' && (val == null || val.toString().trim().isEmpty)) {
          final lcp = (lowerMap['lcp'] ?? '').toString().trim();
          final nap = (lowerMap['nap'] ?? '').toString().trim();
          final combined = '$lcp $nap'.trim();
          if (combined.isNotEmpty) val = combined;
        } else if (col == 'lcp_nap_port' &&
            (val == null || val.toString().trim().isEmpty)) {
          final lcpNap = (lowerMap['lcpnap'] ??
                  '${(lowerMap['lcp'] ?? '').toString().trim()} ${(lowerMap['nap'] ?? '').toString().trim()}')
              .toString()
              .trim();
          final port = (lowerMap['port'] ?? '').toString().trim();
          final combined = '$lcpNap $port'.trim();
          if (combined.isNotEmpty) val = combined;
        } else if (val is String) {
          val = val.trim();
        }
      }
      values.add(_coerceColumnValue(table, col, val));
    }
    return values;
  }

  static String _canonicalKey(String key) =>
      key.toLowerCase().replaceAll('_', '');

  static Object? _coerceColumnValue(String table, String col, Object? val) {
    if (val == null) return null;
    if (col == 'amount' ||
        col == 'conversion_factor' ||
        col == 'reorder_level_base' ||
        col == 'max_per_order_threshold' ||
        col == 'default_quantity') {
      return rowDouble(val) ??
          (col == 'max_per_order_threshold' ? null : (col == 'conversion_factor' ? 1.0 : 0.0));
    }
    // Gene - Dec, 13, 2026: coerce users.access_level_id and active (bool/int/string) as integer columns
    // Gene - Dec, 17, 2026: coerce v16 inv_* integer & bool-int columns while keeping legacy inventory_items.item_id as text
    if (col == 'quantity' ||
        col == 'discount_id' ||
        col == 'access_level_id' ||
        col == 'sort_order' ||
        col == 'category_id' ||
        col == 'router_id' ||
        col == 'team_id' ||
        col == 'kit_id' ||
        (col == 'item_id' && table == 'inv_kit_items')) {
      return rowIntOrNull(val);
    }
    if (col == 'active' ||
        col == 'is_active' ||
        col == 'allow_negative_on_field_usage') {
      if (val is bool) return val ? 1 : 0;
      if (val is num) return val != 0 ? 1 : 0;
      final normalized = val.toString().trim().toLowerCase();
      if (normalized == 'true' || normalized == '1' || normalized == 'yes') {
        return 1;
      }
      if (normalized == 'false' || normalized == '0' || normalized == 'no') {
        return 0;
      }
      return rowIntOrNull(val) ?? 1;
    }
    return val.toString();
  }

  Future<List<PlanDto>> getPlans() async {
    final rows = await _db
        .getAll('SELECT * FROM plans ORDER BY CAST(id AS INTEGER) ASC');
    return [
      for (final r in rows)
        PlanDto(
          id: rowInt(r['id']),
          name: rowText(r['name'])?.trim() ?? '',
          description: rowText(r['description'])?.trim() ?? '',
          amount: rowDouble(r['amount']) ?? 0.0,
          discountId: rowIntOrNull(r['discount_id']),
        ),
    ];
  }

  Future<List<RouterDto>> getRouters() async {
    final rows = await _db.getAll(
      'SELECT * FROM routers ORDER BY CAST(id AS INTEGER) ASC',
    );
    return [
      for (final r in rows)
        RouterDto(
          id: rowInt(r['id']),
          name: rowText(r['name'])?.trim() ?? '',
          description: rowText(r['description'])?.trim() ?? '',
          brand: rowText(r['brand'])?.trim() ?? '',
          model: rowText(r['model'])?.trim() ?? '',
        ),
    ];
  }

  Future<List<LcpOptionDto>> getLcps() async {
    final rows = await _db.getAll('SELECT * FROM lcp ORDER BY name ASC');
    return [
      for (final r in rows)
        LcpOptionDto(
          id: rowInt(r['id']),
          name: rowText(r['name'])?.trim() ?? '',
          description: rowText(r['description'])?.trim() ?? '',
        ),
    ];
  }

  Future<List<NapDto>> getNaps() async {
    final rows = await _db.getAll('SELECT * FROM nap ORDER BY name ASC');
    return [
      for (final r in rows)
        NapDto(
          id: rowInt(r['id']),
          name: rowText(r['name'])?.trim() ?? '',
          description: rowText(r['description'])?.trim() ?? '',
          createdDate: parseManilaLocalDate(r['created_date']),
        ),
    ];
  }

  Future<List<PortDto>> getPorts() async {
    final rows = await _db.getAll('SELECT * FROM ports ORDER BY name ASC');
    return [
      for (final r in rows)
        PortDto(
          id: rowInt(r['id']),
          name: rowText(r['name'])?.trim() ?? '',
          description: rowText(r['description'])?.trim() ?? '',
          createdByUserId: rowIntOrNull(r['created_by_user_id']),
          createdDate: parseManilaLocalDate(r['created_date']),
        ),
    ];
  }

  Future<List<InventoryItemDto>> getInventoryItems() async {
    final rows =
        await _db.getAll('SELECT * FROM inventory_items ORDER BY name ASC');
    return [
      for (final r in rows)
        InventoryItemDto(
          id: rowInt(r['id']),
          itemId: rowText(r['item_id'])?.trim() ?? '',
          name: rowText(r['name'])?.trim() ?? '',
          description: rowText(r['description'])?.trim() ?? '',
          category: rowText(r['category'])?.trim(),
          supplier: rowText(r['supplier'])?.trim() ?? '',
          quantity: rowInt(r['quantity']),
          image: rowText(r['image'])?.trim(),
          userEmail: rowText(r['user_email'])?.trim(),
          modifiedDate: parseManilaLocalDate(r['modified_date']),
        ),
    ];
  }

  /*
  Future<List<Map<String, Object?>>> getRawTable(String tableName) {
    if (!allTableNames.contains(tableName)) {
      throw ArgumentError('Unsupported lookup table: $tableName');
    }
    return _db.getAll('SELECT * FROM $tableName ORDER BY name ASC');
  }
  */
  // Gene - Dec, 13, 2026: support users and inventory_logs ordering in getRawTable and add typed getUsers()
  Future<List<Map<String, Object?>>> getRawTable(String tableName) {
    if (!allTableNames.contains(tableName)) {
      throw ArgumentError('Unsupported lookup table: $tableName');
    }
    if (tableName == 'users') {
      return _db.getAll(
        "SELECT * FROM users ORDER BY LOWER(COALESCE(NULLIF(TRIM(full_name), ''), username, email, '')) ASC",
      );
    }
    if (tableName == 'inventory_logs') {
      return _db
          .getAll('SELECT * FROM inventory_logs ORDER BY created_date DESC');
    }
    if (tableName == 'used_ports') {
      return _db.getAll('SELECT * FROM used_ports ORDER BY lcp_nap_port ASC');
    }
    if (tableName == 'inv_categories') {
      return _db.getAll(
        'SELECT * FROM inv_categories ORDER BY sort_order ASC, name ASC',
      );
    }
    if (tableName == 'inv_items') {
      return _db.getAll('SELECT * FROM inv_items ORDER BY display_name ASC');
    }
    if (tableName == 'inv_kit_items') {
      return _db.getAll(
        'SELECT * FROM inv_kit_items ORDER BY kit_id ASC, sort_order ASC',
      );
    }
    return _db.getAll('SELECT * FROM $tableName ORDER BY name ASC');
  }

  Future<List<LookupUserDto>> getUsers() async {
    final rows = await _db.getAll(
      "SELECT * FROM users ORDER BY LOWER(COALESCE(NULLIF(TRIM(full_name), ''), username, email, '')) ASC",
    );
    return [for (final r in rows) LookupUserDto.fromRow(r)];
  }

  Future<List<Map<String, Object?>>> getVlans() => getRawTable('vlans');
  Future<List<Map<String, Object?>>> getLcpNaps() => getRawTable('lcpnap');
  Future<List<Map<String, Object?>>> getLcpNapPorts() =>
      getRawTable('lcpnap_ports');
  Future<List<Map<String, Object?>>> getInventoryCategories() =>
      getRawTable('inventory_categories');
  Future<List<Map<String, Object?>>> getInventoryLogs() =>
      _db.getAll('SELECT * FROM inventory_logs ORDER BY created_date DESC');

  // Gene - Dec, 11, 2026: wipe cached lookup tables when switching between staging and live
  Future<void> clearAll() async {
    await _db.writeTransaction((tx) async {
      for (final table in allTableNames) {
        await tx.execute('DELETE FROM $table');
      }
    });
  }
}
