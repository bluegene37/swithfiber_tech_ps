import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/sql_values.dart';
import '../models/inventory_models.dart';

class InventoryRepository {
  final AppDatabase _db;
  static const Uuid _uuid = Uuid();

  InventoryRepository(this._db);

  AppDatabase get database => _db;

  /// Canonical legacy/BOM name aliases mapped onto AppSheet Row IDs or SKU search keys.
  static const Map<String, ({String? legacyRowId, List<String> terms})>
      _legacyAliasMap = {
    'drop cable (m)': (
      legacyRowId: '2023100420230022', // 1 CORE — 1KM FIBER OPTIC CABLE
      terms: ['1 core', 'drop cable', '1km fiber optic cable'],
    ),
    'drop cable': (
      legacyRowId: '2023100420230022',
      terms: ['1 core', 'drop cable', '1km fiber optic cable'],
    ),
    'sc/apc fast connector': (
      legacyRowId:
          '20240517155217000', // SUMITOMO SC CONNECTOR (fallback to SC CONNECTOR)
      terms: ['sumitomo sc connector', 'sc connector', 'fast connector'],
    ),
    'fast connector': (
      legacyRowId: '20240517155217000',
      terms: ['sumitomo sc connector', 'sc connector'],
    ),
    's-clamp': (
      legacyRowId: '2023100420230028', // F-CLAMP
      terms: ['f-clamp', 's-clamp'],
    ),
    'f-clamp': (
      legacyRowId: '2023100420230028',
      terms: ['f-clamp'],
    ),
    'patch cord': (
      legacyRowId: '2023100420230023', // APC-SC TO APC-SC (GREEN)
      terms: ['apc-sc to apc-sc (green)', 'apc-sc to apc-sc', 'patch cable'],
    ),
    'patch cable': (
      legacyRowId: '2023100420230023',
      terms: ['apc-sc to apc-sc (green)', 'patch cable'],
    ),
    'fiber wall plate': (
      legacyRowId: '2023100420230030', // IOO BOX
      terms: ['ioo box', 'fiber wall plate'],
    ),
    'ioo box': (
      legacyRowId: '2023100420230030',
      terms: ['ioo box'],
    ),
    'house bracket': (
      legacyRowId: '2023100420230026', // HOUSE BRACKET
      terms: ['house bracket'],
    ),
    'mid span': (
      legacyRowId: '2023100420230027', // MID SPAN
      terms: ['mid span'],
    ),
    'cable clip': (
      legacyRowId: '20240419171720000', // CABLE CLIP 6MM
      terms: ['cable clip 6mm', 'cable clip', 'flat cable clip'],
    ),
  };

  Future<List<InvCategoryDto>> getCategories() async {
    final rows = await _db.getAll(
      'SELECT * FROM inv_categories '
      'WHERE COALESCE(is_active, 1) = 1 '
      'ORDER BY sort_order ASC, LOWER(name) ASC',
    );
    return [for (final r in rows) InvCategoryDto.fromRow(r)];
  }

  Future<List<InvItemDto>> getAllActiveItems() async {
    final rows = await _db.getAll(
      'SELECT i.*, c.name AS category_name '
      'FROM inv_items i '
      'LEFT JOIN inv_categories c ON c.id = CAST(i.category_id AS TEXT) '
      'WHERE COALESCE(i.is_active, 1) = 1 '
      'ORDER BY LOWER(COALESCE(NULLIF(TRIM(i.display_name), \'\'), i.item_name)) ASC',
    );
    return [for (final r in rows) InvItemDto.fromRow(r)];
  }

  Future<List<InvItemDto>> getFieldItems({
    bool includeOsp = false,
    String? search,
    int? categoryId,
  }) async {
    final whereParts = <String>[
      'COALESCE(i.is_active, 1) = 1',
      "UPPER(COALESCE(i.tracking_mode, '')) = 'CONSUMABLE'",
      includeOsp
          ? "UPPER(COALESCE(i.field_scope, '')) IN ('FTTH', 'BOTH', 'OSP')"
          : "UPPER(COALESCE(i.field_scope, '')) IN ('FTTH', 'BOTH')",
    ];
    final params = <Object?>[];

    if (categoryId != null && categoryId > 0) {
      whereParts.add('i.category_id = CAST(? AS INTEGER)');
      params.add(categoryId);
    }
    final cleanSearch = search?.trim().toLowerCase() ?? '';
    if (cleanSearch.isNotEmpty) {
      final like = '%$cleanSearch%';
      whereParts.add(
        '(LOWER(COALESCE(i.display_name, \'\')) LIKE ? '
        'OR LOWER(COALESCE(i.item_name, \'\')) LIKE ? '
        'OR LOWER(COALESCE(i.item_description, \'\')) LIKE ? '
        'OR LOWER(COALESCE(i.sku_code, \'\')) LIKE ?)',
      );
      params.addAll([like, like, like, like]);
    }

    final rows = await _db.getAll(
      'SELECT i.*, c.name AS category_name '
      'FROM inv_items i '
      'LEFT JOIN inv_categories c ON c.id = CAST(i.category_id AS TEXT) '
      'WHERE ${whereParts.join(' AND ')} '
      'ORDER BY LOWER(COALESCE(NULLIF(TRIM(i.display_name), \'\'), i.item_name)) ASC',
      params,
    );
    return [for (final r in rows) InvItemDto.fromRow(r)];
  }

