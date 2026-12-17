import 'dart:convert';

import 'package:intl/intl.dart';

import '../../../core/database/sql_values.dart';

String formatQuantityNumber(double value) {
  final roundedInt = value.roundToDouble();
  if ((value - roundedInt).abs() < 0.0005) {
    return NumberFormat.decimalPattern().format(roundedInt.toInt());
  }
  final formatted = value.toStringAsFixed(2);
  return formatted.replaceFirst(RegExp(r'\.?0+$'), '');
}

class InvCategoryDto {
  final int id;
  final String code;
  final String name;
  final String description;
  final String defaultTrackingMode;
  final String defaultFieldScope;
  final int sortOrder;
  final bool isActive;

  const InvCategoryDto({
    required this.id,
    this.code = '',
    required this.name,
    this.description = '',
    this.defaultTrackingMode = 'CONSUMABLE',
    this.defaultFieldScope = 'BOTH',
    this.sortOrder = 0,
    this.isActive = true,
  });

  factory InvCategoryDto.fromRow(Map<String, Object?> row) => InvCategoryDto(
        id: rowInt(row['id']),
        code: rowText(row['code'])?.trim() ?? '',
        name: rowText(row['name'])?.trim() ?? '',
        description: rowText(row['description'])?.trim() ?? '',
        defaultTrackingMode:
            rowText(row['default_tracking_mode'])?.trim() ?? 'CONSUMABLE',
        defaultFieldScope:
            rowText(row['default_field_scope'])?.trim() ?? 'BOTH',
        sortOrder: rowInt(row['sort_order']),
        isActive: rowBool(row['is_active'], fallback: true),
      );
}

class InvItemDto {
  final int id;
  final String skuCode;
  final String? legacyAppSheetRowId;
  final int categoryId;
  final String? categoryName;
  final String itemName;
  final String itemDescription;
  final String displayName;
  final String trackingMode;
  final String fieldScope;
  final String stockUnit;
  final String consumeUnit;
  final double conversionFactor;
  final double reorderLevelBase;
  final double? maxPerOrderThreshold;
  final int? routerId;
  final String? imageUrl;
  final bool isActive;

  const InvItemDto({
    required this.id,
    this.skuCode = '',
    this.legacyAppSheetRowId,
    required this.categoryId,
    this.categoryName,
    required this.itemName,
    this.itemDescription = '',
    required this.displayName,
    this.trackingMode = 'CONSUMABLE',
    this.fieldScope = 'BOTH',
    this.stockUnit = 'PCS',
    this.consumeUnit = 'PCS',
    this.conversionFactor = 1.0,
    this.reorderLevelBase = 0.0,
    this.maxPerOrderThreshold,
    this.routerId,
    this.imageUrl,
    this.isActive = true,
  });

  String get shortDisplayName =>
      displayName.trim().isNotEmpty ? displayName.trim() : itemName.trim();

  double get conversionSafe => conversionFactor > 0 ? conversionFactor : 1.0;

  bool get hasDualUnit =>
      conversionSafe > 1.0 &&
      stockUnit.trim().toUpperCase() != consumeUnit.trim().toUpperCase();

  double toBaseQuantity(double inputQty, String inputUnit) {
    final cleanUnit = inputUnit.trim().toUpperCase();
    final cleanStock = stockUnit.trim().toUpperCase();
    if (hasDualUnit && cleanUnit == cleanStock) {
      return inputQty * conversionSafe;
    }
    return inputQty;
  }

  String formatBaseQty(double baseQty) {
    final unit = consumeUnit.trim().isNotEmpty ? consumeUnit.trim() : 'PCS';
    final baseText = '${formatQuantityNumber(baseQty)} $unit';
    if (!hasDualUnit) return baseText;
    final stockQty = baseQty / conversionSafe;
    return '$baseText (${formatQuantityNumber(stockQty)} ${stockUnit.trim()})';
  }

