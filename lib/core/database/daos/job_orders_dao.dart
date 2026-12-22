import 'dart:convert';

import 'package:sqlite_async/sqlite_async.dart' show SqliteWriteContext;

import '../../../features/jobs/models/job_order_model.dart';
import '../app_database.dart';
import '../sql_values.dart';

/// Reads and writes the `job_orders` table through PowerSync.
///
/// Every method takes and returns [JobOrderDto]; the column mapping lives in
/// [JobOrderDto.fromRow] and [JobOrderDto.toRow].
class JobOrdersDao {
  final AppDatabase _db;

  JobOrdersDao(this._db);

  // Gene - Dec, 13, 2026: expose underlying AppDatabase so repositories can share workClockSessionsDao
  AppDatabase get database => _db;

  static const String table = 'job_orders';

  /// Ids are stored as text, so numeric order needs the cast.
  static const String _byIdDesc = 'ORDER BY CAST(id AS INTEGER) DESC';

  static List<JobOrderDto> _map(Iterable<Map<String, Object?>> rows) =>
      [for (final r in rows) JobOrderDto.fromRow(r)];

  /// Watch all cached job orders sorted by ID descending
  Stream<List<JobOrderDto>> watchAllJobs() =>
      _db.watch('SELECT * FROM $table $_byIdDesc').map(_map);

  /// Watch job orders filtered by status
  Stream<List<JobOrderDto>> watchJobsByStatus(String status) {
    if (status.isEmpty) return watchAllJobs();
    return _db.watch(
      'SELECT * FROM $table WHERE status = ? $_byIdDesc',
      parameters: [status.toLowerCase()],
    ).map(_map);
  }

  /// Get all job orders once
  Future<List<JobOrderDto>> getAllJobs() async =>
      _map(await _db.getAll('SELECT * FROM $table $_byIdDesc'));

