import 'dart:convert';
import 'package:latlong2/latlong.dart';
import '../../../core/services/photo_storage_service.dart';
import '../../../core/database/sql_values.dart';
// Gene - Nov, 25, 2026: Added shared work timing status helpers for Start/Finish lifecycle and gating.
import '../../../core/widgets/work_timing_bar.dart';

/// Data Transfer Object representing a Field Repair / Trouble Ticket / Service Order.
class ServiceOrderDto {
  final int id;
  final String accountNumber;
  final String fullName;
  final String contactNumber;
  final String emailAddress;
  final String address;
  final String? barangay;
  final String? city;
  final String? provider;
  final String? plan;
  final String? username; // RADIUS PPPoE username
  final String? connectionType;
  final String? routerModemSN;
  final String? lcp;
  final String? nap;
  final String? port;
  final String? vlan;
  final String supportStatus;
  final String
      concern; // e.g. "Pullout", "No Connection", "High Loss", "Relocation"
  final String?
      priorityLevel; // e.g. "Urgent", "High", "Normal", "System Generated"
  final String? visitStatus; // e.g. "In Progress", "Done", "Pending"
  final String? visitBy;
  final String? visitRemarks;
  final String? assignedEmail;
  // Gene - Dec, 13, 2026: store assignedTeamId on ServiceOrderDto from v14 sync rows
  final int? assignedTeamId;
  final DateTime? createdDate;
  final DateTime? dateInstalled;

  // Equipment Swaps & Pullouts
  final String? newRouterModemSN;
  final String? newLCP;
  final String? newNAP;
  final String? newPORT;
  final String? newVLAN;
  final String? routerModel;
  final String? pulloutRouterModel;
  final String? pulloutRouterModelSN;
  final String? pulloutRemarks;

  // Materials & Consumables (1 to 10)
  final Map<String, int> materialsUsed;

  // Proofs & Signatures
  final String? clientSignature;
  final String? image1;
  final String? image2;
  final String? image3;
  // Gene - Dec, 14, 2026: add image4 field for SO Speed Test photo
  final String? image4;
  final String? houseFrontPicture;
  final String? addressCoordinates;
  final double serviceCharge;

  // Gene - Nov, 25, 2026: Added full Service Order repair report fields (crew, repair category, connection remarks, new plan, pullout CPE SN, and audit timestamps).
  final String? visitWith;
  final String? visitWithOthers;
  final String? repairCategory;
  final String? newPLAN;
  final String? pulloutCPESN;
  final String? connectionRemarks;
  // Gene - Nov, 27, 2026: Added _supportRemarks backing field for Server v11 support_remarks column hydration.
  final String? _supportRemarks;
  final DateTime? startTimestamp;
  final DateTime? stopTimestamp;
  final String? modifiedBy;
  final DateTime? modifiedDate;
  final DateTime? techModifiedDate;
  final String? userEmail;

  // Raw JSON
  final String? rawJson;

  final bool isSynced;
  final DateTime? updatedAt;
  // Gene - Dec, 13, 2026: transient v2 clock state overlay (not persisted in service_orders)
  final WorkTimingStatus? clockTimingStatusOverride;
  final DateTime? clockStartedAtUtc;
  final DateTime? clockStoppedAtUtc;
  final int? clockSessionCount;

  /*
  const ServiceOrderDto({
    required this.id,
    required this.accountNumber,
    required this.fullName,
    required this.contactNumber,
    required this.emailAddress,
    required this.address,
    this.barangay,
    this.city,
    this.provider,
    this.plan,
    this.username,
    this.connectionType,
    this.routerModemSN,
    this.lcp,
    this.nap,
    this.port,
    this.vlan,
    this.supportStatus = 'Open',
    this.concern = 'Maintenance Visit',
    this.priorityLevel,
    this.visitStatus,
    this.visitBy,
    this.visitRemarks,
    this.assignedEmail,
    this.assignedTeamId,
    this.createdDate,
    this.dateInstalled,
    this.newRouterModemSN,
    this.newLCP,
    this.newNAP,
    this.newPORT,
    this.newVLAN,
    this.routerModel,
    this.pulloutRouterModel,
    this.pulloutRouterModelSN,
    this.pulloutRemarks,
    this.materialsUsed = const {},
    this.clientSignature,
    this.image1,
    this.image2,
    this.image3,
    // Gene - Dec, 14, 2026: accept image4 in ServiceOrderDto constructor
    this.image4,
    this.houseFrontPicture,
    this.addressCoordinates,
    this.serviceCharge = 0.0,
    this.rawJson,
    this.isSynced = true,
    this.updatedAt,
  });
  */
  const ServiceOrderDto({
    required this.id,
    required this.accountNumber,
    required this.fullName,
    required this.contactNumber,
    required this.emailAddress,
    required this.address,
    this.barangay,
    this.city,
    this.provider,
    this.plan,
    this.username,
    this.connectionType,
    this.routerModemSN,
    this.lcp,
    this.nap,
    this.port,
    this.vlan,
    this.supportStatus = 'Open',
    this.concern = 'Maintenance Visit',
    this.priorityLevel,
    this.visitStatus,
    this.visitBy,
    this.visitWith,
    this.visitWithOthers,
    this.visitRemarks,
    this.assignedEmail,
    this.assignedTeamId,
    this.createdDate,
    this.dateInstalled,
    this.repairCategory,
    this.connectionRemarks,
    // Gene - Nov, 27, 2026: Optional Server v11 supportRemarks backing field.
    String? supportRemarks,
    this.newRouterModemSN,
    this.newLCP,
    this.newNAP,
    this.newPORT,
    this.newVLAN,
    this.newPLAN,
    this.routerModel,
    this.pulloutRouterModel,
    this.pulloutRouterModelSN,
    this.pulloutCPESN,
    this.pulloutRemarks,
    this.startTimestamp,
    this.stopTimestamp,
    this.modifiedBy,
    this.modifiedDate,
    this.techModifiedDate,
    this.userEmail,
    this.materialsUsed = const {},
    this.clientSignature,
    this.image1,
    this.image2,
    this.image3,
    // Gene - Dec, 14, 2026: accept image4 in ServiceOrderDto constructor
    this.image4,
    this.houseFrontPicture,
    this.addressCoordinates,
    this.serviceCharge = 0.0,
    this.rawJson,
    this.isSynced = true,
    this.updatedAt,
    this.clockTimingStatusOverride,
    this.clockStartedAtUtc,
    this.clockStoppedAtUtc,
    this.clockSessionCount,
  }) : _supportRemarks = supportRemarks;