  factory InvItemDto.fromRow(Map<String, Object?> row) => InvItemDto(
        id: rowInt(row['id']),
        skuCode: rowText(row['sku_code'])?.trim() ?? '',
        legacyAppSheetRowId: _cleanOptional(row['legacy_appsheet_row_id']),
        categoryId: rowInt(row['category_id']),
        categoryName: _cleanOptional(row['category_name']),
        itemName: rowText(row['item_name'])?.trim() ?? '',
        itemDescription: rowText(row['item_description'])?.trim() ?? '',
        displayName: rowText(row['display_name'])?.trim() ?? '',
        trackingMode: (rowText(row['tracking_mode']) ?? 'CONSUMABLE')
            .trim()
            .toUpperCase(),
        fieldScope:
            (rowText(row['field_scope']) ?? 'BOTH').trim().toUpperCase(),
        stockUnit: (rowText(row['stock_unit']) ?? 'PCS').trim().toUpperCase(),
        consumeUnit:
            (rowText(row['consume_unit']) ?? 'PCS').trim().toUpperCase(),
        conversionFactor: rowDouble(row['conversion_factor']) ?? 1.0,
        reorderLevelBase: rowDouble(row['reorder_level_base']) ?? 0.0,
        maxPerOrderThreshold: rowDouble(row['max_per_order_threshold']),
        routerId: rowIntOrNull(row['router_id']),
        imageUrl: _cleanOptional(row['image_url']),
        isActive: rowBool(row['is_active'], fallback: true),
      );
}

class InvLocationDto {
  final int id;
  final String code;
  final String name;
  final String locationType;
  final int? teamId;
  final bool allowNegativeOnFieldUsage;
  final bool isActive;

  const InvLocationDto({
    required this.id,
    required this.code,
    required this.name,
    required this.locationType,
    this.teamId,
    this.allowNegativeOnFieldUsage = false,
    this.isActive = true,
  });

  factory InvLocationDto.fromRow(Map<String, Object?> row) => InvLocationDto(
        id: rowInt(row['id']),
        code: rowText(row['code'])?.trim() ?? '',
        name: rowText(row['name'])?.trim() ?? '',
        locationType:
            (rowText(row['location_type']) ?? '').trim().toUpperCase(),
        teamId: rowIntOrNull(row['team_id']),
        allowNegativeOnFieldUsage:
            rowBool(row['allow_negative_on_field_usage']),
        isActive: rowBool(row['is_active'], fallback: true),
      );
}

class InvKitDto {
  final int id;
  final String code;
  final String name;
  final String kitType;
  final String description;
  final bool isActive;

  const InvKitDto({
    required this.id,
    required this.code,
    required this.name,
    this.kitType = 'FTTH_INSTALL',
    this.description = '',
    this.isActive = true,
  });

  factory InvKitDto.fromRow(Map<String, Object?> row) => InvKitDto(
        id: rowInt(row['id']),
        code: rowText(row['code'])?.trim() ?? '',
        name: rowText(row['name'])?.trim() ?? '',
        kitType: rowText(row['kit_type'])?.trim() ?? 'FTTH_INSTALL',
        description: rowText(row['description'])?.trim() ?? '',
        isActive: rowBool(row['is_active'], fallback: true),
      );
}

class InvKitItemDto {
  final int id;
  final int kitId;
  final int itemId;
  final double defaultQuantity;
  final String unit;
  final int sortOrder;
  final InvItemDto? item;

  const InvKitItemDto({
    required this.id,
    required this.kitId,
    required this.itemId,
    required this.defaultQuantity,
    this.unit = 'PCS',
    this.sortOrder = 0,
    this.item,
  });