  Future<List<InvItemDto>> getSerializedItems() async {
    final rows = await _db.getAll(
      'SELECT i.*, c.name AS category_name '
      'FROM inv_items i '
      'LEFT JOIN inv_categories c ON c.id = CAST(i.category_id AS TEXT) '
      'WHERE COALESCE(i.is_active, 1) = 1 '
      "AND UPPER(COALESCE(i.tracking_mode, '')) = 'SERIALIZED_CPE' "
      'ORDER BY LOWER(COALESCE(NULLIF(TRIM(i.display_name), \'\'), i.item_name)) ASC',
    );
    return [for (final r in rows) InvItemDto.fromRow(r)];
  }

  Future<Map<int, double>> getTeamStockMap({Set<int>? teamIds}) async {
    final rows = await getTeamStockBalances(teamIds: teamIds);
    final result = <int, double>{};
    for (final bal in rows) {
      result[bal.itemId] = (result[bal.itemId] ?? 0.0) + bal.qtyOnHandBase;
    }
    return result;
  }

  Future<List<TeamStockBalanceDto>> getTeamStockBalances({
    Set<int>? teamIds,
  }) async {
    final (sql, params) = _buildTeamStockSql(teamIds);
    final rows = await _db.getAll(sql, params);
    return [for (final r in rows) TeamStockBalanceDto.fromRow(r)];
  }

  Stream<List<TeamStockBalanceDto>> watchTeamStock({Set<int>? teamIds}) {
    final (sql, params) = _buildTeamStockSql(teamIds);
    return _db.watch(sql, parameters: params).map(
          (rows) => [for (final r in rows) TeamStockBalanceDto.fromRow(r)],
        );
  }

  (String, List<Object?>) _buildTeamStockSql(Set<int>? teamIds) {
    final cleanTeamIds = _cleanPositiveIds(teamIds);
    final whereParts = <String>[];
    final params = <Object?>[];
    if (cleanTeamIds.isNotEmpty) {
      whereParts.add('b.team_id IN (${placeholders(cleanTeamIds.length)})');
      params.addAll(cleanTeamIds);
    }
    final whereClause =
        whereParts.isEmpty ? '' : 'WHERE ${whereParts.join(' AND ')} ';

    final sql = 'SELECT '
        'b.id, b.location_id, b.team_id, b.item_id, '
        'b.qty_on_hand_base, b.qty_reserved_base, b.total_stock_in_base, '
        'b.last_movement_at_utc, b.modified_at_utc, '
        'i.display_name AS i_display_name, i.item_name AS i_item_name, '
        'i.sku_code AS i_sku_code, i.consume_unit AS i_consume_unit, '
        'i.stock_unit AS i_stock_unit, i.conversion_factor AS i_conversion_factor, '
        'i.reorder_level_base AS i_reorder_level_base, '
        'i.tracking_mode AS i_tracking_mode, i.field_scope AS i_field_scope, '
        'c.name AS c_name '
        'FROM team_stock_balances b '
        'LEFT JOIN inv_items i ON i.id = CAST(b.item_id AS TEXT) '
        'LEFT JOIN inv_categories c ON c.id = CAST(i.category_id AS TEXT) '
        '$whereClause'
        'ORDER BY LOWER(COALESCE(NULLIF(TRIM(i.display_name), \'\'), i.item_name, \'\')) ASC';
    return (sql, params);
  }