  /*
  ServiceOrderDto copyWith({
    int? id,
    String? accountNumber,
    String? fullName,
    String? contactNumber,
    String? emailAddress,
    String? address,
    String? barangay,
    String? city,
    String? provider,
    String? plan,
    String? username,
    String? connectionType,
    String? routerModemSN,
    String? lcp,
    String? nap,
    String? port,
    String? vlan,
    String? supportStatus,
    String? concern,
    String? priorityLevel,
    String? visitStatus,
    String? visitBy,
    String? visitRemarks,
    String? assignedEmail,
    int? assignedTeamId,
    DateTime? createdDate,
    DateTime? dateInstalled,
    String? newRouterModemSN,
    String? newLCP,
    String? newNAP,
    String? newPORT,
    String? newVLAN,
    String? routerModel,
    String? pulloutRouterModel,
    String? pulloutRouterModelSN,
    String? pulloutRemarks,
    Map<String, int>? materialsUsed,
    String? clientSignature,
    String? image1,
    String? image2,
    String? image3,
    // Gene - Dec, 14, 2026: allow copying image4 on ServiceOrderDto
    String? image4,
    String? houseFrontPicture,
    String? addressCoordinates,
    double? serviceCharge,
    String? rawJson,
    bool? isSynced,
    DateTime? updatedAt,
  }) {
  */
  ServiceOrderDto copyWith({
    int? id,
    String? accountNumber,
    String? fullName,
    String? contactNumber,
    String? emailAddress,
    String? address,
    String? barangay,
    String? city,
    String? provider,
    String? plan,
    String? username,
    String? connectionType,
    String? routerModemSN,
    String? lcp,
    String? nap,
    String? port,
    String? vlan,
    String? supportStatus,
    String? concern,
    String? priorityLevel,
    String? visitStatus,
    String? visitBy,
    String? visitWith,
    String? visitWithOthers,
    String? visitRemarks,
    String? assignedEmail,
    int? assignedTeamId,
    DateTime? createdDate,
    DateTime? dateInstalled,
    String? repairCategory,
    String? connectionRemarks,
    String? supportRemarks,
    String? newRouterModemSN,
    String? newLCP,
    String? newNAP,
    String? newPORT,
    String? newVLAN,
    String? newPLAN,
    String? routerModel,
    String? pulloutRouterModel,
    String? pulloutRouterModelSN,
    String? pulloutCPESN,
    String? pulloutRemarks,
    DateTime? startTimestamp,
    DateTime? stopTimestamp,
    String? modifiedBy,
    DateTime? modifiedDate,
    DateTime? techModifiedDate,
    String? userEmail,
    Map<String, int>? materialsUsed,
    String? clientSignature,
    String? image1,
    String? image2,
    String? image3,
    // Gene - Dec, 14, 2026: allow copying image4 on ServiceOrderDto
    String? image4,
    String? houseFrontPicture,
    String? addressCoordinates,
    double? serviceCharge,
    String? rawJson,
    bool? isSynced,
    DateTime? updatedAt,
    WorkTimingStatus? clockTimingStatusOverride,
    DateTime? clockStartedAtUtc,
    DateTime? clockStoppedAtUtc,
    int? clockSessionCount,
    bool clearClockOverlay = false,
  }) {
    return ServiceOrderDto(
      id: id ?? this.id,
      accountNumber: accountNumber ?? this.accountNumber,
      fullName: fullName ?? this.fullName,
      contactNumber: contactNumber ?? this.contactNumber,
      emailAddress: emailAddress ?? this.emailAddress,
      address: address ?? this.address,
      barangay: barangay ?? this.barangay,
      city: city ?? this.city,
      provider: provider ?? this.provider,
      plan: plan ?? this.plan,
      username: username ?? this.username,
      connectionType: connectionType ?? this.connectionType,
      routerModemSN: routerModemSN ?? this.routerModemSN,
      lcp: lcp ?? this.lcp,
      nap: nap ?? this.nap,
      port: port ?? this.port,
      vlan: vlan ?? this.vlan,
      supportStatus: supportStatus ?? this.supportStatus,
      concern: concern ?? this.concern,
      priorityLevel: priorityLevel ?? this.priorityLevel,
      visitStatus: visitStatus ?? this.visitStatus,
      visitBy: visitBy ?? this.visitBy,
      visitWith: visitWith ?? this.visitWith,
      visitWithOthers: visitWithOthers ?? this.visitWithOthers,
      visitRemarks: visitRemarks ?? this.visitRemarks,
      assignedEmail: assignedEmail ?? this.assignedEmail,
      assignedTeamId: assignedTeamId ?? this.assignedTeamId,
      createdDate: createdDate ?? this.createdDate,
      dateInstalled: dateInstalled ?? this.dateInstalled,
      repairCategory: repairCategory ?? this.repairCategory,
      connectionRemarks: connectionRemarks ?? this.connectionRemarks,
      supportRemarks: supportRemarks ?? _supportRemarks,
      newRouterModemSN: newRouterModemSN ?? this.newRouterModemSN,
      newLCP: newLCP ?? this.newLCP,
      newNAP: newNAP ?? this.newNAP,
      newPORT: newPORT ?? this.newPORT,
      newVLAN: newVLAN ?? this.newVLAN,
      newPLAN: newPLAN ?? this.newPLAN,
      routerModel: routerModel ?? this.routerModel,
      pulloutRouterModel: pulloutRouterModel ?? this.pulloutRouterModel,
      pulloutRouterModelSN: pulloutRouterModelSN ?? this.pulloutRouterModelSN,
      pulloutCPESN: pulloutCPESN ?? this.pulloutCPESN,
      pulloutRemarks: pulloutRemarks ?? this.pulloutRemarks,
      startTimestamp: startTimestamp ?? this.startTimestamp,
      stopTimestamp: stopTimestamp ?? this.stopTimestamp,
      modifiedBy: modifiedBy ?? this.modifiedBy,
      modifiedDate: modifiedDate ?? this.modifiedDate,
      techModifiedDate: techModifiedDate ?? this.techModifiedDate,
      userEmail: userEmail ?? this.userEmail,
      materialsUsed: materialsUsed ?? this.materialsUsed,
      clientSignature: clientSignature ?? this.clientSignature,
      image1: image1 ?? this.image1,
      image2: image2 ?? this.image2,
      image3: image3 ?? this.image3,
      image4: image4 ?? this.image4,
      houseFrontPicture: houseFrontPicture ?? this.houseFrontPicture,
      addressCoordinates: addressCoordinates ?? this.addressCoordinates,
      serviceCharge: serviceCharge ?? this.serviceCharge,
      rawJson: rawJson ?? this.rawJson,
      isSynced: isSynced ?? this.isSynced,
      updatedAt: updatedAt ?? this.updatedAt,
      clockTimingStatusOverride: clearClockOverlay
          ? null
          : (clockTimingStatusOverride ?? this.clockTimingStatusOverride),
      clockStartedAtUtc: clearClockOverlay
          ? null
          : (clockStartedAtUtc ?? this.clockStartedAtUtc),
      clockStoppedAtUtc: clearClockOverlay
          ? null
          : (clockStoppedAtUtc ?? this.clockStoppedAtUtc),
      clockSessionCount: clearClockOverlay
          ? null
          : (clockSessionCount ?? this.clockSessionCount),
    );
  }