  factory InvKitItemDto.fromJoinedRow(Map<String, Object?> row) {
    final hasItem = row['i_display_name'] != null || row['i_item_name'] != null;
    final item = hasItem
        ? InvItemDto(
            id: rowInt(row['item_id']),
            skuCode: rowText(row['i_sku_code'])?.trim() ?? '',
            legacyAppSheetRowId:
                _cleanOptional(row['i_legacy_appsheet_row_id']),
            categoryId: rowInt(row['i_category_id']),
            categoryName: _cleanOptional(row['i_category_name']),
            itemName: rowText(row['i_item_name'])?.trim() ?? '',
            itemDescription: rowText(row['i_item_description'])?.trim() ?? '',
            displayName: rowText(row['i_display_name'])?.trim() ?? '',
            trackingMode:
                (rowText(row['i_tracking_mode']) ?? 'CONSUMABLE').trim(),
            fieldScope: (rowText(row['i_field_scope']) ?? 'BOTH').trim(),
            stockUnit: (rowText(row['i_stock_unit']) ?? 'PCS').trim(),
            consumeUnit: (rowText(row['i_consume_unit']) ?? 'PCS').trim(),
            conversionFactor: rowDouble(row['i_conversion_factor']) ?? 1.0,
            reorderLevelBase: rowDouble(row['i_reorder_level_base']) ?? 0.0,
            maxPerOrderThreshold: rowDouble(row['i_max_per_order_threshold']),
            routerId: rowIntOrNull(row['i_router_id']),
            imageUrl: _cleanOptional(row['i_image_url']),
            isActive: rowBool(row['i_is_active'], fallback: true),
          )
        : null;

    return InvKitItemDto(
      id: rowInt(row['id']),
      kitId: rowInt(row['kit_id']),
      itemId: rowInt(row['item_id']),
      defaultQuantity: rowDouble(row['default_quantity']) ?? 1.0,
      unit: (rowText(row['unit']) ?? item?.consumeUnit ?? 'PCS').trim(),
      sortOrder: rowInt(row['sort_order']),
      item: item,
    );
  }
}

class TeamStockBalanceDto {
  final String id;
  final int locationId;
  final int teamId;
  final int itemId;
  final double qtyOnHandBase;
  final double qtyReservedBase;
  final double totalStockInBase;
  final String? lastMovementAtUtc;
  final String? modifiedAtUtc;
  final String? itemDisplayName;
  final String? itemName;
  final String? skuCode;
  final String consumeUnit;
  final String stockUnit;
  final double conversionFactor;
  final double reorderLevelBase;
  final String? categoryName;
  final String trackingMode;
  final String fieldScope;

  const TeamStockBalanceDto({
    required this.id,
    required this.locationId,
    required this.teamId,
    required this.itemId,
    required this.qtyOnHandBase,
    this.qtyReservedBase = 0.0,
    this.totalStockInBase = 0.0,
    this.lastMovementAtUtc,
    this.modifiedAtUtc,
    this.itemDisplayName,
    this.itemName,
    this.skuCode,
    this.consumeUnit = 'PCS',
    this.stockUnit = 'PCS',
    this.conversionFactor = 1.0,
    this.reorderLevelBase = 0.0,
    this.categoryName,
    this.trackingMode = 'CONSUMABLE',
    this.fieldScope = 'BOTH',
  });

  String get resolvedName {
    final d = itemDisplayName?.trim() ?? '';
    if (d.isNotEmpty) return d;
    final n = itemName?.trim() ?? '';
    if (n.isNotEmpty) return n;
    return 'Item #$itemId';
  }

  bool get isNegative => qtyOnHandBase < 0;

  bool get isLowStock =>
      !isNegative && reorderLevelBase > 0 && qtyOnHandBase <= reorderLevelBase;

  String get formattedOnHand {
    final baseText = '${formatQuantityNumber(qtyOnHandBase)} $consumeUnit';
    final factor = conversionFactor > 0 ? conversionFactor : 1.0;
    if (factor > 1.0 &&
        stockUnit.trim().toUpperCase() != consumeUnit.trim().toUpperCase()) {
      final stockQty = qtyOnHandBase / factor;
      return '$baseText (${formatQuantityNumber(stockQty)} ${stockUnit.trim()})';
    }
    return baseText;
  }

  factory TeamStockBalanceDto.fromRow(Map<String, Object?> row) =>
      TeamStockBalanceDto(
        id: rowText(row['id']) ?? '',
        locationId: rowInt(row['location_id']),
        teamId: rowInt(row['team_id']),
        itemId: rowInt(row['item_id']),
        qtyOnHandBase: rowDouble(row['qty_on_hand_base']) ?? 0.0,
        qtyReservedBase: rowDouble(row['qty_reserved_base']) ?? 0.0,
        totalStockInBase: rowDouble(row['total_stock_in_base']) ?? 0.0,
        lastMovementAtUtc: _cleanOptional(row['last_movement_at_utc']),
        modifiedAtUtc: _cleanOptional(row['modified_at_utc']),
        itemDisplayName: _cleanOptional(row['i_display_name']),
        itemName: _cleanOptional(row['i_item_name']),
        skuCode: _cleanOptional(row['i_sku_code']),
        consumeUnit:
            (rowText(row['i_consume_unit']) ?? 'PCS').trim().toUpperCase(),
        stockUnit: (rowText(row['i_stock_unit']) ?? 'PCS').trim().toUpperCase(),
        conversionFactor: rowDouble(row['i_conversion_factor']) ?? 1.0,
        reorderLevelBase: rowDouble(row['i_reorder_level_base']) ?? 0.0,
        categoryName: _cleanOptional(row['c_name']),
        trackingMode: (rowText(row['i_tracking_mode']) ?? 'CONSUMABLE').trim(),
        fieldScope: (rowText(row['i_field_scope']) ?? 'BOTH').trim(),
      );
}