  Stream<List<TeamSerializedUnitDto>> watchTeamSerializedUnits({
    Set<int>? teamIds,
  }) {
    final cleanTeamIds = _cleanPositiveIds(teamIds);
    final whereParts = <String>[
      "UPPER(COALESCE(s.status, '')) IN ('ISSUED_TO_TEAM', 'PULLED_OUT_IN_TRANSIT')",
    ];
    final params = <Object?>[];
    if (cleanTeamIds.isNotEmpty) {
      whereParts
          .add('s.current_team_id IN (${placeholders(cleanTeamIds.length)})');
      params.addAll(cleanTeamIds);
    }

    final sql = 'SELECT '
        's.id, s.item_id, s.serial_number, s.mac_address, s.status, '
        's.current_location_id, s.current_team_id, s.account_no, '
        's.last_order_type, s.last_order_id, s.issued_at_utc, '
        's.pulled_out_at_utc, s.notes, '
        'i.display_name AS i_display_name, i.sku_code AS i_sku_code, '
        'i.router_id AS i_router_id '
        'FROM team_serialized_units s '
        'LEFT JOIN inv_items i ON i.id = CAST(s.item_id AS TEXT) '
        'WHERE ${whereParts.join(' AND ')} '
        'ORDER BY LOWER(COALESCE(i.display_name, \'\')) ASC, '
        'LOWER(s.serial_number) ASC';
    return _db.watch(sql, parameters: params).map(
          (rows) => [for (final r in rows) TeamSerializedUnitDto.fromRow(r)],
        );
  }

  Future<List<TeamSerializedUnitDto>> getTeamSerializedUnits({
    Set<int>? teamIds,
  }) async {
    final cleanTeamIds = _cleanPositiveIds(teamIds);
    final whereParts = <String>[
      "UPPER(COALESCE(s.status, '')) IN ('ISSUED_TO_TEAM', 'PULLED_OUT_IN_TRANSIT')",
    ];
    final params = <Object?>[];
    if (cleanTeamIds.isNotEmpty) {
      whereParts
          .add('s.current_team_id IN (${placeholders(cleanTeamIds.length)})');
      params.addAll(cleanTeamIds);
    }

    final rows = await _db.getAll(
      'SELECT '
      's.id, s.item_id, s.serial_number, s.mac_address, s.status, '
      's.current_location_id, s.current_team_id, s.account_no, '
      's.last_order_type, s.last_order_id, s.issued_at_utc, '
      's.pulled_out_at_utc, s.notes, '
      'i.display_name AS i_display_name, i.sku_code AS i_sku_code, '
      'i.router_id AS i_router_id '
      'FROM team_serialized_units s '
      'LEFT JOIN inv_items i ON i.id = CAST(s.item_id AS TEXT) '
      'WHERE ${whereParts.join(' AND ')} '
      'ORDER BY LOWER(COALESCE(i.display_name, \'\')) ASC, '
      'LOWER(s.serial_number) ASC',
      params,
    );
    return [for (final r in rows) TeamSerializedUnitDto.fromRow(r)];
  }

  Stream<List<TeamBorrowedLogDto>> watchTeamBorrowedLogs({
    Set<int>? teamIds,
    int? userId,
  }) {
    final (sql, params) = _buildBorrowedLogsSql(teamIds, userId);
    return _db.watch(sql, parameters: params).map(
          (rows) => [for (final r in rows) TeamBorrowedLogDto.fromRow(r)],
        );
  }

  Future<List<TeamBorrowedLogDto>> getTeamBorrowedLogs({
    Set<int>? teamIds,
    int? userId,
  }) async {
    final (sql, params) = _buildBorrowedLogsSql(teamIds, userId);
    final rows = await _db.getAll(sql, params);
    return [for (final r in rows) TeamBorrowedLogDto.fromRow(r)];
  }

  (String, List<Object?>) _buildBorrowedLogsSql(
    Set<int>? teamIds,
    int? userId,
  ) {
    final cleanTeamIds = _cleanPositiveIds(teamIds);
    final whereParts = <String>[
      "UPPER(COALESCE(b.status, '')) IN ('BORROWED', 'PARTIAL_RETURN', 'OVERDUE')",
    ];
    final params = <Object?>[];
    final scopeParts = <String>[];
    if (cleanTeamIds.isNotEmpty) {
      scopeParts.add(
        'b.borrower_team_id IN (${placeholders(cleanTeamIds.length)})',
      );
      params.addAll(cleanTeamIds);
    }
    if (userId != null && userId > 0) {
      scopeParts.add('b.borrower_user_id = CAST(? AS INTEGER)');
      params.add(userId);
    }
    if (scopeParts.isNotEmpty) {
      whereParts.add('(${scopeParts.join(' OR ')})');
    }

    final sql = 'SELECT '
        'b.id, b.item_id, b.asset_tag_or_serial, b.quantity, '
        'b.returned_quantity, b.borrower_team_id, b.borrower_user_id, '
        'b.issued_at_utc, b.expected_return_date, b.status, b.remarks, '
        'i.display_name AS i_display_name, i.sku_code AS i_sku_code, '
        'i.consume_unit AS i_consume_unit '
        'FROM team_borrowed_logs b '
        'LEFT JOIN inv_items i ON i.id = CAST(b.item_id AS TEXT) '
        'WHERE ${whereParts.join(' AND ')} '
        'ORDER BY CASE UPPER(b.status) WHEN \'OVERDUE\' THEN 0 ELSE 1 END, '
        'b.issued_at_utc DESC';
    return (sql, params);
  }