  // Gene - Nov, 28, 2026: Paginated local SQLite history query (ORDER BY modified_date DESC LIMIT ? OFFSET ?) for PowerSync v13 on-demand history streams.
  Future<List<JobOrderDto>> getHistoryJobsPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
    String? statusFilter,
    String? city,
    String? search,
  }) async {
    final whereParts = <String>[
      "(LOWER(COALESCE(status, '')) IN ('activated', 'completed', 'done', 'failed', 'resolved', 'cancelled', 'canceled') OR "
          "LOWER(COALESCE(onsite_status, '')) IN ('failed', 'cancelled', 'canceled'))",
    ];
    final params = <Object?>[];

    /*
    final cleanEmail = technicianEmail?.trim().toLowerCase();
    if (cleanEmail != null && cleanEmail.isNotEmpty) {
      whereParts.add("LOWER(COALESCE(assigned_email, '')) = ?");
      params.add(cleanEmail);
    }
    */
    // Gene - Dec, 13, 2026: skip SQL assigned_email filter so v14 team-assigned orders remain visible in history

    final cleanStatus = statusFilter?.trim().toLowerCase();
    /*
    if (cleanStatus != null && cleanStatus.isNotEmpty && cleanStatus != 'all') {
      whereParts.add("LOWER(COALESCE(status, '')) = ?");
      params.add(cleanStatus);
    }
    */
    // Gene - Dec, 14, 2026: match failed, cancelled, or failed onsite rows when filtering Failed history
    if (cleanStatus != null && cleanStatus.isNotEmpty && cleanStatus != 'all') {
      if (cleanStatus == 'failed') {
        whereParts.add(
          "(LOWER(COALESCE(status, '')) IN ('failed', 'cancelled', 'canceled') OR "
          "LOWER(COALESCE(onsite_status, '')) IN ('failed', 'cancelled', 'canceled'))",
        );
      } else {
        whereParts.add("LOWER(COALESCE(status, '')) = ?");
        params.add(cleanStatus);
      }
    }

    final cleanCity = city?.trim().toLowerCase();
    if (cleanCity != null && cleanCity.isNotEmpty) {
      whereParts.add("LOWER(COALESCE(city, '')) = ?");
      params.add(cleanCity);
    }

    final cleanSearch = search?.trim().toLowerCase();
    if (cleanSearch != null && cleanSearch.isNotEmpty) {
      final pattern = '%$cleanSearch%';
      whereParts.add(
        "(LOWER(COALESCE(ticket_number, '')) LIKE ? OR "
        "LOWER(COALESCE(customer_name, '')) LIKE ? OR "
        "LOWER(COALESCE(address, '')) LIKE ? OR "
        "LOWER(COALESCE(barangay, '')) LIKE ? OR "
        "LOWER(COALESCE(city, '')) LIKE ?)",
      );
      params.addAll([pattern, pattern, pattern, pattern, pattern]);
    }

    final sql = 'SELECT * FROM $table WHERE ${whereParts.join(' AND ')} '
        'ORDER BY COALESCE(modified_date, date_installed, updated_at) DESC, CAST(id AS INTEGER) DESC '
        'LIMIT ? OFFSET ?';
    params.addAll([limit, offset]);
    return _map(await _db.getAll(sql, params));
  }

  /// Get single job by id
  Future<JobOrderDto?> getJobById(int id) async {
    final row = await _db.getOptional(
      'SELECT * FROM $table WHERE id = ?',
      [idText(id)],
    );
    return row == null ? null : JobOrderDto.fromRow(row);
  }

  /// Insert or update single job.
  ///
  /// [synced] false marks the row as a local edit still waiting for the
  /// server, which a refresh must not overwrite.
  Future<void> insertOrUpdateJob(JobOrderDto job, {bool synced = true}) =>
      insertAllJobs([job], synced: synced);

  /// Batch insert / cache job list from API
  Future<void> insertAllJobs(List<JobOrderDto> jobs,
      {bool synced = true}) async {
    if (jobs.isEmpty) return;
    final rows = [for (final j in jobs) j.toRow(synced: synced)];
    final columns = rows.first.keys.toList();
    final sql = insertOrReplaceSql(table, columns);
    await _db.writeTransaction((tx) async {
      for (var i = 0; i < rows.length; i += 100) {
        final chunk =
            rows.sublist(i, (i + 100 > rows.length) ? rows.length : i + 100);
        await tx.executeBatch(sql, [
          for (final r in chunk) [for (final c in columns) r[c]],
        ]);
      }
    });
  }

  /// Apply [changes] (column -> value) to one row, stamping `updated_at`.
  Future<void> _patch(int id, Map<String, Object?> changes) async {
    final fields = {...changes, 'updated_at': dateText(DateTime.now())};
    final sets = fields.keys.map((k) => '$k = ?').join(', ');
    await _db.execute(
      'UPDATE $table SET $sets WHERE id = ?',
      [...fields.values, idText(id)],
    );
  }

  // Gene - Nov, 28, 2026: Transaction-scoped _patch helper for atomic scalar + pending_attachments writes.
  Future<void> _patchInTx(
    SqliteWriteContext tx,
    int id,
    Map<String, Object?> changes,
  ) async {
    final fields = {...changes, 'updated_at': dateText(DateTime.now())};
    final sets = fields.keys.map((k) => '$k = ?').join(', ');
    await tx.execute(
      'UPDATE $table SET $sets WHERE id = ?',
      [...fields.values, idText(id)],
    );
  }

  /// Update the technician's on-site status, leaving the office-side `status`
  /// column untouched.
  Future<void> updateFieldStatus(
    int id,
    String onsiteStatus, {
    String? modifiedBy,
    bool isSynced = false,
  }) =>
      _patch(id, {
        'onsite_status': onsiteStatus,
        // Gene - Dec, 13, 2026: stamp modified_by when present for technician audit
        if (modifiedBy != null && modifiedBy.trim().isNotEmpty)
          'modified_by': modifiedBy.trim(),
        'is_synced': boolInt(isSynced),
      });

  // Gene - Dec, 8, 2026: allow setting start/end timestamps atomically when rescheduling an active job
  /*
  Future<void> updateStatusWithRemarks(
    int id, {
    required String status,
    required String? statusRemarks,
    DateTime? startTimeStamp,
    DateTime? endTimeStamp,
    String? modifiedBy,
    bool isSynced = false,
  }) =>
      _patch(id, {
        'status': status,
        'status_remarks': statusRemarks,
        if (startTimeStamp != null) 'start_timestamp': dateText(startTimeStamp),
        if (endTimeStamp != null) 'end_timestamp': dateText(endTimeStamp),
        if (modifiedBy != null && modifiedBy.trim().isNotEmpty)
          'modified_by': modifiedBy.trim(),
        'is_synced': boolInt(isSynced),
      });
  */
  // Gene - Dec, 14, 2026: support optional modifiedDate so Failed jobs sort into history
  Future<void> updateStatusWithRemarks(
    int id, {
    required String status,
    required String? statusRemarks,
    String? onsiteRemarks,
    DateTime? startTimeStamp,
    DateTime? endTimeStamp,
    DateTime? modifiedDate,
    String? modifiedBy,
    bool isSynced = false,
  }) =>
      _patch(id, {
        'status': status,
        'status_remarks': statusRemarks,
        if (onsiteRemarks != null) 'onsite_remarks': onsiteRemarks,
        if (startTimeStamp != null) 'start_timestamp': dateText(startTimeStamp),
        if (endTimeStamp != null) 'end_timestamp': dateText(endTimeStamp),
        if (modifiedDate != null) 'modified_date': dateText(modifiedDate),
        if (modifiedBy != null && modifiedBy.trim().isNotEmpty)
          'modified_by': modifiedBy.trim(),
        'is_synced': boolInt(isSynced),
      });

  Future<void> updateJobStatus(
    int id,
    String newStatus, {
    String? modifiedBy,
    bool isSynced = false,
  }) =>
      _patch(id, {
        'status': newStatus,
        if (modifiedBy != null && modifiedBy.trim().isNotEmpty)
          'modified_by': modifiedBy.trim(),
        'is_synced': boolInt(isSynced),
      });

  // Gene - Nov, 25, 2026: Persist Start/Finish work timing timestamps on a job_orders row.
  Future<void> updateJobTiming(
    int id, {
    DateTime? startTimeStamp,
    DateTime? endTimeStamp,
    String? modifiedBy,
    bool? isSynced,
  }) =>
      _patch(id, {
        if (startTimeStamp != null) 'start_timestamp': dateText(startTimeStamp),
        if (endTimeStamp != null) 'end_timestamp': dateText(endTimeStamp),
        if (modifiedBy != null && modifiedBy.trim().isNotEmpty)
          'modified_by': modifiedBy.trim(),
        if (isSynced != null) 'is_synced': boolInt(isSynced),
      });

  // Gene - Nov, 30, 2026: Persist optional start/end work timing timestamps when completing a Job Order so duration is accurate and active timing unlocks cleanly.
  Future<void> completeJob(
    int id, {
    String? assignedEmail,
    String? modifiedBy,
    required DateTime installedAt,
    DateTime? startTimeStamp,
    DateTime? endTimeStamp,
    bool isSynced = false,
  }) =>
      _patch(id, {
        'status': 'Completed',
        'onsite_status': 'Done',
        if (assignedEmail != null) 'assigned_email': assignedEmail,
        if (modifiedBy != null && modifiedBy.trim().isNotEmpty)
          'modified_by': modifiedBy.trim(),
        'date_installed': dateText(installedAt),
        if (startTimeStamp != null) 'start_timestamp': dateText(startTimeStamp),
        if (endTimeStamp != null) 'end_timestamp': dateText(endTimeStamp),
        'is_synced': boolInt(isSynced),
      });

  /// Mark a job Activated: the technician's terminal stage.
  Future<void> activateJob(
    int id, {
    String? assignedEmail,
    String? modifiedBy,
    required DateTime installedAt,
    bool isSynced = false,
  }) =>
      _patch(id, {
        'status': 'Activated',
        'onsite_status': 'Done',
        if (assignedEmail != null) 'assigned_email': assignedEmail,
        if (modifiedBy != null && modifiedBy.trim().isNotEmpty)
          'modified_by': modifiedBy.trim(),
        'date_installed': dateText(installedAt),
        'is_synced': boolInt(isSynced),
      });

  /// Update completion report details locally
  /*
  Future<void> updateJobCompletion({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    Map<String, int>? materialsUsed,
    bool isSynced = false,
    bool omitPhotoColumns = false,
    SqliteWriteContext? tx,
  }) async {
  */
  /*
  // Gene - Oct 13, 2026: Added vlanId parameter to persist VLAN selection on report completion.
  Future<void> updateJobCompletion({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    int? vlanId,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    Map<String, int>? materialsUsed,
    bool isSynced = false,
    bool omitPhotoColumns = false,
    SqliteWriteContext? tx,
  }) async {
  */