class TeamSerializedUnitDto {
  final String id;
  final int itemId;
  final String serialNumber;
  final String? macAddress;
  final String status;
  final int? currentLocationId;
  final int? currentTeamId;
  final String? accountNo;
  final String? lastOrderType;
  final int? lastOrderId;
  final String? issuedAtUtc;
  final String? pulledOutAtUtc;
  final String? notes;
  final String? itemDisplayName;
  final String? skuCode;
  final int? routerId;

  const TeamSerializedUnitDto({
    required this.id,
    required this.itemId,
    required this.serialNumber,
    this.macAddress,
    required this.status,
    this.currentLocationId,
    this.currentTeamId,
    this.accountNo,
    this.lastOrderType,
    this.lastOrderId,
    this.issuedAtUtc,
    this.pulledOutAtUtc,
    this.notes,
    this.itemDisplayName,
    this.skuCode,
    this.routerId,
  });

  String get resolvedModelName {
    final d = itemDisplayName?.trim() ?? '';
    return d.isNotEmpty ? d : 'Modem/ONT #$itemId';
  }

  bool get isIssuedToTeam => status.toUpperCase() == 'ISSUED_TO_TEAM';
  bool get isPulledOutInTransit =>
      status.toUpperCase() == 'PULLED_OUT_IN_TRANSIT';

  factory TeamSerializedUnitDto.fromRow(Map<String, Object?> row) =>
      TeamSerializedUnitDto(
        id: rowText(row['id']) ?? '',
        itemId: rowInt(row['item_id']),
        serialNumber: rowText(row['serial_number'])?.trim() ?? '',
        macAddress: _cleanOptional(row['mac_address']),
        status: (rowText(row['status']) ?? '').trim().toUpperCase(),
        currentLocationId: rowIntOrNull(row['current_location_id']),
        currentTeamId: rowIntOrNull(row['current_team_id']),
        accountNo: _cleanOptional(row['account_no']),
        lastOrderType: _cleanOptional(row['last_order_type']),
        lastOrderId: rowIntOrNull(row['last_order_id']),
        issuedAtUtc: _cleanOptional(row['issued_at_utc']),
        pulledOutAtUtc: _cleanOptional(row['pulled_out_at_utc']),
        notes: _cleanOptional(row['notes']),
        itemDisplayName: _cleanOptional(row['i_display_name']),
        skuCode: _cleanOptional(row['i_sku_code']),
        routerId: rowIntOrNull(row['i_router_id']),
      );
}

class TeamBorrowedLogDto {
  final String id;
  final int itemId;
  final String? assetTagOrSerial;
  final int quantity;
  final int returnedQuantity;
  final int? borrowerTeamId;
  final int? borrowerUserId;
  final String? issuedAtUtc;
  final String? expectedReturnDate;
  final String status;
  final String? remarks;
  final String? itemDisplayName;
  final String? skuCode;
  final String consumeUnit;

  const TeamBorrowedLogDto({
    required this.id,
    required this.itemId,
    this.assetTagOrSerial,
    required this.quantity,
    this.returnedQuantity = 0,
    this.borrowerTeamId,
    this.borrowerUserId,
    this.issuedAtUtc,
    this.expectedReturnDate,
    required this.status,
    this.remarks,
    this.itemDisplayName,
    this.skuCode,
    this.consumeUnit = 'PCS',
  });

  int get remainingQuantity {
    final rem = quantity - returnedQuantity;
    return rem < 0 ? 0 : rem;
  }