  (String, List<Object?>) _buildTransferFormsSql(Set<int>? teamIds) {
    final cleanTeamIds = _cleanPositiveIds(teamIds);
    final whereParts = <String>[
      "UPPER(COALESCE(tf.status, 'PENDING_RECEIPT')) IN ('PENDING_RECEIPT', 'RECEIVED')",
    ];
    final params = <Object?>[];
    if (cleanTeamIds.isNotEmpty) {
      whereParts.add('tf.team_id IN (${placeholders(cleanTeamIds.length)})');
      params.addAll(cleanTeamIds);
    }

    final sql = 'SELECT tf.*, '
        '(SELECT COUNT(*) FROM team_transfer_form_items li WHERE li.transfer_uid = tf.id) AS _item_cnt '
        'FROM team_transfer_forms tf '
        'WHERE ${whereParts.join(' AND ')} '
        "ORDER BY CASE UPPER(COALESCE(tf.status, '')) WHEN 'PENDING_RECEIPT' THEN 0 ELSE 1 END, "
        'tf.released_at_utc DESC, tf.transfer_date DESC';
    return (sql, params);
  }

  Future<List<TeamTransferFormDto>> _hydrateTransferForms(
    List<Map<String, Object?>> headerRows,
  ) async {
    if (headerRows.isEmpty) return const [];
    final headers = [
      for (final r in headerRows) TeamTransferFormDto.fromRow(r)
    ];
    final uids = [
      for (final h in headers)
        if (h.id.isNotEmpty) h.id
    ];
    final itemsByUid = <String, List<TeamTransferFormItemDto>>{};

    if (uids.isNotEmpty) {
      final itemRows = await _db.getAll(
        'SELECT * FROM team_transfer_form_items '
        'WHERE transfer_uid IN (${placeholders(uids.length)}) '
        'ORDER BY line_no ASC, id ASC',
        uids,
      );
      for (final row in itemRows) {
        final dto = TeamTransferFormItemDto.fromRow(row);
        itemsByUid.putIfAbsent(dto.transferUid, () => []).add(dto);
      }
    }

    return [
      for (final h in headers) h.copyWithItems(itemsByUid[h.id] ?? const []),
    ];
  }

  Future<List<TeamTransferFormDto>> getTeamTransferForms({
    Set<int>? teamIds,
  }) async {
    final (sql, params) = _buildTransferFormsSql(teamIds);
    final rows = await _db.getAll(sql, params);
    return _hydrateTransferForms(rows);
  }

  Stream<List<TeamTransferFormDto>> watchTeamTransferForms({
    Set<int>? teamIds,
  }) {
    final (sql, params) = _buildTransferFormsSql(teamIds);
    return _db.watch(sql, parameters: params).asyncMap(_hydrateTransferForms);
  }

  Future<void> acknowledgeTransferReceipt({
    required String transferUid,
    required String receivedByName,
    int? receivedByUserId,
    String? receivedBySignatureDataUrl,
    String? receiptRemarks,
  }) async {
    final cleanUid = transferUid.trim();
    final cleanName = receivedByName.trim();
    if (cleanUid.isEmpty) {
      throw ArgumentError('transferUid is required');
    }
    if (cleanName.isEmpty) {
      throw ArgumentError('receivedByName is required');
    }

    final cleanSig = receivedBySignatureDataUrl?.trim();
    final hasSig = cleanSig != null && cleanSig.isNotEmpty ? 1 : 0;
    final cleanNotes = _cleanRemarks(receiptRemarks);
    final nowIso = DateTime.now().toUtc().toIso8601String();

    await _db.execute(
      'UPDATE team_transfer_forms SET '
      "status = 'RECEIVED', "
      'received_by_user_id = COALESCE(CAST(? AS INTEGER), received_by_user_id), '
      'received_by_name = ?, '
      'received_by_signature = COALESCE(?, received_by_signature), '
      'has_received_signature = CASE WHEN ? = 1 THEN 1 ELSE COALESCE(has_received_signature, 0) END, '
      'received_at_utc = COALESCE(received_at_utc, ?), '
      'receipt_remarks = COALESCE(?, receipt_remarks), '
      'modified_at_utc = ? '
      'WHERE id = ?',
      [
        (receivedByUserId != null && receivedByUserId > 0)
            ? receivedByUserId
            : null,
        cleanName,
        (cleanSig != null && cleanSig.isNotEmpty) ? cleanSig : null,
        hasSig,
        nowIso,
        cleanNotes,
        nowIso,
        cleanUid,
      ],
    );
  }