/*
  // Gene - Oct 13, 2026: Added planId and planName parameters to updateJobCompletion to persist on-site plan upgrades.
  // Gene - Nov, 28, 2026: Accept editable lcp, port, vlan strings and persist v13 TEXT foreign IDs + paginated history SQLite query.
  Future<void> updateJobCompletion({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    String? lcp,
    String? port,
    String? vlan,
    int? vlanId,
    int? planId,
    String? planName,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    Map<String, int>? materialsUsed,
    bool isSynced = false,
    bool omitPhotoColumns = false,
    SqliteWriteContext? tx,
  }) async {
    String? updatedRawJson;
    if (materialsUsed != null || vlanId != null || planId != null || planName != null) {
      // Gene - Nov, 28, 2026: Read raw_json inside the active transaction when tx != null to prevent sqlite_async LockError.
      final existingRow = tx != null
          ? await tx.getOptional(
              'SELECT raw_json FROM $table WHERE id = ?',
              [idText(id)],
            )
          : await _db.getOptional(
              'SELECT raw_json FROM $table WHERE id = ?',
              [idText(id)],
            );
      Map<String, dynamic> rawMap = {};
      final raw = rowText(existingRow?['raw_json']);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) rawMap = decoded;
        } catch (_) {}
      }
      if (materialsUsed != null) {
        rawMap['materialsUsed'] = materialsUsed;
        int idx = 1;
        materialsUsed.forEach((name, qty) {
          if (idx <= 10) {
            rawMap['itemName$idx'] = name;
            rawMap['itemQuantity$idx'] = qty;
            idx++;
          }
        });
        for (int i = idx; i <= 10; i++) {
          rawMap['itemName$i'] = '';
          rawMap['itemQuantity$i'] = '';
        }
      }
      if (vlanId != null) {
        rawMap['vlanId'] = vlanId;
        rawMap['vlan'] = vlanId.toString();
      }
      if (planId != null) {
        rawMap['planId'] = planId;
        rawMap['PlanId'] = planId;
      }
      if (planName != null) {
        rawMap['plan'] = planName;
        rawMap['planName'] = planName;
      }
      updatedRawJson = jsonEncode(rawMap);
    }
*/
/*
  // Gene - Oct 13, 2026: Added connectionType parameter to updateJobCompletion to persist selected connection type in raw_json.
  // Gene - Nov, 28, 2026: Accept editable lcp, port, vlan strings and persist v13 TEXT foreign IDs + paginated history SQLite query.
  Future<void> updateJobCompletion({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    String? lcp,
    String? port,
    String? vlan,
    int? vlanId,
    int? planId,
    String? planName,
    String? connectionType,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    Map<String, int>? materialsUsed,
    bool isSynced = false,
    bool omitPhotoColumns = false,
    SqliteWriteContext? tx,
  }) async {
    String? updatedRawJson;
    if (materialsUsed != null ||
        vlanId != null ||
        planId != null ||
        planName != null ||
        connectionType != null) {
      // Gene - Nov, 28, 2026: Read raw_json inside the active transaction when tx != null to prevent sqlite_async LockError.
      final existingRow = tx != null
          ? await tx.getOptional(
              'SELECT raw_json FROM $table WHERE id = ?',
              [idText(id)],
            )
          : await _db.getOptional(
              'SELECT raw_json FROM $table WHERE id = ?',
              [idText(id)],
            );
      Map<String, dynamic> rawMap = {};
      final raw = rowText(existingRow?['raw_json']);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) rawMap = decoded;
        } catch (_) {}
      }
      if (materialsUsed != null) {
        rawMap['materialsUsed'] = materialsUsed;
        int idx = 1;
        materialsUsed.forEach((name, qty) {
          if (idx <= 10) {
            rawMap['itemName$idx'] = name;
            rawMap['itemQuantity$idx'] = qty;
            idx++;
          }
        });
        for (int i = idx; i <= 10; i++) {
          rawMap['itemName$i'] = '';
          rawMap['itemQuantity$i'] = '';
        }
      }
      if (vlanId != null) {
        rawMap['vlanId'] = vlanId;
        rawMap['vlan'] = vlanId.toString();
      }
      if (planId != null) {
        rawMap['planId'] = planId;
        rawMap['PlanId'] = planId;
      }
      if (planName != null) {
        rawMap['plan'] = planName;
        rawMap['planName'] = planName;
      }
      if (connectionType != null) {
        rawMap['connectionType'] = connectionType;
        rawMap['connection_type'] = connectionType;
      }
      updatedRawJson = jsonEncode(rawMap);
    }
*/
  // Gene - Oct 13, 2026: Added visitBy and visitWith parameters to updateJobCompletion to persist technician attendance.
  // Gene - Nov, 28, 2026: Accept editable lcp, port, vlan strings and persist v13 TEXT foreign IDs + paginated history SQLite query.
  Future<void> updateJobCompletion({
    required int id,
    String? status,
    required String onsiteStatus,
    required String onsiteRemarks,
    double? opticalPower,
    String? modemRouterSN,
    String? routerModel,
    String? nap,
    String? lcp,
    String? port,
    String? vlan,
    int? vlanId,
    int? planId,
    String? planName,
    String? connectionType,
    String? usageType,
    String? visitBy,
    String? visitWith,
    String? boxReadingImage,
    String? routerReadingImage,
    String? clientSignature,
    String? setupImage,
    String? speedtestImage,
    String? portLabelImage,
    String? signedContractImage,
    String? houseFront,
    String? assignedEmail,
    String? modifiedBy,
    Map<String, int>? materialsUsed,
    bool isSynced = false,
    bool omitPhotoColumns = false,
    SqliteWriteContext? tx,
  }) async {
    String? updatedRawJson;
    if (materialsUsed != null ||
        vlanId != null ||
        planId != null ||
        planName != null ||
        connectionType != null ||
        usageType != null ||
        visitBy != null ||
        visitWith != null ||
        (modifiedBy != null && modifiedBy.trim().isNotEmpty)) {
      // Gene - Nov, 28, 2026: Read raw_json inside the active transaction when tx != null to prevent sqlite_async LockError.
      final existingRow = tx != null
          ? await tx.getOptional(
              'SELECT raw_json FROM $table WHERE id = ?',
              [idText(id)],
            )
          : await _db.getOptional(
              'SELECT raw_json FROM $table WHERE id = ?',
              [idText(id)],
            );
      Map<String, dynamic> rawMap = {};
      final raw = rowText(existingRow?['raw_json']);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) rawMap = decoded;
        } catch (_) {}
      }
      if (materialsUsed != null) {
        rawMap['materialsUsed'] = materialsUsed;
        int idx = 1;
        materialsUsed.forEach((name, qty) {
          if (idx <= 10) {
            rawMap['itemName$idx'] = name;
            rawMap['itemQuantity$idx'] = qty;
            idx++;
          }
        });
        for (int i = idx; i <= 10; i++) {
          rawMap['itemName$i'] = '';
          rawMap['itemQuantity$i'] = '';
        }
      }
      if (vlanId != null) {
        rawMap['vlanId'] = vlanId;
        rawMap['vlan'] = vlanId.toString();
      }
      if (planId != null) {
        rawMap['planId'] = planId;
        rawMap['PlanId'] = planId;
      }
      if (planName != null) {
        rawMap['plan'] = planName;
        rawMap['planName'] = planName;
      }
      if (connectionType != null) {
        rawMap['connectionType'] = connectionType;
        rawMap['connection_type'] = connectionType;
      }
      if (usageType != null && usageType.trim().isNotEmpty) {
        rawMap['usageType'] = usageType.trim();
        rawMap['usage_type'] = usageType.trim();
      }
      if (visitBy != null) {
        rawMap['visitBy'] = visitBy;
        rawMap['visit_by'] = visitBy;
      }
      if (visitWith != null) {
        rawMap['visitWith'] = visitWith;
        rawMap['visit_with'] = visitWith;
      }
      if (modifiedBy != null && modifiedBy.trim().isNotEmpty) {
        rawMap['modifiedBy'] = modifiedBy.trim();
      }
      updatedRawJson = jsonEncode(rawMap);
    }

    /*
    // Gene - Nov, 27, 2026: Also write connection_type, visit_by, visit_with, and item_name1..10 / item_quantity1..10 directly to job_orders columns for PowerSync ps_crud capture.
    final materialFields = <String, Object?>{};
    if (materialsUsed != null) {
      int idx = 1;
      materialsUsed.forEach((name, qty) {
        if (idx <= 10) {
          materialFields['item_name$idx'] = name;
          materialFields['item_quantity$idx'] = qty.toString();
          idx++;
        }
      });
      for (int i = idx; i <= 10; i++) {
        materialFields['item_name$i'] = '';
        materialFields['item_quantity$i'] = '';
      }
    }

    await _patch(id, {
      if (status != null) 'status': status,
      'onsite_status': onsiteStatus,
      if (assignedEmail != null) 'assigned_email': assignedEmail,
      'onsite_remarks': onsiteRemarks,
      'optical_power': opticalPower,
      'modem_router_sn': modemRouterSN,
      'router_model': routerModel,
      if (nap != null) 'nap': nap,
      if (vlanId != null) 'vlan_id': vlanId,
      if (planId != null) 'plan_id': planId,
      if (planName != null) 'plan_name': planName,
      if (connectionType != null) 'connection_type': connectionType,
      if (usageType != null) 'usage_type': usageType,
      if (visitBy != null) 'visit_by': visitBy,
      if (visitWith != null) 'visit_with': visitWith,
      ...materialFields,
      'date_installed': dateText(DateTime.now()),
      'box_reading_image': boxReadingImage,
      'router_reading_image': routerReadingImage,
      'client_signature': clientSignature,
      'setup_image': setupImage,
      'speedtest_image': speedtestImage,
      'port_label_image': portLabelImage,
      'signed_contract_image': signedContractImage,
      'house_front': houseFront,
      if (updatedRawJson != null) 'raw_json': updatedRawJson,
      'is_synced': boolInt(isSynced),
    });
    */
    // Gene - Nov, 28, 2026: Write canonical PowerSync v12 item_name_1..10 / item_quantity_1..10 columns and support omitPhotoColumns & transactional execution (keeping speedtest_image scalar).
    final materialFields = <String, Object?>{};
    if (materialsUsed != null) {
      int idx = 1;
      materialsUsed.forEach((name, qty) {
        if (idx <= 10) {
          materialFields['item_name_$idx'] = name;
          materialFields['item_quantity_$idx'] = qty.toString();
          idx++;
        }
      });
      for (int i = idx; i <= 10; i++) {
        materialFields['item_name_$i'] = '';
        materialFields['item_quantity_$i'] = '';
      }
    }

    final changes = <String, Object?>{
      if (status != null) 'status': status,
      'onsite_status': onsiteStatus,
      if (assignedEmail != null) 'assigned_email': assignedEmail,
      // Gene - Dec, 13, 2026: stamp modified_by on completion report saves
      if (modifiedBy != null && modifiedBy.trim().isNotEmpty)
        'modified_by': modifiedBy.trim(),
      'onsite_remarks': onsiteRemarks,
      'optical_power': opticalPower,
      'modem_router_sn': modemRouterSN,
      'router_model': routerModel,
      if (nap != null) 'nap': nap,
      /*
      if (vlanId != null) 'vlan_id': vlanId,
      if (planId != null) 'plan_id': planId,
      */
      // Gene - Nov, 28, 2026: Store PowerSync v13 TEXT foreign keys and editable lcp/port/vlan columns.
      // Gene - Dec, 2, 2026: write lcp_id and nap_id alongside lcp and nap so gateway sync keeps LCP changes
      if (nap != null) 'nap_id': nap,
      if (lcp != null) 'lcp': lcp,
      if (lcp != null) 'lcp_id': lcp,
      if (port != null) 'port': port,
      if (port != null) 'port_id': port,
      if (vlan != null || vlanId != null) 'vlan': vlan ?? vlanId?.toString(),
      if (vlanId != null) 'vlan_id': vlanId.toString(),
      if (planId != null) 'plan_id': planId.toString(),
      if (planName != null) 'plan_name': planName,
      if (connectionType != null) 'connection_type': connectionType,
      if (usageType != null) 'usage_type': usageType,
      if (visitBy != null) 'visit_by': visitBy,
      if (visitWith != null) 'visit_with': visitWith,
      ...materialFields,
      'date_installed': dateText(DateTime.now()),
      if (!omitPhotoColumns) 'box_reading_image': boxReadingImage,
      if (!omitPhotoColumns) 'router_reading_image': routerReadingImage,
      if (!omitPhotoColumns) 'client_signature': clientSignature,
      if (!omitPhotoColumns) 'setup_image': setupImage,
      /*
      'speedtest_image': speedtestImage,
      */
      // Gene - Dec, 15, 2026: omit speedtest_image from ps_crud when photo columns are queued in pending_attachments
      if (!omitPhotoColumns) 'speedtest_image': speedtestImage,
      if (!omitPhotoColumns) 'port_label_image': portLabelImage,
      if (!omitPhotoColumns) 'signed_contract_image': signedContractImage,
      if (!omitPhotoColumns) 'house_front': houseFront,
      if (updatedRawJson != null) 'raw_json': updatedRawJson,
      'is_synced': boolInt(isSynced),
    };
    if (tx != null) {
      await _patchInTx(tx, id, changes);
    } else {
      await _patch(id, changes);
    }
  }

  /// Get all pending unsynced records
  Future<List<JobOrderDto>> getUnsyncedJobs() async =>
      _map(await _db.getAll('SELECT * FROM $table WHERE is_synced = 0'));

  /// Ids of rows carrying a local edit that has not reached the server.
  Future<Set<int>> getUnsyncedIds() async {
    final rows = await _db.getAll('SELECT id FROM $table WHERE is_synced = 0');
    return {for (final r in rows) rowInt(r['id'])};
  }

  /// Count unsynced items
  Future<int> countUnsynced() async {
    final row =
        await _db.get('SELECT count(*) AS c FROM $table WHERE is_synced = 0');
    return rowInt(row['c']);
  }

  /// Mark job as synced
  Future<void> markAsSynced(int id) => _patch(id, {'is_synced': 1});

  /// Drop cached rows the server no longer returns, keeping any row with a
  /// local edit still waiting to sync so nothing the technician did is lost.
  /*
  Future<int> deleteSyncedJobsNotIn(Set<int> keepIds) async {
    final synced =
        await _db.getAll('SELECT id FROM $table WHERE is_synced = 1');
    final toDelete = [
      for (final r in synced)
        if (!keepIds.contains(rowInt(r['id']))) r['id'],
    ];
    if (toDelete.isEmpty) return 0;
    await _db.writeTransaction((tx) async {
      for (var i = 0; i < toDelete.length; i += 200) {
        final chunk = toDelete.sublist(
            i, (i + 200 > toDelete.length) ? toDelete.length : i + 200);
        await tx.execute(
          'DELETE FROM $table WHERE id IN (${placeholders(chunk.length)})',
          chunk,
        );
      }
    });
    return toDelete.length;
  }
  */
  /*
  // Gene - Oct 3, 2026: Guard deleteSyncedJobsNotIn against empty keepIds to prevent accidental full cache wipes when remote calls return empty.
  Future<int> deleteSyncedJobsNotIn(Set<int> keepIds) async {
    if (keepIds.isEmpty) return 0;
    final synced =
        await _db.getAll('SELECT id FROM $table WHERE is_synced = 1');
    final toDelete = [
      for (final r in synced)
        if (!keepIds.contains(rowInt(r['id']))) r['id'],
    ];
    if (toDelete.isEmpty) return 0;
    await _db.writeTransaction((tx) async {
      for (var i = 0; i < toDelete.length; i += 200) {
        final chunk = toDelete.sublist(
            i, (i + 200 > toDelete.length) ? toDelete.length : i + 200);
        await tx.execute(
          'DELETE FROM $table WHERE id IN (${placeholders(chunk.length)})',
          chunk,
        );
      }
    });
    return toDelete.length;
  }
  */
  // Gene - Nov, 13, 2026: Allow pruning all synced jobs when the live API genuinely returns an empty list (e.g. last assigned job deleted/unassigned), while still preserving unsynced local rows (`is_synced = 0`).
  Future<int> deleteSyncedJobsNotIn(Set<int> keepIds) async {
    final synced =
        await _db.getAll('SELECT id FROM $table WHERE is_synced = 1');
    final toDelete = [
      for (final r in synced)
        if (!keepIds.contains(rowInt(r['id']))) r['id'],
    ];
    if (toDelete.isEmpty) return 0;
    await _db.writeTransaction((tx) async {
      for (var i = 0; i < toDelete.length; i += 200) {
        final chunk = toDelete.sublist(
            i, (i + 200 > toDelete.length) ? toDelete.length : i + 200);
        await tx.execute(
          'DELETE FROM $table WHERE id IN (${placeholders(chunk.length)})',
          chunk,
        );
      }
    });
    return toDelete.length;
  }

  /// Delete a job
  Future<void> deleteJob(int id) =>
      _db.execute('DELETE FROM $table WHERE id = ?', [idText(id)]);

  /// Clear table (e.g. on full resync or logout)
  Future<void> clearAllJobs() => _db.execute('DELETE FROM $table');

  /// Delete test/sample demo jobs (IDs 101 to 106)
  Future<int> deleteSampleJobs() async {
    const where = 'CAST(id AS INTEGER) BETWEEN 101 AND 106';
    final row = await _db.get('SELECT count(*) AS c FROM $table WHERE $where');
    final count = rowInt(row['c']);
    if (count > 0) await _db.execute('DELETE FROM $table WHERE $where');
    return count;
  }
}