  bool get isOverdue {
    if (status.toUpperCase() == 'OVERDUE') return true;
    final exp = expectedReturnDate?.trim();
    if (exp == null || exp.isEmpty) return false;
    final parsed = DateTime.tryParse(exp);
    if (parsed == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dueDay = DateTime(parsed.year, parsed.month, parsed.day);
    return dueDay.isBefore(today) && remainingQuantity > 0;
  }

  String get resolvedItemName {
    final d = itemDisplayName?.trim() ?? '';
    return d.isNotEmpty ? d : 'Tool #$itemId';
  }

  factory TeamBorrowedLogDto.fromRow(Map<String, Object?> row) =>
      TeamBorrowedLogDto(
        id: rowText(row['id']) ?? '',
        itemId: rowInt(row['item_id']),
        assetTagOrSerial: _cleanOptional(row['asset_tag_or_serial']),
        quantity: rowInt(row['quantity']),
        returnedQuantity: rowInt(row['returned_quantity']),
        borrowerTeamId: rowIntOrNull(row['borrower_team_id']),
        borrowerUserId: rowIntOrNull(row['borrower_user_id']),
        issuedAtUtc: _cleanOptional(row['issued_at_utc']),
        expectedReturnDate: _cleanOptional(row['expected_return_date']),
        status: (rowText(row['status']) ?? 'BORROWED').trim().toUpperCase(),
        remarks: _cleanOptional(row['remarks']),
        itemDisplayName: _cleanOptional(row['i_display_name']),
        skuCode: _cleanOptional(row['i_sku_code']),
        consumeUnit:
            (rowText(row['i_consume_unit']) ?? 'PCS').trim().toUpperCase(),
      );
}

class OrderMaterialDto {
  final String id;
  final int? serverId;
  final String entityType;
  final int entityId;
  final int itemId;
  final int? locationId;
  final int? teamId;
  final double quantityBase;
  final double quantityInput;
  final String inputUnit;
  final double? postedQuantityBase;
  final String? serialNumber;
  final String actionType;
  final String status;
  final bool hasVariance;
  final bool isAnomaly;
  final String? anomalyReason;
  final String? remarks;
  final int? recordedByUserId;
  final String? recordedByEmail;
  final String? source;
  final String? recordedAtUtc;
  final String? modifiedAtUtc;
  final String? itemDisplayName;
  final String consumeUnit;

  const OrderMaterialDto({
    required this.id,
    this.serverId,
    required this.entityType,
    required this.entityId,
    required this.itemId,
    this.locationId,
    this.teamId,
    required this.quantityBase,
    required this.quantityInput,
    this.inputUnit = 'PCS',
    this.postedQuantityBase,
    this.serialNumber,
    this.actionType = 'CONSUMED',
    this.status = 'POSTED',
    this.hasVariance = false,
    this.isAnomaly = false,
    this.anomalyReason,
    this.remarks,
    this.recordedByUserId,
    this.recordedByEmail,
    this.source,
    this.recordedAtUtc,
    this.modifiedAtUtc,
    this.itemDisplayName,
    this.consumeUnit = 'PCS',
  });

  bool get isReversed => status.toUpperCase() == 'REVERSED';
  bool get isLocked => status.toUpperCase() == 'LOCKED';

  factory OrderMaterialDto.fromRow(Map<String, Object?> row) =>
      OrderMaterialDto(
        id: rowText(row['id']) ?? '',
        serverId: rowIntOrNull(row['server_id']),
        entityType: (rowText(row['entity_type']) ?? '').trim().toUpperCase(),
        entityId: rowInt(row['entity_id']),
        itemId: rowInt(row['item_id']),
        locationId: rowIntOrNull(row['location_id']),
        teamId: rowIntOrNull(row['team_id']),
        quantityBase: rowDouble(row['quantity_base']) ?? 0.0,
        quantityInput: rowDouble(row['quantity_input']) ?? 0.0,
        inputUnit: (rowText(row['input_unit']) ?? 'PCS').trim().toUpperCase(),
        postedQuantityBase: rowDouble(row['posted_quantity_base']),
        serialNumber: _cleanOptional(row['serial_number']),
        actionType:
            (rowText(row['action_type']) ?? 'CONSUMED').trim().toUpperCase(),
        status: (rowText(row['status']) ?? 'POSTED').trim().toUpperCase(),
        hasVariance: rowBool(row['has_variance']),
        isAnomaly: rowBool(row['is_anomaly']),
        anomalyReason: _cleanOptional(row['anomaly_reason']),
        remarks: _cleanOptional(row['remarks']),
        recordedByUserId: rowIntOrNull(row['recorded_by_user_id']),
        recordedByEmail: _cleanOptional(row['recorded_by_email']),
        source: _cleanOptional(row['source']),
        recordedAtUtc: _cleanOptional(row['recorded_at_utc']),
        modifiedAtUtc: _cleanOptional(row['modified_at_utc']),
        itemDisplayName: _cleanOptional(row['i_display_name']),
        consumeUnit:
            (rowText(row['i_consume_unit']) ?? 'PCS').trim().toUpperCase(),
      );
}

class OrderMaterialDraft {
  final String? usageUid;
  final int itemId;
  final String displayName;
  final double quantityInput;
  final String inputUnit;
  final String? serialNumber;
  final String actionType;
  final String? remarks;