  Stream<List<OrderMaterialDto>> watchOrderMaterials(
    String entityType,
    int entityId,
  ) {
    final normalizedType = _normalizeEntityType(entityType);
    return _db.watch(
      'SELECT om.*, i.display_name AS i_display_name, '
      'i.consume_unit AS i_consume_unit '
      'FROM order_materials om '
      'LEFT JOIN inv_items i ON i.id = CAST(om.item_id AS TEXT) '
      'WHERE UPPER(om.entity_type) = UPPER(?) '
      'AND om.entity_id = CAST(? AS INTEGER) '
      "AND UPPER(COALESCE(om.status, 'POSTED')) != 'REVERSED' "
      'ORDER BY om.recorded_at_utc ASC, om.id ASC',
      parameters: [normalizedType, entityId],
    ).map((rows) => [for (final r in rows) OrderMaterialDto.fromRow(r)]);
  }

  Future<List<OrderMaterialDto>> getOrderMaterials(
    String entityType,
    int entityId,
  ) async {
    final normalizedType = _normalizeEntityType(entityType);
    final rows = await _db.getAll(
      'SELECT om.*, i.display_name AS i_display_name, '
      'i.consume_unit AS i_consume_unit '
      'FROM order_materials om '
      'LEFT JOIN inv_items i ON i.id = CAST(om.item_id AS TEXT) '
      'WHERE UPPER(om.entity_type) = UPPER(?) '
      'AND om.entity_id = CAST(? AS INTEGER) '
      "AND UPPER(COALESCE(om.status, 'POSTED')) != 'REVERSED' "
      'ORDER BY om.recorded_at_utc ASC, om.id ASC',
      [normalizedType, entityId],
    );
    return [for (final r in rows) OrderMaterialDto.fromRow(r)];
  }

  Future<TeamSerializedUnitDto?> matchSerializedUnit(String serial) async {
    final clean = serial.trim();
    if (clean.isEmpty) return null;
    final row = await _db.getOptional(
      'SELECT '
      's.id, s.item_id, s.serial_number, s.mac_address, s.status, '
      's.current_location_id, s.current_team_id, s.account_no, '
      's.last_order_type, s.last_order_id, s.issued_at_utc, '
      's.pulled_out_at_utc, s.notes, '
      'i.display_name AS i_display_name, i.sku_code AS i_sku_code, '
      'i.router_id AS i_router_id '
      'FROM team_serialized_units s '
      'LEFT JOIN inv_items i ON i.id = CAST(s.item_id AS TEXT) '
      'WHERE UPPER(TRIM(s.serial_number)) = UPPER(?) '
      'LIMIT 1',
      [clean],
    );
    return row == null ? null : TeamSerializedUnitDto.fromRow(row);
  }

  Future<InvItemDto?> resolveSerializedItemForRouterModel(
    String? routerModel, {
    int? routerId,
  }) async {
    if (routerId != null && routerId > 0) {
      final byRouterId = await _db.getOptional(
        'SELECT i.*, c.name AS category_name '
        'FROM inv_items i '
        'LEFT JOIN inv_categories c ON c.id = CAST(i.category_id AS TEXT) '
        'WHERE i.router_id = CAST(? AS INTEGER) '
        'AND COALESCE(i.is_active, 1) = 1 '
        'LIMIT 1',
        [routerId],
      );
      if (byRouterId != null) return InvItemDto.fromRow(byRouterId);
    }

    final raw = routerModel?.trim() ?? '';
    if (raw.isEmpty) return null;

    final serialized = await getSerializedItems();
    if (serialized.isEmpty) return null;

    final lower = raw.toLowerCase();
    final compact = _alnumCompact(lower);

    // Common label-to-model hints matching dbo.ROUTER in SWITCH_Staging
    if (lower.contains('5v5') || lower.contains('8145')) {
      for (final item in serialized) {
        if (item.routerId == 3 ||
            _alnumCompact(item.displayName).contains('eg8145v5')) {
          return item;
        }
      }
    }
    if (lower.contains('f670')) {
      for (final item in serialized) {
        if (item.routerId == 6 ||
            _alnumCompact(item.displayName).contains('f670l')) {
          return item;
        }
      }
    }
    if (lower.contains('ut-xp') ||
        lower.contains('utking') ||
        lower.contains('6486')) {
      for (final item in serialized) {
        if (item.routerId == 5 ||
            _alnumCompact(item.displayName).contains('6486')) {
          return item;
        }
      }
    }
    if (lower.contains('hg260p')) {
      for (final item in serialized) {
        if (item.routerId == 2 ||
            _alnumCompact(item.displayName).contains('hg260p')) {
          return item;
        }
      }
    }
    if (lower.contains('hg260')) {
      for (final item in serialized) {
        if (item.routerId == 1 ||
            _alnumCompact(item.displayName).contains('hg260')) {
          return item;
        }
      }
    }
    if (lower.contains('sf70')) {
      for (final item in serialized) {
        if (item.routerId == 4 ||
            _alnumCompact(item.displayName).contains('sf70l')) {
          return item;
        }
      }
    }

    for (final item in serialized) {
      final d = item.displayName.toLowerCase();
      final n = item.itemName.toLowerCase();
      if (d == lower || n == lower) return item;
    }
    for (final item in serialized) {
      final dc = _alnumCompact(item.displayName);
      final nc = _alnumCompact(item.itemName);
      if (dc.contains(compact) || compact.contains(nc)) {
        return item;
      }
    }
    return null;
  }