  /// Rebuilds a service order from a `service_orders` row.
  factory ServiceOrderDto.fromRow(Map<String, Object?> row) {
    Map<String, int> materials = const {};
    final materialsJson = rowText(row['materials_used_json']);
    if (materialsJson != null && materialsJson.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(materialsJson);
        if (decoded is Map) {
          materials =
              decoded.map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
        }
      } catch (_) {}
    }
    /*
    // Gene - Nov, 27, 2026: Hydrate materials from Server v11 item_name / item_name1..10 columns when materials_used_json is absent.
    if (materials.isEmpty) {
      final colMaterials = <String, int>{};
      void checkRowSlot(String nameKey, String qtyKey,
          [String? altNameKey, String? altQtyKey]) {
        final name = (rowText(row[nameKey]) ??
                (altNameKey != null ? rowText(row[altNameKey]) : null))
            ?.trim();
        final qtyRaw =
            row[qtyKey] ?? (altQtyKey != null ? row[altQtyKey] : null);
        if (name != null && name.isNotEmpty) {
          final qty = qtyRaw is int
              ? qtyRaw
              : int.tryParse(qtyRaw?.toString() ?? '0') ?? 0;
          if (qty > 0) colMaterials[name] = qty;
        }
      }

      checkRowSlot('item_name', 'item_quantity');
      for (int i = 1; i <= 10; i++) {
        checkRowSlot(
          'item_name$i',
          'item_quantity$i',
          'item_name_$i',
          'item_quantity_$i',
        );
      }
      if (colMaterials.isNotEmpty) {
        materials = colMaterials;
      }
    }
    */
    // Gene - Nov, 28, 2026: Hydrate materials strictly from canonical PowerSync v13 columns (item_name/item_quantity + item_name_1..10 / item_quantity_1..10).
    if (materials.isEmpty) {
      final colMaterials = <String, int>{};
      final singleName = rowText(row['item_name'])?.trim();
      final singleQty = rowInt(row['item_quantity']);
      if (singleName != null && singleName.isNotEmpty && singleQty > 0) {
        colMaterials[singleName] = singleQty;
      }
      for (int i = 1; i <= 10; i++) {
        final name = rowText(row['item_name_$i'])?.trim();
        final qtyRaw = row['item_quantity_$i'];
        if (name != null && name.isNotEmpty) {
          final qty = qtyRaw is int
              ? qtyRaw
              : int.tryParse(qtyRaw?.toString() ?? '0') ?? 0;
          if (qty > 0) colMaterials[name] = qty;
        }
      }
      if (colMaterials.isNotEmpty) {
        materials = colMaterials;
      }
    }
    final rawJsonStr = rowText(row['raw_json']);
    Map<String, dynamic>? rawMap;
    if (rawJsonStr != null && rawJsonStr.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJsonStr);
        if (decoded is Map<String, dynamic>) {
          rawMap = decoded;
        }
      } catch (_) {}
    }
    String? rawStr(String key) => rawMap?[key]?.toString().trim();
    DateTime? rawDt(String key) {
      final v = rawMap?[key];
      return v == null ? null : DateTime.tryParse(v.toString());
    }

    return ServiceOrderDto(
      id: rowInt(row['id']),
      accountNumber: rowText(row['account_number']) ?? '',
      fullName: rowText(row['full_name']) ?? '',
      contactNumber: rowText(row['contact_number']) ?? '',
      emailAddress: rowText(row['email_address']) ?? '',
      address: rowText(row['address']) ?? '',
      barangay: rowText(row['barangay']),
      city: rowText(row['city']),
      provider: rowText(row['provider']),
      plan: rowText(row['plan']),
      username: rowText(row['username']),
      connectionType: rowText(row['connection_type']),
      routerModemSN: rowText(row['router_modem_sn']),
      lcp: rowText(row['lcp']),
      nap: rowText(row['nap']),
      port: rowText(row['port']),
      vlan: rowText(row['vlan']),
      supportStatus: rowText(row['support_status']) ?? 'Open',
      concern: rowText(row['concern']) ?? 'Service Call',
      priorityLevel: rowText(row['priority_level']),
      visitStatus: rowText(row['visit_status']),
      visitBy: rowText(row['visit_by']),
      visitWith: rowText(row['visit_with']) ?? rawStr('visitWith'),
      visitWithOthers:
          rowText(row['visit_with_others']) ?? rawStr('visitWithOthers'),
      visitRemarks: rowText(row['visit_remarks']),
      assignedEmail: rowText(row['assigned_email']),
      // Gene - Dec, 13, 2026: read assigned_team_id from service_orders row
      assignedTeamId: rowIntOrNull(row['assigned_team_id']),
      createdDate: rowDate(row['created_date']),
      dateInstalled: rowDate(row['date_installed']),
      repairCategory:
          rowText(row['repair_category']) ?? rawStr('repairCategory'),
      connectionRemarks:
          rowText(row['connection_remarks']) ?? rawStr('connectionRemarks'),
      supportRemarks:
          rowText(row['support_remarks']) ?? rawStr('supportRemarks'),
      newRouterModemSN: rowText(row['new_router_modem_sn']),
      newLCP: rowText(row['new_lcp']),
      newNAP: rowText(row['new_nap']),
      newPORT: rowText(row['new_port']),
      newVLAN: rowText(row['new_vlan']),
      newPLAN: rowText(row['new_plan']) ?? rawStr('newPLAN'),
      routerModel: rowText(row['router_model']),
      pulloutRouterModel: rowText(row['pullout_router_model']),
      pulloutRouterModelSN: rowText(row['pullout_router_model_sn']),
      pulloutCPESN: rowText(row['pullout_cpe_sn']) ?? rawStr('pulloutCPESN'),
      pulloutRemarks: rowText(row['pullout_remarks']),
      // Gene - Nov, 25, 2026: Drop sentinel default DateTime values when hydrating ServiceOrderDto timing from local storage.
      startTimestamp: normalizeTimingTimestamp(
          rowDate(row['start_timestamp']) ?? rawDt('startTimestamp')),
      stopTimestamp: normalizeTimingTimestamp(
          rowDate(row['stop_timestamp']) ?? rawDt('stopTimestamp')),
      modifiedBy: rowText(row['modified_by']) ?? rawStr('modifiedBy'),
      modifiedDate: rowDate(row['modified_date']) ?? rawDt('modifiedDate'),
      techModifiedDate:
          rowDate(row['tech_modified_date']) ?? rawDt('techModifiedDate'),
      userEmail: rowText(row['user_email']) ?? rawStr('userEmail'),
      materialsUsed: materials,
      clientSignature: rowText(row['client_signature']),
      image1: rowText(row['image1']),
      image2: rowText(row['image2']),
      image3: rowText(row['image3']),
      // Gene - Dec, 14, 2026: read image4 from local SQLite row
      image4: rowText(row['image4']),
      houseFrontPicture: rowText(row['house_front_picture']),
      addressCoordinates: rowText(row['address_coordinates']),
      serviceCharge: rowDouble(row['service_charge']) ?? 0.0,
      rawJson: rawJsonStr,
      isSynced: rowBool(row['is_synced'], fallback: true),
      updatedAt: rowDate(row['updated_at']),
    );
  }

  /// The `service_orders` row for this order.
  /*
  Map<String, Object?> toRow({bool synced = true}) => {
        'id': idText(id),
        'account_number': accountNumber,
        'full_name': fullName,
        'contact_number': contactNumber,
        'email_address': emailAddress,
        'address': address,
        'barangay': barangay,
        'city': city,
        'provider': provider,
        'plan': plan,
        'username': username,
        'connection_type': connectionType,
        'router_modem_sn': routerModemSN,
        'lcp': lcp,
        'nap': nap,
        'port': port,
        'vlan': vlan,
        'support_status': supportStatus,
        'concern': concern,
        'priority_level': priorityLevel,
        'visit_status': visitStatus,
        'visit_by': visitBy,
        'visit_with': visitWith,
        'visit_with_others': visitWithOthers,
        'visit_remarks': visitRemarks,
        'assigned_email': assignedEmail,
        'created_date': dateText(createdDate),
        'date_installed': dateText(dateInstalled),
        'repair_category': repairCategory,
        'connection_remarks': connectionRemarks,
        'new_router_modem_sn': newRouterModemSN,
        'new_lcp': newLCP,
        'new_nap': newNAP,
        'new_port': newPORT,
        'new_vlan': newVLAN,
        'new_plan': newPLAN,
        'router_model': routerModel,
        'pullout_router_model': pulloutRouterModel,
        'pullout_router_model_sn': pulloutRouterModelSN,
        'pullout_cpe_sn': pulloutCPESN,
        'pullout_remarks': pulloutRemarks,
        'start_timestamp': dateText(startTimestamp),
        'stop_timestamp': dateText(stopTimestamp),
        'modified_by': modifiedBy,
        'modified_date': dateText(modifiedDate),
        'tech_modified_date': dateText(techModifiedDate),
        'user_email': userEmail,
        'materials_used_json':
            materialsUsed.isNotEmpty ? jsonEncode(materialsUsed) : null,
        'client_signature': clientSignature,
        'image1': image1,
        'image2': image2,
        'image3': image3,
        'house_front_picture': houseFrontPicture,
        'address_coordinates': addressCoordinates,
        'service_charge': serviceCharge,
        'raw_json': rawJson,
        'is_synced': boolInt(synced),
        'updated_at': dateText(updatedAt ?? DateTime.now()),
      };
  */
  /*
  // Gene - Nov, 27, 2026: Emit Server v11 columns (support_remarks, duration, item_name/item_quantity 1..10) in toRow().
  Map<String, Object?> toRow({bool synced = true}) {
    final materialCols = <String, Object?>{
      'item_name': synced ? null : '',
      'item_quantity': synced ? null : '',
    };
    if (materialsUsed.isNotEmpty) {
      int index = 1;
      materialsUsed.forEach((name, qty) {
        if (index <= 10) {
          materialCols['item_name$index'] = name;
          materialCols['item_quantity$index'] = qty.toString();
          index++;
        }
      });
      for (int i = index; i <= 10; i++) {
        materialCols['item_name$i'] = '';
        materialCols['item_quantity$i'] = '';
      }
    } else {
      for (int i = 1; i <= 10; i++) {
        materialCols['item_name$i'] = synced ? null : '';
        materialCols['item_quantity$i'] = synced ? null : '';
      }
    }
  */
  /*
  // Gene - Nov, 28, 2026: Emit canonical v12 material columns item_name_1..10 / item_quantity_1..10 and support omitPhotoColumns when writing disk-backed pending_attachments.
  Map<String, Object?> toRow({
    bool synced = true,
    bool omitPhotoColumns = false,
  }) {
    final materialCols = <String, Object?>{};
    if (materialsUsed.isNotEmpty) {
      int index = 1;
      materialsUsed.forEach((name, qty) {
        if (index <= 10) {
          materialCols['item_name_$index'] = name;
          materialCols['item_quantity_$index'] = qty.toString();
          index++;
        }
      });
      for (int i = index; i <= 10; i++) {
        materialCols['item_name_$i'] = '';
        materialCols['item_quantity_$i'] = '';
      }
    } else {
      for (int i = 1; i <= 10; i++) {
        materialCols['item_name_$i'] = synced ? null : '';
        materialCols['item_quantity_$i'] = synced ? null : '';
      }
    }
  */
  // Gene - Nov, 28, 2026: Emit canonical PowerSync v13 service_orders columns (item_name/item_quantity + INTEGER item_quantity_1..10) and support omitPhotoColumns.
  Map<String, Object?> toRow({
    bool synced = true,
    bool omitPhotoColumns = false,
  }) {
    final materialCols = <String, Object?>{
      'item_name': null,
      'item_quantity': null,
    };
    if (materialsUsed.isNotEmpty) {
      int index = 1;
      materialsUsed.forEach((name, qty) {
        if (index <= 10) {
          materialCols['item_name_$index'] = name;
          materialCols['item_quantity_$index'] = qty;
          index++;
        }
      });
      for (int i = index; i <= 10; i++) {
        materialCols['item_name_$i'] = '';
        materialCols['item_quantity_$i'] = null;
      }
    } else {
      for (int i = 1; i <= 10; i++) {
        materialCols['item_name_$i'] = synced ? null : '';
        materialCols['item_quantity_$i'] = null;
      }
    }

    final durationText = (startTimestamp != null &&
            stopTimestamp != null &&
            stopTimestamp!.isAfter(startTimestamp!))
        ? formatTimingDurationMinutes(startTimestamp!, stopTimestamp!)
        : null;

    return {
      'id': idText(id),
      'account_number': accountNumber,
      'full_name': fullName,
      'contact_number': contactNumber,
      'email_address': emailAddress,
      'address': address,
      'barangay': barangay,
      'city': city,
      'provider': provider,
      'plan': plan,
      'username': username,
      'connection_type': connectionType,
      'router_modem_sn': routerModemSN,
      'lcp': lcp,
      'nap': nap,
      'port': port,
      'vlan': vlan,
      'support_status': supportStatus,
      'support_remarks': supportRemarks,
      'concern': concern,
      'priority_level': priorityLevel,
      'visit_status': visitStatus,
      'visit_by': visitBy,
      'visit_with': visitWith,
      'visit_with_others': visitWithOthers,
      'visit_remarks': visitRemarks,
      'assigned_email': assignedEmail,
      // Gene - Dec, 13, 2026: persist assigned_team_id in local service_orders table
      'assigned_team_id': assignedTeamId,
      'created_date': dateText(createdDate),
      'date_installed': dateText(dateInstalled),
      'repair_category': repairCategory,
      'connection_remarks': connectionRemarks,
      'new_router_modem_sn': newRouterModemSN,
      'new_lcp': newLCP,
      'new_nap': newNAP,
      'new_port': newPORT,
      'new_vlan': newVLAN,
      'new_plan': newPLAN,
      'router_model': routerModel,
      'pullout_router_model': pulloutRouterModel,
      'pullout_router_model_sn': pulloutRouterModelSN,
      'pullout_cpe_sn': pulloutCPESN,
      'pullout_remarks': pulloutRemarks,
      'start_timestamp': dateText(startTimestamp),
      'stop_timestamp': dateText(stopTimestamp),
      'duration': durationText,
      'modified_by': modifiedBy,
      'modified_date': dateText(modifiedDate),
      'tech_modified_date': dateText(techModifiedDate),
      'user_email': userEmail,
      'materials_used_json':
          materialsUsed.isNotEmpty ? jsonEncode(materialsUsed) : null,
      ...materialCols,
      /*
      'client_signature': clientSignature,
      'image1': image1,
      'image2': image2,
      'image3': image3,
      'house_front_picture': houseFrontPicture,
      */
      if (!omitPhotoColumns) 'client_signature': clientSignature,
      if (!omitPhotoColumns) 'image1': image1,
      if (!omitPhotoColumns) 'image2': image2,
      if (!omitPhotoColumns) 'image3': image3,
      // Gene - Dec, 14, 2026: write image4 to local SQLite row
      if (!omitPhotoColumns) 'image4': image4,
      if (!omitPhotoColumns) 'house_front_picture': houseFrontPicture,
      'address_coordinates': addressCoordinates,
      'service_charge': serviceCharge,
      'raw_json': rawJson,
      'is_synced': boolInt(synced),
      'updated_at': dateText(updatedAt ?? DateTime.now()),
    };
  }

  /// Converts fields to API JSON map, resolving local photo file paths
  /// back into Base64 data URLs as required by the backend API.
  Future<Map<String, dynamic>> toApiJsonAsync() async {
    final base = toJson();
    final photoStorage = PhotoStorageService.instance;
    if (clientSignature != null) {
      base['clientSignature'] =
          await photoStorage.resolveToDataUrl(clientSignature);
    }
    if (image1 != null) {
      base['image1'] = await photoStorage.resolveToDataUrl(image1);
    }
    if (image2 != null) {
      base['image2'] = await photoStorage.resolveToDataUrl(image2);
    }
    if (image3 != null) {
      base['image3'] = await photoStorage.resolveToDataUrl(image3);
    }
    // Gene - Dec, 14, 2026: resolve image4 local path to data URL for upload
    if (image4 != null) {
      base['image4'] = await photoStorage.resolveToDataUrl(image4);
    }
    if (houseFrontPicture != null) {
      base['houseFrontPicture'] =
          await photoStorage.resolveToDataUrl(houseFrontPicture);
    }
    return base;
  }

  /// Parse GPS coordinates from addressCoordinates string (e.g. "14.4705, 121.2150")
  LatLng? get latLng {
    if (addressCoordinates != null && addressCoordinates!.trim().isNotEmpty) {
      final parts = addressCoordinates!
          .replaceAll(RegExp(r'[^\d.,\s-]'), '')
          .split(RegExp(r'[,;\s]+'));
      if (parts.length >= 2) {
        final lat = double.tryParse(parts[0]);
        final lng = double.tryParse(parts[1]);
        if (lat != null &&
            lng != null &&
            lat.abs() <= 90 &&
            lng.abs() <= 180 &&
            !(lat == 0 && lng == 0)) {
          return LatLng(lat, lng);
        }
      }
    }
    return null;
  }

  // bool get isDone => (visitStatus ?? '').trim().toLowerCase() == 'done';
  // bool get isUrgent => (priorityLevel ?? '').trim().toLowerCase() == 'urgent';
  // Gene - Oct, 1, 2026: Added isOpen helper to determine whether a service order is active/actionable.
  bool get isDone => (visitStatus ?? '').trim().toLowerCase() == 'done';
  /*
  // Gene - Nov, 28, 2026: Identify Rescheduled service orders consistently for bottom queue grouping and timing-lock checks.
  bool get isRescheduled {
    final visit = (visitStatus ?? '').trim().toLowerCase();
    final support = supportStatus.trim().toLowerCase();
    return visit.startsWith('reschedule') || support.startsWith('reschedule');
  }
  */
  // Gene - Nov, 30, 2026: Align SO Rescheduled/Scheduled/Open/History getters directly with visitStatus (mirroring JobOrderDto) so Scheduled SOs show even when supportStatus is Resolved, while In Progress/Dispatched/Pending admin triage states stay hidden.
  bool get isScheduled =>
      (visitStatus ?? '').trim().toLowerCase() == 'scheduled';
  bool get isRescheduled =>
      (visitStatus ?? '').trim().toLowerCase().startsWith('reschedule');

  bool get isUrgent => (priorityLevel ?? '').trim().toLowerCase() == 'urgent';
  /*
  bool get isOpen =>
      !isDone &&
      supportStatus.trim().toLowerCase() != 'resolved' &&
      supportStatus.trim().toLowerCase() != 'closed';
  */
  // Gene - Nov, 28, 2026: Exclude all terminal PowerSync v13 visit/support statuses so closed/failed/cancelled history rows never stay open or lock Start.
  static const Set<String> _closedVisitStatuses = {
    'done',
    'failed',
    'resolved',
    'completed',
    'cancelled',
    'canceled',
  };
  static const Set<String> _closedSupportStatuses = {
    'resolved',
    'closed',
    'completed',
    'done',
    'cancelled',
    'canceled',
  };

  /*
  bool get isOpen {
    final visit = (visitStatus ?? '').trim().toLowerCase();
    final support = supportStatus.trim().toLowerCase();
    return !_closedVisitStatuses.contains(visit) &&
        !_closedSupportStatuses.contains(support);
  }

  // Gene - Nov, 29, 2026: Add Job Order parity getters (isHistory, isScheduled, canWork, isFailedOrCancelled, historyDate, scheduledDate) and exclude Rescheduled orders from isWorkUnlocked.
  bool get isHistory => !isOpen;
  bool get isScheduled => isOpen && !isRescheduled;
  bool get canWork => isOpen && !isRescheduled;
  */
  // Only strictly Scheduled (non-rescheduled) repair visits appear in active queues.
  bool get isOpen => isScheduled && !isRescheduled;
  bool get isHistory {
    if (isOpen || isRescheduled) return false;
    final visit = (visitStatus ?? '').trim().toLowerCase();
    final support = supportStatus.trim().toLowerCase();
    return _closedVisitStatuses.contains(visit) ||
        _closedSupportStatuses.contains(support);
  }

  bool get canWork => isScheduled;

  bool get isFailedOrCancelled {
    final visit = (visitStatus ?? '').trim().toLowerCase();
    final support = supportStatus.trim().toLowerCase();
    return visit == 'failed' ||
        visit == 'cancelled' ||
        visit == 'canceled' ||
        support == 'cancelled' ||
        support == 'canceled';
  }

  DateTime? get historyDate =>
      modifiedDate ??
      techModifiedDate ??
      stopTimestamp ??
      createdDate ??
      dateInstalled;

  DateTime? get scheduledDate => createdDate ?? modifiedDate ?? updatedAt;

  // Gene - Nov, 25, 2026: Added Start/Finish work timing status getters to gate editing until Start and re-lock on Finish.
  /*
  WorkTimingStatus get workTimingStatus =>
      resolveWorkTimingStatus(startTimestamp, stopTimestamp);
  */
  // Gene - Dec, 13, 2026: prefer v2 work_clock_sessions state when available, falling back to synced timestamps
  WorkTimingStatus get workTimingStatus =>
      clockTimingStatusOverride ??
      resolveWorkTimingStatus(startTimestamp, stopTimestamp);

  DateTime? get effectiveTimingStart => clockStartedAtUtc ?? startTimestamp;
  DateTime? get effectiveTimingEnd => clockStoppedAtUtc ?? stopTimestamp;

  ServiceOrderDto withClockOverlay({
    WorkTimingStatus? statusOverride,
    DateTime? startedAtUtc,
    DateTime? stoppedAtUtc,
    int? sessionCount,
    bool clear = false,
  }) {
    if (clear) {
      if (clockTimingStatusOverride == null &&
          clockStartedAtUtc == null &&
          clockStoppedAtUtc == null &&
          clockSessionCount == null) {
        return this;
      }
      return copyWith(clearClockOverlay: true);
    }
    if (clockTimingStatusOverride == statusOverride &&
        clockStartedAtUtc == startedAtUtc &&
        clockStoppedAtUtc == stoppedAtUtc &&
        clockSessionCount == sessionCount) {
      return this;
    }
    return ServiceOrderDto(
      id: id,
      accountNumber: accountNumber,
      fullName: fullName,
      contactNumber: contactNumber,
      emailAddress: emailAddress,
      address: address,
      barangay: barangay,
      city: city,
      provider: provider,
      plan: plan,
      username: username,
      connectionType: connectionType,
      routerModemSN: routerModemSN,
      lcp: lcp,
      nap: nap,
      port: port,
      vlan: vlan,
      supportStatus: supportStatus,
      concern: concern,
      priorityLevel: priorityLevel,
      visitStatus: visitStatus,
      visitBy: visitBy,
      visitWith: visitWith,
      visitWithOthers: visitWithOthers,
      visitRemarks: visitRemarks,
      assignedEmail: assignedEmail,
      assignedTeamId: assignedTeamId,
      createdDate: createdDate,
      dateInstalled: dateInstalled,
      repairCategory: repairCategory,
      connectionRemarks: connectionRemarks,
      supportRemarks: _supportRemarks,
      newRouterModemSN: newRouterModemSN,
      newLCP: newLCP,
      newNAP: newNAP,
      newPORT: newPORT,
      newVLAN: newVLAN,
      newPLAN: newPLAN,
      routerModel: routerModel,
      pulloutRouterModel: pulloutRouterModel,
      pulloutRouterModelSN: pulloutRouterModelSN,
      pulloutCPESN: pulloutCPESN,
      pulloutRemarks: pulloutRemarks,
      startTimestamp: startTimestamp,
      stopTimestamp: stopTimestamp,
      modifiedBy: modifiedBy,
      modifiedDate: modifiedDate,
      techModifiedDate: techModifiedDate,
      userEmail: userEmail,
      materialsUsed: materialsUsed,
      clientSignature: clientSignature,
      image1: image1,
      image2: image2,
      image3: image3,
      image4: image4,
      houseFrontPicture: houseFrontPicture,
      addressCoordinates: addressCoordinates,
      serviceCharge: serviceCharge,
      rawJson: rawJson,
      isSynced: isSynced,
      updatedAt: updatedAt,
      clockTimingStatusOverride: statusOverride,
      clockStartedAtUtc: startedAtUtc,
      clockStoppedAtUtc: stoppedAtUtc,
      clockSessionCount: sessionCount,
    );
  }

  bool get isTimingStarted => workTimingStatus != WorkTimingStatus.notStarted;
  bool get isTimingInProgress =>
      workTimingStatus == WorkTimingStatus.inProgress;
  bool get isTimingFinished => workTimingStatus == WorkTimingStatus.finished;
  /*
  bool get isWorkUnlocked => isOpen && isTimingInProgress;
  */
  bool get isWorkUnlocked => canWork && isTimingInProgress;

  bool isAssignedTo(String? email) {
    if (email == null || email.trim().isEmpty) return false;
    final mine = email.trim().toLowerCase();
    final theirs = (assignedEmail ?? '').trim().toLowerCase();
    return mine == theirs;
  }

  // Gene - Nov, 25, 2026: Added hasReportDetails helper to detect whether a service order has repair report entries or media attached.
  bool get hasReportDetails =>
      (visitRemarks?.trim().isNotEmpty ?? false) ||
      (repairCategory?.trim().isNotEmpty ?? false) ||
      (connectionRemarks?.trim().isNotEmpty ?? false) ||
      (newRouterModemSN?.trim().isNotEmpty ?? false) ||
      (newLCP?.trim().isNotEmpty ?? false) ||
      (newNAP?.trim().isNotEmpty ?? false) ||
      (newPORT?.trim().isNotEmpty ?? false) ||
      (newVLAN?.trim().isNotEmpty ?? false) ||
      (newPLAN?.trim().isNotEmpty ?? false) ||
      (pulloutRouterModelSN?.trim().isNotEmpty ?? false) ||
      (pulloutCPESN?.trim().isNotEmpty ?? false) ||
      materialsUsed.isNotEmpty ||
      (clientSignature?.trim().isNotEmpty ?? false) ||
      (image1?.trim().isNotEmpty ?? false) ||
      (image2?.trim().isNotEmpty ?? false) ||
      (image3?.trim().isNotEmpty ?? false) ||
      (image4?.trim().isNotEmpty ?? false) ||
      (houseFrontPicture?.trim().isNotEmpty ?? false);

  /*
  // Gene - Dec, 14, 2026: list required SO completion fields that are still blank
  List<String> missingCompletionFields({
    bool hasServerImage1 = false,
    bool hasServerImage2 = false,
    bool hasServerImage3 = false,
    bool hasServerHouseFront = false,
    bool hasServerSignature = false,
  }) {
    final hasImg1 = hasServerImage1 || (image1?.trim().isNotEmpty ?? false);
    final hasImg2 = hasServerImage2 || (image2?.trim().isNotEmpty ?? false);
    final hasImg3 = hasServerImage3 || (image3?.trim().isNotEmpty ?? false);
    final hasHouse = hasServerHouseFront ||
        (houseFrontPicture?.trim().isNotEmpty ?? false);
    final hasSig =
        hasServerSignature || (clientSignature?.trim().isNotEmpty ?? false);

    return <String>[
      if (repairCategory?.trim().isNotEmpty != true) 'Repair Category',
      if (visitRemarks?.trim().isNotEmpty != true) 'Technician Remarks',
      if (connectionRemarks?.trim().isNotEmpty != true) 'Connection Remarks',
      if (!hasImg1) 'Modem Setup photo',
      if (!hasImg2) 'Drop / NAP photo',
      if (!hasImg3) 'Repair Proof photo',
      if (!hasHouse) 'House Front photo',
      if (!hasSig) 'Subscriber Signature',
    ];
  }
  */
  /*
  // Gene - Dec, 14, 2026: replace Drop / NAP photo requirement with optional Speed Test slot (image2)
  List<String> missingCompletionFields({
    bool hasServerImage1 = false,
    bool hasServerImage2 = false,
    bool hasServerImage3 = false,
    bool hasServerHouseFront = false,
    bool hasServerSignature = false,
  }) {
    final hasImg1 = hasServerImage1 || (image1?.trim().isNotEmpty ?? false);
    final hasImg3 = hasServerImage3 || (image3?.trim().isNotEmpty ?? false);
    final hasHouse = hasServerHouseFront ||
        (houseFrontPicture?.trim().isNotEmpty ?? false);
    final hasSig =
        hasServerSignature || (clientSignature?.trim().isNotEmpty ?? false);

    return <String>[
      if (repairCategory?.trim().isNotEmpty != true) 'Repair Category',
      if (visitRemarks?.trim().isNotEmpty != true) 'Technician Remarks',
      if (connectionRemarks?.trim().isNotEmpty != true) 'Connection Remarks',
      if (!hasImg1) 'Modem Setup photo',
      if (!hasImg3) 'Repair Proof photo',
      if (!hasHouse) 'House Front photo',
      if (!hasSig) 'Subscriber Signature',
    ];
  }
  */
  // Gene - Dec, 18, 2026: detect Pullout from repairCategory (ignoring blank/numeric ID) or concern
  bool get isPulloutOrder {
    final cat = repairCategory?.trim() ?? '';
    final raw = (cat.isNotEmpty && !RegExp(r'^\d{10,}$').hasMatch(cat))
        ? cat
        : concern;
    final clean = raw.trim().toLowerCase();
    return clean.contains('pullout') || clean.contains('pull out');
  }

  // Gene - Dec, 14, 2026: require Before Repair, After Repair, and Modem Setup; keep Speed Test and House Front optional
  // Gene - Dec, 18, 2026: waive Connection Remarks for Pullout service orders
  List<String> missingCompletionFields({
    bool hasServerImage1 = false,
    bool hasServerImage2 = false,
    bool hasServerImage3 = false,
    bool hasServerImage4 = false,
    bool hasServerHouseFront = false,
    bool hasServerSignature = false,
  }) {
    final hasImg1 = hasServerImage1 || (image1?.trim().isNotEmpty ?? false);
    final hasImg2 = hasServerImage2 || (image2?.trim().isNotEmpty ?? false);
    final hasImg3 = hasServerImage3 || (image3?.trim().isNotEmpty ?? false);
    final hasSig =
        hasServerSignature || (clientSignature?.trim().isNotEmpty ?? false);

    return <String>[
      if (repairCategory?.trim().isNotEmpty != true) 'Repair Category',
      if (visitRemarks?.trim().isNotEmpty != true) 'Technician Remarks',
      if (!isPulloutOrder && connectionRemarks?.trim().isNotEmpty != true)
        'Connection Remarks',
      if (!hasImg2) 'Before Repair photo',
      if (!hasImg3) 'After Repair photo',
      if (!hasImg1) 'Modem Setup photo',
      if (!hasSig) 'Subscriber Signature',
    ];
  }

  bool get hasRequiredCompletionFields => missingCompletionFields().isEmpty;

  // Gene - Dec, 14, 2026: resolve RADIUS username from username column or rawJson
  String get radiusUsername {
    final u = username?.trim();
    if (u != null && u.isNotEmpty && u.toLowerCase() != 'switch') {
      return u;
    }
    if (rawJson != null && rawJson!.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJson!);
        if (decoded is Map<String, dynamic>) {
          final rawU = (decoded['username'] ?? decoded['Username'])
              ?.toString()
              .trim();
          if (rawU != null &&
              rawU.isNotEmpty &&
              rawU.toLowerCase() != 'switch') {
            return rawU;
          }
        }
      } catch (_) {}
    }
    return '';
  }

  // Gene - Dec, 14, 2026: resolve optional landmark image from rawJson without duplicating house front
  String? get landmarkImage {
    final raw = rawJson?.trim();
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      const keys = <String>[
        'installationLandmark',
        'installation_landmark',
        'landmarkImage',
        'landmark_image',
        'landmarkPicture',
        'landmark_picture',
        'landmark',
      ];
      final house = houseFrontPicture?.trim();
      for (final key in keys) {
        final v = decoded[key]?.toString().trim();
        if (v == null || v.isEmpty || v == '0') continue;
        if (house != null && v == house) continue;
        return v;
      }
    } catch (_) {}
    return null;
  }

  // Gene - Oct 12, 2026: Added concernRemarks and supportRemarks getters from payload.
  String? get concernRemarks {
    if (rawJson == null) return null;
    try {
      final m = jsonDecode(rawJson!) as Map<String, dynamic>;
      final v = m['concernRemarks'] ?? m['concern_remarks'];
      return v?.toString().trim();
    } catch (_) {
      return null;
    }
  }

  // Gene - Nov, 27, 2026: Prefer hydrated support_remarks column before falling back to rawJson.
  String? get supportRemarks {
    if (_supportRemarks != null && _supportRemarks.trim().isNotEmpty) {
      return _supportRemarks.trim();
    }
    if (rawJson == null) return null;
    try {
      final m = jsonDecode(rawJson!) as Map<String, dynamic>;
      final v = m['supportRemarks'] ?? m['support_remarks'];
      return v?.toString().trim();
    } catch (_) {
      return null;
    }
  }

  factory ServiceOrderDto.fromJson(Map<String, dynamic> json) {
    // Extract materials from slots itemName / itemQuantity and itemName1..10
    final materials = <String, int>{};
    void checkSlot(String nameKey, String qtyKey) {
      final name = json[nameKey]?.toString().trim();
      final qty = json[qtyKey];
      if (name != null && name.isNotEmpty) {
        final parsedQty =
            qty is int ? qty : int.tryParse(qty?.toString() ?? '1') ?? 1;
        materials[name] = parsedQty;
      }
    }

    checkSlot('itemName', 'itemQuantity');
    for (int i = 1; i <= 10; i++) {
      checkSlot('itemName$i', 'itemQuantity$i');
    }

    DateTime? parseDt(dynamic v) =>
        v != null ? DateTime.tryParse(v.toString()) : null;

    return ServiceOrderDto(
      id: json['id'] is int
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      accountNumber: json['accountNumber']?.toString().trim() ?? '',
      fullName: json['fullName']?.toString().trim() ?? 'Subscriber',
      contactNumber: json['contactNumber']?.toString().trim() ?? '',
      emailAddress: json['emailAddress']?.toString().trim() ?? '',
      address: json['address']?.toString().trim() ?? 'No address provided',
      barangay: json['barangay']?.toString().trim(),
      city: json['city']?.toString().trim(),
      provider: json['provider']?.toString().trim(),
      plan: json['plan']?.toString().trim(),
      username: json['username']?.toString().trim(),
      connectionType: json['connectionType']?.toString().trim(),
      routerModemSN: json['routerModemSN']?.toString().trim(),
      lcp: json['lcp']?.toString().trim(),
      nap: json['nap']?.toString().trim(),
      port: json['port']?.toString().trim(),
      vlan: json['vlan']?.toString().trim(),
      supportStatus: json['supportStatus']?.toString().trim() ?? 'Open',
      concern: json['concern']?.toString().trim() ?? 'Service Call',
      priorityLevel: json['priorityLevel']?.toString().trim(),
      visitStatus: json['visitStatus']?.toString().trim(),
      visitBy: json['visitBy']?.toString().trim(),
      visitWith: json['visitWith']?.toString().trim(),
      visitWithOthers: json['visitWithOthers']?.toString().trim(),
      visitRemarks: json['visitRemarks']?.toString().trim(),
      assignedEmail: json['assignedEmail']?.toString().trim(),
      // Gene - Dec, 13, 2026: parse assignedTeamId from API service order JSON
      assignedTeamId:
          rowIntOrNull(json['assignedTeamId'] ?? json['assigned_team_id']),
      createdDate: parseDt(json['createdDate']),
      dateInstalled: parseDt(json['dateInstalled']),
      repairCategory: json['repairCategory']?.toString().trim(),
      connectionRemarks: json['connectionRemarks']?.toString().trim(),
      supportRemarks: (json['supportRemarks'] ?? json['support_remarks'])
          ?.toString()
          .trim(),
      newRouterModemSN: json['newRouterModemSN']?.toString().trim(),
      newLCP: json['newLCP']?.toString().trim(),
      newNAP: json['newNAP']?.toString().trim(),
      newPORT: json['newPORT']?.toString().trim(),
      newVLAN: json['newVLAN']?.toString().trim(),
      newPLAN: json['newPLAN']?.toString().trim(),
      routerModel: json['routerModel']?.toString().trim(),
      pulloutRouterModel: json['pulloutRouterModel']?.toString().trim(),
      pulloutRouterModelSN: json['pulloutRouterModelSN']?.toString().trim(),
      pulloutCPESN: json['pulloutCPESN']?.toString().trim(),
      pulloutRemarks: json['pulloutRemarks']?.toString().trim(),
      // Gene - Nov, 25, 2026: Drop sentinel default DateTime values when hydrating ServiceOrderDto timing from API JSON.
      startTimestamp: normalizeTimingTimestamp(parseDt(json['startTimestamp'])),
      stopTimestamp: normalizeTimingTimestamp(parseDt(json['stopTimestamp'])),
      modifiedBy: json['modifiedBy']?.toString().trim(),
      modifiedDate: parseDt(json['modifiedDate']),
      techModifiedDate: parseDt(json['techModifiedDate']),
      userEmail: json['userEmail']?.toString().trim(),
      materialsUsed: materials,
      clientSignature: json['clientSignature']?.toString(),
      image1: json['image1']?.toString(),
      image2: json['image2']?.toString(),
      image3: json['image3']?.toString(),
      // Gene - Dec, 14, 2026: parse image4 from SO API JSON
      image4: json['image4']?.toString(),
      houseFrontPicture: json['houseFrontPicture']?.toString(),
      addressCoordinates: json['addressCoordinates']?.toString().trim(),
      serviceCharge: json['serviceCharge'] is num
          ? (json['serviceCharge'] as num).toDouble()
          : double.tryParse(json['serviceCharge']?.toString() ?? '0') ?? 0.0,
      rawJson: jsonEncode(json),
    );
  }

  /*
  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'id': id,
      'accountNumber': accountNumber,
      'fullName': fullName,
      'contactNumber': contactNumber,
      'emailAddress': emailAddress,
      'address': address,
      'barangay': barangay,
      'city': city,
      'provider': provider,
      'plan': plan,
      'username': username,
      'connectionType': connectionType,
      'routerModemSN': routerModemSN,
      'lcp': lcp,
      'nap': nap,
      'port': port,
      'vlan': vlan,
      'supportStatus': supportStatus,
      'concern': concern,
      'priorityLevel': priorityLevel,
      'visitStatus': visitStatus,
      'visitBy': visitBy,
      'visitRemarks': visitRemarks,
      'assignedEmail': assignedEmail,
      'newRouterModemSN': newRouterModemSN,
      'newLCP': newLCP,
      'newNAP': newNAP,
      'newPORT': newPORT,
      'newVLAN': newVLAN,
      'routerModel': routerModel,
      'pulloutRouterModel': pulloutRouterModel,
      'pulloutRouterModelSN': pulloutRouterModelSN,
      'pulloutRemarks': pulloutRemarks,
      'clientSignature': clientSignature,
      'image1': image1,
      'image2': image2,
      'image3': image3,
      'image4': image4,
      'houseFrontPicture': houseFrontPicture,
      'addressCoordinates': addressCoordinates,
      'serviceCharge': serviceCharge,
    };

    // Serialize materials into itemName1..10 and itemQuantity1..10
    int index = 1;
    materialsUsed.forEach((name, qty) {
      if (index <= 10) {
        map['itemName$index'] = name;
        map['itemQuantity$index'] = qty;
        index++;
      }
    });

    return map;
  }
  */
  // Gene - Nov, 25, 2026: Preserve unmodeled server fields from rawJson, overlay all repair report fields & timestamps, and clear removed material slots on PUT.
  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    if (rawJson != null && rawJson!.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJson!);
        if (decoded is Map<String, dynamic>) {
          map.addAll(decoded);
        } else if (decoded is Map) {
          decoded.forEach((k, v) => map[k.toString()] = v);
        }
      } catch (_) {}
    }

    map.addAll(<String, dynamic>{
      'id': id,
      'accountNumber': accountNumber,
      'fullName': fullName,
      'contactNumber': contactNumber,
      'emailAddress': emailAddress,
      'address': address,
      'barangay': barangay,
      'city': city,
      'provider': provider,
      'plan': plan,
      'username': username,
      'connectionType': connectionType,
      'routerModemSN': routerModemSN,
      'lcp': lcp,
      'nap': nap,
      'port': port,
      'vlan': vlan,
      'supportStatus': supportStatus,
      'concern': concern,
      'priorityLevel': priorityLevel,
      'visitStatus': visitStatus,
      'visitBy': visitBy,
      'visitWith': visitWith,
      'visitWithOthers': visitWithOthers,
      'visitRemarks': visitRemarks,
      'assignedEmail': assignedEmail,
      if (createdDate != null)
        'createdDate': createdDate!.toUtc().toIso8601String(),
      if (dateInstalled != null)
        'dateInstalled': dateInstalled!.toUtc().toIso8601String(),
      'repairCategory': repairCategory,
      'connectionRemarks': connectionRemarks,
      if (supportRemarks != null) 'supportRemarks': supportRemarks,
      'newRouterModemSN': newRouterModemSN,
      'newLCP': newLCP,
      'newNAP': newNAP,
      'newPORT': newPORT,
      'newVLAN': newVLAN,
      'newPLAN': newPLAN,
      'routerModel': routerModel,
      'pulloutRouterModel': pulloutRouterModel,
      'pulloutRouterModelSN': pulloutRouterModelSN,
      'pulloutCPESN': pulloutCPESN,
      'pulloutRemarks': pulloutRemarks,
      if (startTimestamp != null)
        'startTimestamp': startTimestamp!.toUtc().toIso8601String(),
      if (stopTimestamp != null)
        'stopTimestamp': stopTimestamp!.toUtc().toIso8601String(),
      // Gene - Nov, 26, 2026: Compute numeric whole-minute duration for UpdateServiceOrderRequest when both Start and Stop timestamps are recorded.
      if (startTimestamp != null &&
          stopTimestamp != null &&
          stopTimestamp!.isAfter(startTimestamp!))
        'duration':
            formatTimingDurationMinutes(startTimestamp!, stopTimestamp!),
      'modifiedBy': modifiedBy,
      if (modifiedDate != null)
        'modifiedDate': modifiedDate!.toUtc().toIso8601String(),
      if (techModifiedDate != null)
        'techModifiedDate': techModifiedDate!.toUtc().toIso8601String(),
      'userEmail': userEmail,
      'clientSignature': clientSignature,
      'image1': image1,
      'image2': image2,
      'image3': image3,
      'image4': image4,
      'houseFrontPicture': houseFrontPicture,
      'addressCoordinates': addressCoordinates,
      'serviceCharge': serviceCharge,
    });
    // Gene - Dec, 13, 2026: never emit assignedTeamId from technician Service Order updates
    map.remove('assignedTeamId');
    map.remove('assigned_team_id');

    // Clear previous material slots from rawJson before writing current selections.
    map['itemName'] = null;
    map['itemQuantity'] = null;
    for (int i = 1; i <= 10; i++) {
      map['itemName$i'] = null;
      map['itemQuantity$i'] = null;
    }

    // Serialize materials into itemName1..10 and itemQuantity1..10
    int index = 1;
    materialsUsed.forEach((name, qty) {
      if (index <= 10) {
        map['itemName$index'] = name;
        map['itemQuantity$index'] = qty;
        index++;
      }
    });

    return map;
  }
}