  const OrderMaterialDraft({
    this.usageUid,
    required this.itemId,
    required this.displayName,
    required this.quantityInput,
    this.inputUnit = 'PCS',
    this.serialNumber,
    this.actionType = 'CONSUMED',
    this.remarks,
  });
}

String? _cleanOptional(Object? val) {
  final s = rowText(val)?.trim() ?? '';
  return s.isEmpty ? null : s;
}

List<String> _parseSerialNumbersJson(Object? val) {
  final raw = rowText(val)?.trim() ?? '';
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [
        for (final item in decoded)
          if (item != null && item.toString().trim().isNotEmpty)
            item.toString().trim(),
      ];
    }
  } catch (_) {}
  return const [];
}

class TeamTransferFormItemDto {
  final String id;
  final int transferFormId;
  final String transferUid;
  final int? teamId;
  final int lineNo;
  final int itemId;
  final String itemSkuCode;
  final String itemDisplayName;
  final String uom;
  final double requestedQty;
  final double actualIssuedQty;
  final double actualIssuedBase;
  final List<String> serialNumbers;
  final String? remarks;

  const TeamTransferFormItemDto({
    required this.id,
    required this.transferFormId,
    required this.transferUid,
    this.teamId,
    required this.lineNo,
    required this.itemId,
    this.itemSkuCode = '',
    required this.itemDisplayName,
    this.uom = 'PCS',
    required this.requestedQty,
    required this.actualIssuedQty,
    this.actualIssuedBase = 0,
    this.serialNumbers = const [],
    this.remarks,
  });

  factory TeamTransferFormItemDto.fromRow(Map<String, Object?> row) =>
      TeamTransferFormItemDto(
        id: rowText(row['id']) ?? '',
        transferFormId: rowInt(row['transfer_form_id']),
        transferUid: rowText(row['transfer_uid'])?.trim() ?? '',
        teamId: rowIntOrNull(row['team_id']),
        lineNo: rowInt(row['line_no']),
        itemId: rowInt(row['item_id']),
        itemSkuCode: rowText(row['item_sku_code'])?.trim() ?? '',
        itemDisplayName: rowText(row['item_display_name'])?.trim() ?? '',
        uom: (rowText(row['uom']) ?? 'PCS').trim().toUpperCase(),
        requestedQty: rowDouble(row['requested_qty']) ?? 0.0,
        actualIssuedQty: rowDouble(row['actual_issued_qty']) ?? 0.0,
        actualIssuedBase: rowDouble(row['actual_issued_base']) ?? 0.0,
        serialNumbers: _parseSerialNumbersJson(row['serial_numbers_json']),
        remarks: _cleanOptional(row['remarks']),
      );
}

class TeamTransferFormDto {
  final String id;
  final int? serverId;
  final String referenceNo;
  final String transferType;
  final String status;
  final int fromLocationId;
  final String fromLocationName;
  final int? toLocationId;
  final String? toLocationName;
  final int? teamId;
  final String? teamName;
  final String destinationLabel;
  final String transferDate;
  final String releasedByName;
  final String? releasedAtUtc;
  final int? receivedByUserId;
  final String? receivedByName;
  final bool hasReceivedSignature;
  final String? receivedAtUtc;
  final String? remarks;
  final String? receiptRemarks;
  final String? modifiedAtUtc;
  final List<TeamTransferFormItemDto> items;