  Future<List<InvKitItemDto>> getKitItems(String kitCode) async {
    final cleanCode = kitCode.trim().toUpperCase();
    if (cleanCode.isEmpty) return const [];
    final rows = await _db.getAll(
      'SELECT ki.id, ki.kit_id, ki.item_id, ki.default_quantity, ki.unit, ki.sort_order, '
      'i.sku_code AS i_sku_code, i.legacy_appsheet_row_id AS i_legacy_appsheet_row_id, '
      'i.category_id AS i_category_id, c.name AS i_category_name, '
      'i.item_name AS i_item_name, i.item_description AS i_item_description, '
      'i.display_name AS i_display_name, i.tracking_mode AS i_tracking_mode, '
      'i.field_scope AS i_field_scope, i.stock_unit AS i_stock_unit, '
      'i.consume_unit AS i_consume_unit, i.conversion_factor AS i_conversion_factor, '
      'i.reorder_level_base AS i_reorder_level_base, '
      'i.max_per_order_threshold AS i_max_per_order_threshold, '
      'i.router_id AS i_router_id, i.image_url AS i_image_url, '
      'i.is_active AS i_is_active '
      'FROM inv_kit_items ki '
      'INNER JOIN inv_kits k ON k.id = CAST(ki.kit_id AS TEXT) '
      'INNER JOIN inv_items i ON i.id = CAST(ki.item_id AS TEXT) '
      'LEFT JOIN inv_categories c ON c.id = CAST(i.category_id AS TEXT) '
      'WHERE UPPER(k.code) = ? '
      'AND COALESCE(k.is_active, 1) = 1 '
      'AND COALESCE(i.is_active, 1) = 1 '
      'ORDER BY ki.sort_order ASC, CAST(ki.id AS INTEGER) ASC',
      [cleanCode],
    );
    return [for (final r in rows) InvKitItemDto.fromJoinedRow(r)];
  }

  Future<InvItemDto?> resolveItemByLegacyNameOrAlias(String label) async {
    final clean = label.trim();
    if (clean.isEmpty) return null;
    final items = await getAllActiveItems();
    return matchItemInMemory(items, clean);
  }

  /// Synchronous SKU lookup shared across JO/SO quick-add chips, BOM import,
  /// and offline persistence. Checks legacy AppSheet row IDs first, then
  /// alias terms, exact display/item/SKU names, and partial matches.
  static InvItemDto? matchItemInMemory(
    List<InvItemDto> items,
    String label, {
    List<String> aliases = const [],
  }) {
    final clean = label.trim();
    if (clean.isEmpty || items.isEmpty) return null;

    for (final candidate in [clean, ...aliases]) {
      final lower = candidate.trim().toLowerCase();
      if (lower.isEmpty) continue;
      final alias = _legacyAliasMap[lower];
      if (alias != null) {
        if (alias.legacyRowId != null) {
          for (final item in items) {
            if (item.legacyAppSheetRowId?.trim() == alias.legacyRowId) {
              return item;
            }
          }
        }
        for (final term in alias.terms) {
          for (final item in items) {
            if (item.displayName.toLowerCase() == term ||
                item.itemName.toLowerCase() == term) {
              return item;
            }
          }
        }
        for (final term in alias.terms) {
          for (final item in items) {
            if (item.displayName.toLowerCase().contains(term) ||
                item.itemName.toLowerCase().contains(term)) {
              return item;
            }
          }
        }
      }

      for (final item in items) {
        if (item.displayName.toLowerCase() == lower ||
            item.itemName.toLowerCase() == lower ||
            item.skuCode.toLowerCase() == lower) {
          return item;
        }
      }
      for (final item in items) {
        if (item.displayName.toLowerCase().contains(lower) ||
            item.itemName.toLowerCase().contains(lower)) {
          return item;
        }
      }
    }
    return null;
  }

