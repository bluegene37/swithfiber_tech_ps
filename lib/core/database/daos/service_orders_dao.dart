import '../../../features/service_orders/models/service_order_model.dart';
import '../app_database.dart';
import '../sql_values.dart';

/// Reads and writes the `service_orders` table through PowerSync.
class ServiceOrdersDao {
  final AppDatabase _db;

  ServiceOrdersDao(this._db);

  // Gene - Dec, 13, 2026: expose underlying AppDatabase so signals can share workClockSessionsDao
  AppDatabase get database => _db;

  static const String table = 'service_orders';
  static const String _byIdDesc = 'ORDER BY CAST(id AS INTEGER) DESC';

  static List<ServiceOrderDto> _map(Iterable<Map<String, Object?>> rows) =>
      [for (final r in rows) ServiceOrderDto.fromRow(r)];

  /// Watch all cached service orders sorted by ID descending.
  Stream<List<ServiceOrderDto>> watchAllOrders() =>
      _db.watch('SELECT * FROM $table $_byIdDesc').map(_map);

  /// Get all service orders once.
  Future<List<ServiceOrderDto>> getAllOrders() async =>
      _map(await _db.getAll('SELECT * FROM $table $_byIdDesc'));

  /*
  // Gene - Nov, 28, 2026: Paginated local SQLite history query (ORDER BY modified_date DESC LIMIT ? OFFSET ?) for PowerSync v13 on-demand service order history.
  Future<List<ServiceOrderDto>> getHistoryOrdersPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
  }) async {
    final whereParts = <String>[
      "(LOWER(COALESCE(visit_status, '')) IN ('done', 'failed', 'resolved', 'completed', 'cancelled', 'canceled') OR "
          "LOWER(COALESCE(support_status, '')) IN ('resolved', 'closed', 'completed', 'done', 'cancelled', 'canceled'))",
    ];
    final params = <Object?>[];

    final cleanEmail = technicianEmail?.trim().toLowerCase();
    if (cleanEmail != null && cleanEmail.isNotEmpty) {
      whereParts.add(
        "(TRIM(COALESCE(assigned_email, '')) = '' OR LOWER(assigned_email) = ?)",
      );
      params.add(cleanEmail);
    }

    final sql = 'SELECT * FROM $table WHERE ${whereParts.join(' AND ')} '
        'ORDER BY COALESCE(modified_date, date_installed, updated_at) DESC, CAST(id AS INTEGER) DESC '
        'LIMIT ? OFFSET ?';
    params.addAll([limit, offset]);
    return _map(await _db.getAll(sql, params));
  }
  */
  // Gene - Nov, 29, 2026: Extended paginated history SQLite query with optional statusFilter, city, and search parameters matching JobOrdersDao.
  Future<List<ServiceOrderDto>> getHistoryOrdersPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
    String? statusFilter,
    String? city,
    String? search,
  }) async {
    const failedExpr =
        "(LOWER(COALESCE(visit_status, '')) IN ('failed', 'cancelled', 'canceled') OR "
        "LOWER(COALESCE(support_status, '')) IN ('cancelled', 'canceled'))";
    /*
    final whereParts = <String>[
      "(LOWER(COALESCE(visit_status, '')) IN ('done', 'failed', 'resolved', 'completed', 'cancelled', 'canceled') OR "
          "LOWER(COALESCE(support_status, '')) IN ('resolved', 'closed', 'completed', 'done', 'cancelled', 'canceled'))",
    ];
    final params = <Object?>[];

    final cleanEmail = technicianEmail?.trim().toLowerCase();
    if (cleanEmail != null && cleanEmail.isNotEmpty) {
      whereParts.add(
        "(TRIM(COALESCE(assigned_email, '')) = '' OR LOWER(assigned_email) = ?)",
      );
      params.add(cleanEmail);
    }
    */
    // Gene - Nov, 30, 2026: Exclude Scheduled/Rescheduled visits and unassigned rows from SO history queries so live Scheduled SOs (even with Resolved supportStatus) never leak into history.
    final whereParts = <String>[
      "LOWER(TRIM(COALESCE(visit_status, ''))) NOT IN ('scheduled', 'reschedule', 'rescheduled')",
      "(LOWER(COALESCE(visit_status, '')) IN ('done', 'failed', 'resolved', 'completed', 'cancelled', 'canceled') OR "
          "LOWER(COALESCE(support_status, '')) IN ('resolved', 'closed', 'completed', 'done', 'cancelled', 'canceled'))",
    ];
    final params = <Object?>[];

    /*
    final cleanEmail = technicianEmail?.trim().toLowerCase();
    if (cleanEmail != null && cleanEmail.isNotEmpty) {
      whereParts.add("LOWER(TRIM(COALESCE(assigned_email, ''))) = ?");
      params.add(cleanEmail);
    }
    */
    // Gene - Dec, 13, 2026: skip SQL assigned_email filter so v14 team-assigned tickets stay in history

    final cleanStatus = statusFilter?.trim().toLowerCase();
    if (cleanStatus == 'failed') {
      whereParts.add(failedExpr);
    } else if (cleanStatus == 'done') {
      whereParts.add('NOT $failedExpr');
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
        "(LOWER(COALESCE(account_number, '')) LIKE ? OR "
        "LOWER(COALESCE(full_name, '')) LIKE ? OR "
        "LOWER(COALESCE(address, '')) LIKE ? OR "
        "LOWER(COALESCE(barangay, '')) LIKE ? OR "
        "LOWER(COALESCE(city, '')) LIKE ? OR "
        "LOWER(COALESCE(concern, '')) LIKE ? OR "
        "LOWER(COALESCE(id, '')) LIKE ? OR "
        "LOWER('so-' || CASE WHEN length(COALESCE(id, '')) < 4 "
        "THEN substr('0000' || COALESCE(id, ''), -4, 4) ELSE COALESCE(id, '') END) LIKE ?)",
      );
      params.addAll(List<Object?>.filled(8, pattern));
    }

    final sql = 'SELECT * FROM $table WHERE ${whereParts.join(' AND ')} '
        'ORDER BY COALESCE(modified_date, tech_modified_date, stop_timestamp, created_date, date_installed, updated_at) DESC, '
        'CAST(id AS INTEGER) DESC LIMIT ? OFFSET ?';
    params.addAll([limit, offset]);
    return _map(await _db.getAll(sql, params));
  }

  /// Get a single service order by id.
  Future<ServiceOrderDto?> getOrderById(int id) async {
    final row = await _db.getOptional(
      'SELECT * FROM $table WHERE id = ?',
      [idText(id)],
    );
    return row == null ? null : ServiceOrderDto.fromRow(row);
  }

  /// Insert or update a single service order.
  /*
  Future<void> insertOrUpdateOrder(ServiceOrderDto order,
          {bool synced = true}) =>
      insertAllOrders([order], synced: synced);
  */
  // Gene - Nov, 28, 2026: Support omitPhotoColumns & transactional writes when queueing disk-backed pending_attachments.
  Future<void> insertOrUpdateOrder(
    ServiceOrderDto order, {
    bool synced = true,
    bool omitPhotoColumns = false,
  }) =>
      insertAllOrders(
        [order],
        synced: synced,
        omitPhotoColumns: omitPhotoColumns,
      );

  Future<void> insertOrUpdateOrderInTx(
    dynamic tx,
    ServiceOrderDto order, {
    bool synced = true,
    bool omitPhotoColumns = false,
  }) async {
    final row = order.toRow(synced: synced, omitPhotoColumns: omitPhotoColumns);
    final columns = row.keys.toList();
    final sql = insertOrReplaceSql(table, columns);
    await tx.execute(sql, [for (final c in columns) row[c]]);
  }

  /// Batch insert or cache service orders from API.
  Future<void> insertAllOrders(
    List<ServiceOrderDto> orders, {
    bool synced = true,
    bool omitPhotoColumns = false,
  }) async {
    if (orders.isEmpty) return;
    final rows = [
      for (final o in orders)
        o.toRow(synced: synced, omitPhotoColumns: omitPhotoColumns),
    ];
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

  /// Get all unsynced service orders.
  Future<List<ServiceOrderDto>> getUnsyncedOrders() async =>
      _map(await _db.getAll('SELECT * FROM $table WHERE is_synced = 0'));

  /// IDs of rows with local edits not yet synced to the server.
  Future<Set<int>> getUnsyncedIds() async {
    final rows = await _db.getAll('SELECT id FROM $table WHERE is_synced = 0');
    return {for (final r in rows) rowInt(r['id'])};
  }

  /// Count of unsynced items.
  Future<int> countUnsynced() async {
    final row =
        await _db.get('SELECT count(*) AS c FROM $table WHERE is_synced = 0');
    return rowInt(row['c']);
  }

  /// Mark an order as synced.
  Future<void> markAsSynced(int id) => _db.execute(
        'UPDATE $table SET is_synced = 1, updated_at = ? WHERE id = ?',
        [dateText(DateTime.now()), idText(id)],
      );

  /// Delete cached rows that no longer exist on the server, preserving any
  /// row with an unsynced local edit.
  /*
  Future<int> deleteSyncedOrdersNotIn(Set<int> keepIds) async {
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
  // Gene - Oct 3, 2026: Guard deleteSyncedOrdersNotIn against empty keepIds to prevent accidental full cache wipes when remote calls return empty.
  Future<int> deleteSyncedOrdersNotIn(Set<int> keepIds) async {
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
  // Gene - Nov, 13, 2026: Allow pruning all synced service orders when the live API genuinely returns an empty list (e.g. last order deleted/unassigned), while still preserving unsynced local rows (`is_synced = 0`).
  Future<int> deleteSyncedOrdersNotIn(Set<int> keepIds) async {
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

  /// Delete a single service order.
  Future<void> deleteOrder(int id) =>
      _db.execute('DELETE FROM $table WHERE id = ?', [idText(id)]);

  /// Clear all service orders.
  Future<void> clearAllOrders() => _db.execute('DELETE FROM $table');
}