  const TeamTransferFormDto({
    required this.id,
    this.serverId,
    required this.referenceNo,
    this.transferType = 'ISSUE_TO_TEAM',
    required this.status,
    this.fromLocationId = 0,
    this.fromLocationName = 'Main Warehouse',
    this.toLocationId,
    this.toLocationName,
    this.teamId,
    this.teamName,
    this.destinationLabel = '',
    this.transferDate = '',
    this.releasedByName = '',
    this.releasedAtUtc,
    this.receivedByUserId,
    this.receivedByName,
    this.hasReceivedSignature = false,
    this.receivedAtUtc,
    this.remarks,
    this.receiptRemarks,
    this.modifiedAtUtc,
    this.items = const [],
  });

  bool get isPendingReceipt => status.toUpperCase() == 'PENDING_RECEIPT';
  bool get isReceived => status.toUpperCase() == 'RECEIVED';
  bool get isReturn => transferType.toUpperCase() == 'RETURN_TO_WAREHOUSE';

  String get routeLabel {
    final dest = destinationLabel.trim().isNotEmpty
        ? destinationLabel.trim()
        : (toLocationName?.trim() ?? '');
    if (dest.isEmpty) return fromLocationName;
    return '$fromLocationName -> $dest';
  }

  String get formattedTransferDate {
    final clean = transferDate.trim();
    if (clean.length >= 10) return clean.substring(0, 10);
    final rel = releasedAtUtc?.trim() ?? '';
    if (rel.length >= 10) return rel.substring(0, 10);
    return '';
  }

  TeamTransferFormDto copyWithItems(List<TeamTransferFormItemDto> lines) =>
      TeamTransferFormDto(
        id: id,
        serverId: serverId,
        referenceNo: referenceNo,
        transferType: transferType,
        status: status,
        fromLocationId: fromLocationId,
        fromLocationName: fromLocationName,
        toLocationId: toLocationId,
        toLocationName: toLocationName,
        teamId: teamId,
        teamName: teamName,
        destinationLabel: destinationLabel,
        transferDate: transferDate,
        releasedByName: releasedByName,
        releasedAtUtc: releasedAtUtc,
        receivedByUserId: receivedByUserId,
        receivedByName: receivedByName,
        hasReceivedSignature: hasReceivedSignature,
        receivedAtUtc: receivedAtUtc,
        remarks: remarks,
        receiptRemarks: receiptRemarks,
        modifiedAtUtc: modifiedAtUtc,
        items: lines,
      );

  factory TeamTransferFormDto.fromRow(
    Map<String, Object?> row, {
    List<TeamTransferFormItemDto> items = const [],
  }) =>
      TeamTransferFormDto(
        id: rowText(row['id']) ?? '',
        serverId: rowIntOrNull(row['server_id']),
        referenceNo: rowText(row['reference_no'])?.trim() ?? '',
        transferType: (rowText(row['transfer_type']) ?? 'ISSUE_TO_TEAM')
            .trim()
            .toUpperCase(),
        status:
            (rowText(row['status']) ?? 'PENDING_RECEIPT').trim().toUpperCase(),
        fromLocationId: rowInt(row['from_location_id']),
        fromLocationName:
            rowText(row['from_location_name'])?.trim() ?? 'Main Warehouse',
        toLocationId: rowIntOrNull(row['to_location_id']),
        toLocationName: _cleanOptional(row['to_location_name']),
        teamId: rowIntOrNull(row['team_id']),
        teamName: _cleanOptional(row['team_name']),
        destinationLabel: rowText(row['destination_label'])?.trim() ?? '',
        transferDate: rowText(row['transfer_date'])?.trim() ?? '',
        releasedByName: rowText(row['released_by_name'])?.trim() ?? '',
        releasedAtUtc: _cleanOptional(row['released_at_utc']),
        receivedByUserId: rowIntOrNull(row['received_by_user_id']),
        receivedByName: _cleanOptional(row['received_by_name']),
        hasReceivedSignature: rowBool(row['has_received_signature']),
        receivedAtUtc: _cleanOptional(row['received_at_utc']),
        remarks: _cleanOptional(row['remarks']),
        receiptRemarks: _cleanOptional(row['receipt_remarks']),
        modifiedAtUtc: _cleanOptional(row['modified_at_utc']),
        items: items,
      );
}