  Future<List<OrderMaterialDraft>> buildConsumableDrafts({
    required Map<String, int> materialsUsed,
    required Map<String, InvItemDto> selectedSkusByLabel,
    required List<InvItemDto> fallbackItems,
  }) async {
    final allItems =
        fallbackItems.isNotEmpty ? fallbackItems : await getAllActiveItems();
    final draftsByKey = <int, OrderMaterialDraft>{};

    for (final entry in materialsUsed.entries) {
      if (entry.value <= 0) continue;
      final sku = selectedSkusByLabel[entry.key] ??
          matchItemInMemory(allItems, entry.key);
      if (sku == null) continue;

      final existing = draftsByKey[sku.id];
      final nextQty = (existing?.quantityInput ?? 0) + entry.value.toDouble();
      draftsByKey[sku.id] = OrderMaterialDraft(
        itemId: sku.id,
        displayName: sku.shortDisplayName,
        quantityInput: nextQty,
        inputUnit: sku.consumeUnit,
        actionType: 'CONSUMED',
      );
    }

    return draftsByKey.values.toList();
  }

  /// Persists order material lines locally inside a single SQLite write transaction.
  /// - New rows get a UUID v4 `id` and enqueue a PUT in `ps_crud`.
  /// - Updated rows update in place and enqueue a PATCH in `ps_crud`.
  /// - Removed active rows are soft-reversed (`quantity_input=0, quantity_base=0, status='REVERSED'`)
  ///   so backend van-stock deltas reconcile idempotently.
  Future<void> saveOrderMaterials({
    required String entityType,
    required int entityId,
    required List<OrderMaterialDraft> drafts,
    int? teamId,
    int? recordedByUserId,
    String? recordedByEmail,
  }) async {
    if (entityId <= 0) {
      throw ArgumentError.value(entityId, 'entityId', 'Must be positive');
    }
    final normalizedType = _normalizeEntityType(entityType);
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final cleanEmail = recordedByEmail?.trim();
    final effectiveUserId = (recordedByUserId != null && recordedByUserId > 0)
        ? recordedByUserId
        : null;

    await _db.writeTransaction((tx) async {
      final itemRows = await tx.getAll(
        'SELECT * FROM inv_items WHERE COALESCE(is_active, 1) = 1',
      );
      final itemsById = <int, InvItemDto>{
        for (final r in itemRows) rowInt(r['id']): InvItemDto.fromRow(r),
      };

      final existingRows = await tx.getAll(
        'SELECT * FROM order_materials '
        'WHERE UPPER(entity_type) = UPPER(?) '
        'AND entity_id = CAST(? AS INTEGER)',
        [normalizedType, entityId],
      );

      final existingByUid = <String, OrderMaterialDto>{};
      final existingByKey = <String, List<OrderMaterialDto>>{};
      for (final row in existingRows) {
        final dto = OrderMaterialDto.fromRow(row);
        existingByUid[dto.id] = dto;
        final matchKey = _compositeKey(
          dto.itemId,
          _normalizeActionType(dto.actionType),
          dto.serialNumber,
        );
        existingByKey.putIfAbsent(matchKey, () => []).add(dto);
      }

      final touchedUids = <String>{};

      for (final draft in drafts) {
        if (draft.itemId <= 0 || draft.quantityInput <= 0) continue;

        final action = _normalizeActionType(draft.actionType);
        final cleanSn = _cleanSerial(draft.serialNumber);
        final item = itemsById[draft.itemId];
        final unit =
            _normalizeUnit(draft.inputUnit, item?.consumeUnit ?? 'PCS');
        final qtyBase = item != null
            ? item.toBaseQuantity(draft.quantityInput, unit)
            : draft.quantityInput;

        OrderMaterialDto? match;
        final preferredUid = draft.usageUid?.trim();
        if (preferredUid != null && preferredUid.isNotEmpty) {
          final cand = existingByUid[preferredUid];
          if (cand != null &&
              cand.itemId == draft.itemId &&
              !touchedUids.contains(cand.id)) {
            match = cand;
          }
        }
        if (match == null) {
          final key = _compositeKey(draft.itemId, action, cleanSn);
          final candidates = existingByKey[key] ?? const [];
          // Prefer still-active row, otherwise revive a REVERSED row with the same UsageUid.
          for (final c in candidates) {
            if (!touchedUids.contains(c.id) && !c.isReversed) {
              match = c;
              break;
            }
          }
          if (match == null) {
            for (final c in candidates) {
              if (!touchedUids.contains(c.id)) {
                match = c;
                break;
              }
            }
          }
        }

        if (match != null) {
          touchedUids.add(match.id);
          final unchanged = !match.isReversed &&
              (match.quantityInput - draft.quantityInput).abs() < 0.0001 &&
              (match.quantityBase - qtyBase).abs() < 0.0001 &&
              match.inputUnit.toUpperCase() == unit &&
              (match.serialNumber ?? '') == (cleanSn ?? '') &&
              (draft.remarks == null ||
                  (match.remarks ?? '') == draft.remarks!.trim());
          if (unchanged) {
            continue;
          }
          if (match.isLocked) {
            // Admin-locked lines cannot be silently overwritten from client forms.
            continue;
          }
          await tx.execute(
            'UPDATE order_materials SET '
            'team_id = COALESCE(CAST(? AS INTEGER), team_id), '
            'quantity_base = ?, '
            'quantity_input = ?, '
            'input_unit = ?, '
            'serial_number = ?, '
            'action_type = ?, '
            "status = 'POSTED', "
            'remarks = COALESCE(?, remarks), '
            'recorded_by_user_id = COALESCE(CAST(? AS INTEGER), recorded_by_user_id), '
            'recorded_by_email = COALESCE(?, recorded_by_email), '
            "source = 'MOBILE_TECH_APP', "
            'modified_at_utc = ? '
            'WHERE id = ?',
            [
              teamId,
              qtyBase,
              draft.quantityInput,
              unit,
              cleanSn,
              action,
              _cleanRemarks(draft.remarks),
              effectiveUserId,
              (cleanEmail != null && cleanEmail.isNotEmpty) ? cleanEmail : null,
              nowIso,
              match.id,
            ],
          );
        } else {
          final uid = _uuid.v4();
          touchedUids.add(uid);
          await tx.execute(
            'INSERT INTO order_materials ('
            'id, server_id, entity_type, entity_id, item_id, location_id, team_id, '
            'quantity_base, quantity_input, input_unit, posted_quantity_base, '
            'serial_number, action_type, status, has_variance, is_anomaly, '
            'anomaly_reason, remarks, recorded_by_user_id, recorded_by_email, '
            'source, recorded_at_utc, modified_at_utc'
            ') VALUES (?, NULL, ?, ?, ?, NULL, ?, ?, ?, ?, NULL, ?, ?, ?, 0, 0, NULL, ?, ?, ?, ?, ?, ?)',
            [
              uid,
              normalizedType,
              entityId,
              draft.itemId,
              (teamId != null && teamId > 0) ? teamId : null,
              qtyBase,
              draft.quantityInput,
              unit,
              cleanSn,
              action,
              'POSTED',
              _cleanRemarks(draft.remarks),
              effectiveUserId,
              (cleanEmail != null && cleanEmail.isNotEmpty) ? cleanEmail : null,
              'MOBILE_TECH_APP',
              nowIso,
              nowIso,
            ],
          );
        }
      }

      // Soft-reverse any previously active lines removed from the form.
      for (final existing in existingRows) {
        final dto = OrderMaterialDto.fromRow(existing);
        if (touchedUids.contains(dto.id)) continue;
        if (dto.isReversed || dto.isLocked) continue;

        await tx.execute(
          'UPDATE order_materials SET '
          'quantity_input = 0, '
          'quantity_base = 0, '
          "status = 'REVERSED', "
          'modified_at_utc = ? '
          'WHERE id = ?',
          [nowIso, dto.id],
        );
      }
    });
  }

  static String _normalizeEntityType(String raw) {
    final clean = raw.trim().replaceAll('-', '_').toUpperCase();
    if (clean == 'JO' || clean == 'JOBORDER' || clean == 'JOB_ORDERS') {
      return 'JOB_ORDER';
    }
    if (clean == 'SO' || clean == 'SERVICEORDER' || clean == 'SERVICE_ORDERS') {
      return 'SERVICE_ORDER';
    }
    return clean;
  }

  static String _normalizeActionType(String? raw) {
    final clean = (raw ?? 'CONSUMED').trim().toUpperCase();
    if (clean == 'INSTALLED') return 'INSTALLED';
    if (clean == 'PULLED_OUT' || clean == 'PULLEDOUT') return 'PULLED_OUT';
    return 'CONSUMED';
  }

  static String _normalizeUnit(String? raw, String fallback) {
    final clean = raw?.trim().toUpperCase() ?? '';
    return clean.isNotEmpty ? clean : fallback.trim().toUpperCase();
  }

  static String? _cleanSerial(String? sn) {
    final s = sn?.trim() ?? '';
    return s.isEmpty ? null : s;
  }

  static String? _cleanRemarks(String? remarks) {
    final s = remarks?.trim() ?? '';
    if (s.isEmpty) return null;
    return s.length <= 500 ? s : s.substring(0, 500);
  }

  static String _compositeKey(int itemId, String actionType, String? sn) {
    return '$itemId::$actionType::${(sn ?? '').trim().toUpperCase()}';
  }

  static List<int> _cleanPositiveIds(Set<int>? ids) {
    if (ids == null || ids.isEmpty) return const [];
    final out = [
      for (final id in ids)
        if (id > 0) id
    ]..sort();
    return out;
  }

  static String _alnumCompact(String raw) =>
      raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
}
