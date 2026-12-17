import 'package:powersync/powersync.dart';

import '../constants/app_constants.dart';

/// PowerSync client schema for Switch Fiber Tech.
///
/// PowerSync's SQLite database is the app's only local store. When
/// `POWERSYNC_ENDPOINT` is configured, [activePowerSyncSchema] returns
/// [powerSyncReplicatedSchema] where `job_orders`, `service_orders`, and
/// `lcp_nap_locations` sync directly from the self-hosted PowerSync service
/// and enqueue outbound edits in `ps_crud`. When unconfigured, it uses
/// [powerSyncSchema] (`localOnly`) with REST sync workers.
///
/// Conventions: PowerSync manages `id` as TEXT, so the API's integer ids are
/// stored as their decimal string. Dates are ISO-8601 text, booleans are
/// 0/1 integers, and `raw_json` keeps the untouched API record when present.
/*
const Schema powerSyncSchema = Schema([
  jobOrdersTable,
  serviceOrdersTable,
  lcpNapLocationsTable,
  syncErrorLogsTable,
]);
*/
/*
// Gene - Nov, 26, 2026: Added workTimingHistoryTable to store every Start/Finish/Stop session per user ID and date.
const Schema powerSyncSchema = Schema([
  jobOrdersTable,
  serviceOrdersTable,
  lcpNapLocationsTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
]);
*/
// Gene - Nov, 28, 2026: Upgraded PowerSync schema to v12: canonical item_name_1..10/item_quantity_1..10, new local indexes, 11 cached localOnly lookup tables, and localOnly operational tables (pending_attachments, sync_conflicts, local_id_map).
/*
// Gene - Nov, 27, 2026: Added Server v11 columns and exported both local-only powerSyncSchema and replicated powerSyncReplicatedSchema via activePowerSyncSchema().
const List<Column> _jobOrdersColumns = [
...
  Column.text('item_name1'),
  Column.text('item_quantity1'),
  Column.text('item_name2'),
  Column.text('item_quantity2'),
  Column.text('item_name3'),
  Column.text('item_quantity3'),
  Column.text('item_name4'),
  Column.text('item_quantity4'),
  Column.text('item_name5'),
  Column.text('item_quantity5'),
  Column.text('item_name6'),
  Column.text('item_quantity6'),
  Column.text('item_name7'),
  Column.text('item_quantity7'),
  Column.text('item_name8'),
  Column.text('item_quantity8'),
  Column.text('item_name9'),
  Column.text('item_quantity9'),
  Column.text('item_name10'),
  Column.text('item_quantity10'),
  // Client metadata columns (null on server-replicated rows):
  Column.text('raw_json'),
  Column.integer('is_synced'),
  Column.text('updated_at'),
];

const List<Index> _jobOrdersIndexes = [
  Index('job_status_idx', [IndexedColumn('status')]),
  Index('job_assigned_email_idx', [IndexedColumn('assigned_email')]),
  Index('job_is_synced_idx', [IndexedColumn('is_synced')]),
];
*/
const List<Column> _jobOrdersColumns = [
  Column.text('ticket_number'),
  Column.text('customer_name'),
  Column.text('contact_number'),
  Column.text('address'),
  Column.text('barangay'),
  Column.text('city'),
  Column.text('plan_name'),
  /*
  Column.integer('plan_id'),
  */
  // Gene - Nov, 28, 2026: PowerSync v13 stores job_orders plan_id, lcp_id, nap_id, vlan_id, port_id, application_id, and item_quantity_1..10 as Column.text matching MSSQL nvarchar.
  Column.text('plan_id'),
  Column.text('subscriber_email'),
  Column.text('second_contact_number'),
  Column.text('status'),
  Column.text('onsite_status'),
  Column.text('onsite_remarks'),
  Column.text('status_remarks'),
  Column.real('optical_power'),
  Column.text('modem_router_sn'),
  Column.text('router_model'),
  /*
  Column.integer('lcp_id'),
  Column.integer('nap_id'),
  Column.text('nap'),
  Column.text('port_id'),
  Column.integer('vlan_id'),
  */
  Column.text('lcp_id'),
  Column.text('nap_id'),
  Column.text('nap'),
  Column.text('port_id'),
  Column.text('vlan_id'),
  Column.text('date_installed'),
  Column.text('box_reading_image'),
  Column.text('router_reading_image'),
  Column.text('client_signature'),
  Column.text('setup_image'),
  Column.text('speedtest_image'),
  Column.text('port_label_image'),
  Column.text('signed_contract_image'),
  Column.text('house_front'),
  Column.text('assigned_email'),
  Column.text('start_timestamp'),
  Column.text('end_timestamp'),
  Column.text('modified_date'),
  Column.text('address_coordinates'),
  Column.text('installation_landmark'),
  Column.text('usage_type'),
  Column.text('renter'),
  Column.text('duration'),
  Column.text('applicant_email'),
  Column.text('username'),
  Column.text('connection_type'),
  Column.text('visit_by'),
  Column.text('visit_with'),
  Column.text('visit_with_other'),
  Column.text('remarks'),
  Column.text('jo_remarks'),
  Column.text('application_id'),
  Column.text('lcp'),
  Column.text('port'),
  Column.text('vlan'),
  Column.text('provider'),
  Column.text('region'),
  Column.text('location'),
  Column.text('modified_by'),
  Column.text('item_name_1'),
  Column.text('item_quantity_1'),
  Column.text('item_name_2'),
  Column.text('item_quantity_2'),
  Column.text('item_name_3'),
  Column.text('item_quantity_3'),
  Column.text('item_name_4'),
  Column.text('item_quantity_4'),
  Column.text('item_name_5'),
  Column.text('item_quantity_5'),
  Column.text('item_name_6'),
  Column.text('item_quantity_6'),
  Column.text('item_name_7'),
  Column.text('item_quantity_7'),
  Column.text('item_name_8'),
  Column.text('item_quantity_8'),
  Column.text('item_name_9'),
  Column.text('item_quantity_9'),
  Column.text('item_name_10'),
  Column.text('item_quantity_10'),
  // Gene - Dec, 13, 2026: add team assignment FK column for v14
  Column.integer('assigned_team_id'),
  // Client metadata columns (null on server-replicated rows):
  Column.text('raw_json'),
  Column.integer('is_synced'),
  Column.text('updated_at'),
];

const List<Index> _jobOrdersIndexes = [
  Index('job_status_idx', [IndexedColumn('status')]),
  Index('job_onsite_status_idx', [IndexedColumn('onsite_status')]),
  Index('job_modified_date_idx', [IndexedColumn('modified_date')]),
  Index('job_assigned_email_idx', [IndexedColumn('assigned_email')]),
  // Gene - Dec, 13, 2026: index assigned_team_id for team lookups on job_orders
  Index('idx_jo_assigned_team_id', [IndexedColumn('assigned_team_id')]),
  Index('job_is_synced_idx', [IndexedColumn('is_synced')]),
];

const List<Column> _serviceOrdersColumns = [
  Column.text('account_number'),
  Column.text('full_name'),
  Column.text('contact_number'),
  Column.text('email_address'),
  Column.text('address'),
  Column.text('barangay'),
  Column.text('city'),
  Column.text('provider'),
  Column.text('plan'),
  Column.text('username'),
  Column.text('connection_type'),
  Column.text('router_modem_sn'),
  Column.text('lcp'),
  Column.text('nap'),
  Column.text('port'),
  Column.text('vlan'),
  Column.text('support_status'),
  Column.text('concern'),
  Column.text('priority_level'),
  Column.text('visit_status'),
  Column.text('visit_by'),
  Column.text('visit_with'),
  Column.text('visit_with_others'),
  Column.text('visit_remarks'),
  Column.text('assigned_email'),
  Column.text('created_date'),
  Column.text('date_installed'),
  Column.text('repair_category'),
  Column.text('connection_remarks'),
  Column.text('new_router_modem_sn'),
  Column.text('new_lcp'),
  Column.text('new_nap'),
  Column.text('new_port'),
  Column.text('new_vlan'),
  Column.text('new_plan'),
  Column.text('router_model'),
  Column.text('pullout_router_model'),
  Column.text('pullout_router_model_sn'),
  Column.text('pullout_cpe_sn'),
  Column.text('pullout_remarks'),
  Column.text('start_timestamp'),
  Column.text('stop_timestamp'),
  Column.text('modified_by'),
  Column.text('modified_date'),
  Column.text('tech_modified_date'),
  Column.text('user_email'),
  Column.text('materials_used_json'),
  Column.text('client_signature'),
  Column.text('image1'),
  Column.text('image2'),
  Column.text('image3'),
  // Gene - Dec, 14, 2026: add image4 column for SO Speed Test photo
  Column.text('image4'),
  Column.text('house_front_picture'),
  Column.text('address_coordinates'),
  Column.real('service_charge'),
/*
  // Server v11 replicated columns beyond the original local schema:
  Column.text('support_remarks'),
  Column.text('assigned_by'),
  Column.text('assigned_date'),
  Column.text('requested_by'),
  Column.text('duration'),
  Column.text('item_name'),
  Column.text('item_quantity'),
  Column.text('item_name1'),
  Column.text('item_quantity1'),
  Column.text('item_name2'),
  Column.text('item_quantity2'),
  Column.text('item_name3'),
  Column.text('item_quantity3'),
  Column.text('item_name4'),
  Column.text('item_quantity4'),
  Column.text('item_name5'),
  Column.text('item_quantity5'),
  Column.text('item_name6'),
  Column.text('item_quantity6'),
  Column.text('item_name7'),
  Column.text('item_quantity7'),
  Column.text('item_name8'),
  Column.text('item_quantity8'),
  Column.text('item_name9'),
  Column.text('item_quantity9'),
  Column.text('item_name10'),
  Column.text('item_quantity10'),
  // Client metadata columns (null on server-replicated rows):
  Column.text('raw_json'),
  Column.integer('is_synced'),
  Column.text('updated_at'),
];

const List<Index> _serviceOrdersIndexes = [
  Index('so_support_status_idx', [IndexedColumn('support_status')]),
  Index('so_assigned_email_idx', [IndexedColumn('assigned_email')]),
  Index('so_is_synced_idx', [IndexedColumn('is_synced')]),
];
*/
  // Gene - Nov, 28, 2026: Canonical v13 service_orders columns (item_name/item_quantity + item_name_1..10 / INTEGER item_quantity_1..10, visit_status & support_status indexes).
  Column.text('support_remarks'),
  Column.text('assigned_by'),
  Column.text('assigned_date'),
  Column.text('requested_by'),
  Column.text('duration'),
  Column.text('item_name'),
  Column.integer('item_quantity'),
  Column.text('item_name_1'),
  /*
  Column.text('item_quantity_1'),
  */
  Column.integer('item_quantity_1'),
  Column.text('item_name_2'),
  Column.integer('item_quantity_2'),
  Column.text('item_name_3'),
  Column.integer('item_quantity_3'),
  Column.text('item_name_4'),
  Column.integer('item_quantity_4'),
  Column.text('item_name_5'),
  Column.integer('item_quantity_5'),
  Column.text('item_name_6'),
  Column.integer('item_quantity_6'),
  Column.text('item_name_7'),
  Column.integer('item_quantity_7'),
  Column.text('item_name_8'),
  Column.integer('item_quantity_8'),
  Column.text('item_name_9'),
  Column.integer('item_quantity_9'),
  Column.text('item_name_10'),
  Column.integer('item_quantity_10'),
  // Gene - Dec, 13, 2026: add team assignment FK column for v14
  Column.integer('assigned_team_id'),
  // Client metadata columns (null on server-replicated rows):
  Column.text('raw_json'),
  Column.integer('is_synced'),
  Column.text('updated_at'),
];

const List<Index> _serviceOrdersIndexes = [
  Index('so_visit_status_idx', [IndexedColumn('visit_status')]),
  Index('so_support_status_idx', [IndexedColumn('support_status')]),
  Index('so_assigned_email_idx', [IndexedColumn('assigned_email')]),
  // Gene - Dec, 13, 2026: index assigned_team_id for team lookups on service_orders
  Index('idx_so_assigned_team_id', [IndexedColumn('assigned_team_id')]),
  Index('so_is_synced_idx', [IndexedColumn('is_synced')]),
];

const List<Column> _lcpNapColumns = [
  Column.text('lcp'),
  Column.text('nap'),
  Column.text('lcp_nap'),
  Column.integer('port_total'),
  Column.text('coordinates'),
  Column.text('street'),
  Column.text('barangay'),
  Column.text('city'),
  Column.text('region'),
  Column.text('image'),
  Column.text('image2'),
  Column.text('reading_image'),
  Column.text('modified_by'),
  Column.text('user_email'),
  Column.text('modified_date'),
  Column.integer('is_synced'),
  Column.text('updated_at'),
];

const List<Index> _lcpNapIndexes = [
  Index('lcp_idx', [IndexedColumn('lcp')]),
  Index('nap_idx', [IndexedColumn('nap')]),
  Index('lcp_nap_is_synced_idx', [IndexedColumn('is_synced')]),
];

/*
/// Local-only PowerSync schema used when `POWERSYNC_ENDPOINT` is unconfigured.
const Schema powerSyncSchema = Schema([
  jobOrdersTable,
  serviceOrdersTable,
  lcpNapLocationsTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
]);

/// Replicated PowerSync schema used when connected to the self-hosted PowerSync service.
const Schema powerSyncReplicatedSchema = Schema([
  jobOrdersReplicatedTable,
  serviceOrdersReplicatedTable,
  lcpNapLocationsReplicatedTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
]);
*/
/*
// Gene - Nov, 28, 2026: PowerSync v12 schemas include the 11 cached lookup tables and 3 local-only operational tables in both local-only and replicated modes.
const Schema powerSyncSchema = Schema([
  jobOrdersTable,
  serviceOrdersTable,
  lcpNapLocationsTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
]);

const Schema powerSyncReplicatedSchema = Schema([
  jobOrdersReplicatedTable,
  serviceOrdersReplicatedTable,
  lcpNapLocationsReplicatedTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
]);
*/
/*
// Gene - Dec, 11, 2026: include local-only app_preferences table in both local-only and replicated schemas
const Schema powerSyncSchema = Schema([
  jobOrdersTable,
  serviceOrdersTable,
  lcpNapLocationsTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
  appPreferencesTable,
]);

const Schema powerSyncReplicatedSchema = Schema([
  jobOrdersReplicatedTable,
  serviceOrdersReplicatedTable,
  lcpNapLocationsReplicatedTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
  appPreferencesTable,
]);
*/
/*
// Gene - Dec, 13, 2026: add teams, team_members, work_assignments, and local-only users lookup table for v14
const Schema powerSyncSchema = Schema([
  jobOrdersTable,
  serviceOrdersTable,
  lcpNapLocationsTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
  appPreferencesTable,
  teamsTable,
  teamMembersTable,
  workAssignmentsTable,
  usersTable,
]);

const Schema powerSyncReplicatedSchema = Schema([
  jobOrdersReplicatedTable,
  serviceOrdersReplicatedTable,
  lcpNapLocationsReplicatedTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
  appPreferencesTable,
  teamsReplicatedTable,
  teamMembersReplicatedTable,
  workAssignmentsReplicatedTable,
  usersTable,
]);
*/
// Gene - Dec, 13, 2026: add local-only used_ports table for offline port occupancy checks
/*
const Schema powerSyncSchema = Schema([
  jobOrdersTable,
  serviceOrdersTable,
  lcpNapLocationsTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
  appPreferencesTable,
  teamsTable,
  teamMembersTable,
  workAssignmentsTable,
  usersTable,
  usedPortsTable,
]);

const Schema powerSyncReplicatedSchema = Schema([
  jobOrdersReplicatedTable,
  serviceOrdersReplicatedTable,
  lcpNapLocationsReplicatedTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
  appPreferencesTable,
  teamsReplicatedTable,
  teamMembersReplicatedTable,
  workAssignmentsReplicatedTable,
  usersTable,
  usedPortsTable,
]);
*/
// Gene - Dec, 17, 2026: PowerSync v17 adds team_transfer_forms and team_transfer_form_items synced MTF tables
const Schema powerSyncSchema = Schema([
  jobOrdersTable,
  serviceOrdersTable,
  lcpNapLocationsTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
  appPreferencesTable,
  teamsTable,
  teamMembersTable,
  workAssignmentsTable,
  usersTable,
  usedPortsTable,
  workClockSessionsLocalTable,
  teamStockBalancesLocalTable,
  teamSerializedUnitsLocalTable,
  teamBorrowedLogsLocalTable,
  orderMaterialsLocalTable,
  invCategoriesTable,
  invItemsTable,
  invLocationsTable,
  invKitsTable,
  invKitItemsTable,
  teamTransferFormsLocalTable,
  teamTransferFormItemsLocalTable,
]);

const Schema powerSyncReplicatedSchema = Schema([
  jobOrdersReplicatedTable,
  serviceOrdersReplicatedTable,
  lcpNapLocationsReplicatedTable,
  syncErrorLogsTable,
  workTimingHistoryTable,
  inventoryItemsTable,
  inventoryCategoriesTable,
  inventoryLogsTable,
  plansTable,
  lcpTable,
  napTable,
  vlansTable,
  lcpNapTable,
  portsTable,
  lcpNapPortsTable,
  routersTable,
  pendingAttachmentsTable,
  syncConflictsTable,
  localIdMapTable,
  appPreferencesTable,
  teamsReplicatedTable,
  teamMembersReplicatedTable,
  workAssignmentsReplicatedTable,
  usersTable,
  usedPortsTable,
  workClockSessionsTable,
  teamStockBalancesTable,
  teamSerializedUnitsTable,
  teamBorrowedLogsTable,
  orderMaterialsTable,
  invCategoriesTable,
  invItemsTable,
  invLocationsTable,
  invKitsTable,
  invKitItemsTable,
  teamTransferFormsTable,
  teamTransferFormItemsTable,
]);

/// Returns [powerSyncReplicatedSchema] when PowerSync cloud sync is active,
/// or [powerSyncSchema] (`localOnly`) otherwise.
Schema activePowerSyncSchema({bool? replicated}) =>
    (replicated ?? AppConstants.isPowerSyncConfigured)
        ? powerSyncReplicatedSchema
        : powerSyncSchema;

/// Installations: Scheduled, Rescheduled, Activated, Completed (local-only table).
const Table jobOrdersTable = Table.localOnly(
  'job_orders',
  _jobOrdersColumns,
  indexes: _jobOrdersIndexes,
);

/// Installations: Scheduled, Rescheduled, Activated, Completed (replicated table).
const Table jobOrdersReplicatedTable = Table(
  'job_orders',
  _jobOrdersColumns,
  indexes: _jobOrdersIndexes,
);

/// Repairs, relocations, swaps and pullouts (local-only table).
const Table serviceOrdersTable = Table.localOnly(
  'service_orders',
  _serviceOrdersColumns,
  indexes: _serviceOrdersIndexes,
);

/// Repairs, relocations, swaps and pullouts (replicated table).
const Table serviceOrdersReplicatedTable = Table(
  'service_orders',
  _serviceOrdersColumns,
  indexes: _serviceOrdersIndexes,
);

/// Plant records: LCP cabinets and NAP distribution boxes (local-only table).
const Table lcpNapLocationsTable = Table.localOnly(
  'lcp_nap_locations',
  _lcpNapColumns,
  indexes: _lcpNapIndexes,
);

/// Plant records: LCP cabinets and NAP distribution boxes (replicated table).
const Table lcpNapLocationsReplicatedTable = Table(
  'lcp_nap_locations',
  _lcpNapColumns,
  indexes: _lcpNapIndexes,
);

/// Every push the server refused, kept on the phone that hit it. Never
/// leaves the device, so it stays local-only whatever the other tables do.
const Table syncErrorLogsTable = Table.localOnly('sync_error_logs', [
  /// Insertion order. Several failures in one sync pass share a timestamp,
  /// so trimming and ordering go by this instead.
  Column.integer('seq'),
  Column.text('entity_type'),
  Column.integer('entity_id'),
  Column.text('reference'),
  Column.text('operation'),
  Column.integer('status_code'),
  Column.text('message'),
  Column.integer('payload_bytes'),
  Column.text('occurred_at'),
  Column.integer('resolved'),
  Column.text('request_method'),
  Column.text('request_url'),
  Column.text('request_body'),
  Column.text('response_body'),
], indexes: [
  Index('sync_error_seq_idx', [IndexedColumn('seq')]),
  Index('sync_error_resolved_idx', [IndexedColumn('resolved')]),
]);

// Gene - Nov, 26, 2026: Local-only table recording every technician Start and Finish/Stop session indexed by user_id and work_date.
const Table workTimingHistoryTable = Table.localOnly('work_timing_history', [
  Column.text('order_type'),
  Column.integer('order_id'),
  Column.text('order_reference'),
  Column.text('customer_name'),
  Column.text('user_id'),
  Column.text('user_name'),
  Column.text('work_date'),
  Column.text('start_time'),
  Column.text('end_time'),
  Column.integer('duration_minutes'),
  Column.integer('is_synced'),
  Column.text('created_at'),
], indexes: [
  Index('wth_user_date_idx',
      [IndexedColumn('user_id'), IndexedColumn('work_date')]),
  Index('wth_order_idx',
      [IndexedColumn('order_type'), IndexedColumn('order_id')]),
]);

// Gene - Nov, 28, 2026: 11 Local-Only Lookup Tables populated via GET /api/sync/lookups.
const Table inventoryItemsTable = Table.localOnly('inventory_items', [
  Column.text('item_id'),
  Column.text('name'),
  Column.text('description'),
  Column.text('category'),
  Column.text('supplier'),
  Column.integer('quantity'),
  Column.text('image'),
  Column.text('user_email'),
  Column.text('modified_by'),
  Column.text('modified_date'),
]);

const Table inventoryCategoriesTable = Table.localOnly('inventory_categories', [
  Column.text('name'),
  Column.text('description'),
  Column.text('modified_by'),
  Column.text('modified_date'),
]);

const Table inventoryLogsTable = Table.localOnly('inventory_logs', [
  Column.text('item_id'),
  Column.integer('quantity'),
  Column.text('requested_by'),
  Column.text('requested_with'),
  Column.text('status'),
  Column.text('remarks'),
  Column.text('created_date'),
]);

const Table plansTable = Table.localOnly('plans', [
  Column.text('name'),
  Column.text('description'),
  Column.real('amount'),
  Column.integer('discount_id'),
  Column.text('created_by'),
  Column.text('created_date'),
  Column.text('modified_by'),
  Column.text('modified_date'),
]);

const List<Column> _namedLookupColumns = [
  Column.text('name'),
  Column.text('description'),
  Column.text('created_by'),
  Column.text('created_date'),
  Column.text('modified_by'),
  Column.text('modified_date'),
];

const Table lcpTable = Table.localOnly('lcp', _namedLookupColumns);
const Table napTable = Table.localOnly('nap', _namedLookupColumns);
const Table vlansTable = Table.localOnly('vlans', _namedLookupColumns);
const Table lcpNapTable = Table.localOnly('lcpnap', _namedLookupColumns);

/*
const List<Column> _portLookupColumns = [
  Column.text('name'),
  Column.text('description'),
  Column.integer('created_by_user_id'),
  Column.text('created_date'),
  Column.integer('modified_by_user_id'),
  Column.text('modified_date'),
];
*/
// Gene - Nov, 28, 2026: Store ports/lcpnap_ports user IDs as text per PowerSync v13 lookup contract.
const List<Column> _portLookupColumns = [
  Column.text('name'),
  Column.text('description'),
  Column.text('created_by_user_id'),
  Column.text('created_date'),
  Column.text('modified_by_user_id'),
  Column.text('modified_date'),
];

const Table portsTable = Table.localOnly('ports', _portLookupColumns);
const Table lcpNapPortsTable =
    Table.localOnly('lcpnap_ports', _portLookupColumns);

const Table routersTable = Table.localOnly('routers', [
  Column.text('name'),
  Column.text('description'),
  Column.text('brand'),
  Column.text('model'),
  Column.text('created_by'),
  Column.text('created_date'),
  Column.text('modified_by'),
  Column.text('modified_date'),
]);

// Gene - Nov, 28, 2026: 3 Local-Only Operational Tables for disk-backed multipart photos, non-blocking 409 conflicts, and offline UUID -> server ID mapping.
const Table pendingAttachmentsTable = Table.localOnly(
  'pending_attachments',
  [
    Column.text('entity_type'),
    Column.text('entity_id'),
    Column.text('slot_name'),
    Column.text('file_path'),
    Column.integer('delete_flag'),
    Column.text('status'),
    Column.text('created_at'),
    Column.text('updated_at'),
  ],
  indexes: [
    Index('pending_att_entity_idx', [
      IndexedColumn('entity_type'),
      IndexedColumn('entity_id'),
      IndexedColumn('status'),
    ]),
  ],
);

const Table syncConflictsTable = Table.localOnly(
  'sync_conflicts',
  [
    Column.text('entity_type'),
    Column.text('entity_id'),
    Column.text('reason'),
    Column.integer('status_code'),
    Column.text('message'),
    Column.text('server_snapshot'),
    Column.text('local_payload'),
    Column.integer('resolved'),
    Column.text('created_at'),
  ],
  indexes: [
    Index('sync_conflicts_resolved_idx', [
      IndexedColumn('resolved'),
      IndexedColumn('created_at'),
    ]),
  ],
);

const Table localIdMapTable = Table.localOnly(
  'local_id_map',
  [
    Column.text('entity_type'),
    Column.text('local_id'),
    Column.text('server_id'),
    Column.text('created_at'),
  ],
  indexes: [
    Index('local_id_map_lookup_idx', [
      IndexedColumn('entity_type'),
      IndexedColumn('local_id'),
    ]),
  ],
);

// Gene - Dec, 11, 2026: local-only key/value table for device settings like staging vs live mode
const Table appPreferencesTable = Table.localOnly(
  'app_preferences',
  [
    Column.text('value'),
    Column.text('updated_at'),
  ],
);

// Gene - Dec, 13, 2026: v14 teams, team_members, work_assignments synced CDC tables plus local-only users lookup table
const List<Column> _teamsColumns = [
  Column.text('code'),
  Column.text('name'),
  Column.text('team_type'),
  Column.text('description'),
  Column.text('email'),
  Column.integer('leader_user_id'),
  Column.text('color'),
  Column.integer('is_active'),
  Column.text('created_by'),
  Column.text('created_date'),
  Column.text('modified_by'),
  Column.text('modified_date'),
];

const List<Index> _teamsIndexes = [
  Index('idx_teams_code', [IndexedColumn('code')]),
  Index('idx_teams_active', [IndexedColumn('is_active')]),
];

const Table teamsTable = Table.localOnly(
  'teams',
  _teamsColumns,
  indexes: _teamsIndexes,
);

const Table teamsReplicatedTable = Table(
  'teams',
  _teamsColumns,
  indexes: _teamsIndexes,
);

const List<Column> _teamMembersColumns = [
  Column.integer('team_id'),
  Column.integer('user_id'),
  Column.text('role_in_team'),
  Column.integer('is_active'),
  Column.text('joined_date'),
];

const List<Index> _teamMembersIndexes = [
  Index('idx_tm_team', [IndexedColumn('team_id')]),
  Index('idx_tm_user', [IndexedColumn('user_id')]),
];

const Table teamMembersTable = Table.localOnly(
  'team_members',
  _teamMembersColumns,
  indexes: _teamMembersIndexes,
);

const Table teamMembersReplicatedTable = Table(
  'team_members',
  _teamMembersColumns,
  indexes: _teamMembersIndexes,
);

const List<Column> _workAssignmentsColumns = [
  Column.text('entity_type'),
  Column.integer('entity_id'),
  Column.text('assignee_type'),
  Column.integer('user_id'),
  Column.integer('team_id'),
  Column.integer('is_primary'),
  Column.integer('is_active'),
  Column.text('assigned_by'),
  Column.text('assigned_at_utc'),
];

const List<Index> _workAssignmentsIndexes = [
  Index('idx_wa_entity',
      [IndexedColumn('entity_type'), IndexedColumn('entity_id')]),
  Index('idx_wa_team', [IndexedColumn('team_id')]),
  Index('idx_wa_user', [IndexedColumn('user_id')]),
];

const Table workAssignmentsTable = Table.localOnly(
  'work_assignments',
  _workAssignmentsColumns,
  indexes: _workAssignmentsIndexes,
);

const Table workAssignmentsReplicatedTable = Table(
  'work_assignments',
  _workAssignmentsColumns,
  indexes: _workAssignmentsIndexes,
);

const Table usersTable = Table.localOnly('users', [
  Column.text('first_name'),
  Column.text('last_name'),
  Column.text('full_name'),
  Column.text('username'),
  Column.text('email'),
  Column.integer('access_level_id'),
  Column.integer('active'),
]);

// Gene - Dec, 13, 2026: local-only used_ports table synced from GET /api/sync/lookups (no PII)
const Table usedPortsTable = Table.localOnly(
  'used_ports',
  [
    Column.text('lcp'),
    Column.text('nap'),
    Column.text('port'),
    Column.text('lcp_nap'),
    Column.text('lcp_nap_port'),
    Column.text('billing_status'),
    Column.text('billing_status_code'),
  ],
  indexes: [
    Index('idx_used_ports_lcp_nap_port', [
      IndexedColumn('lcp'),
      IndexedColumn('nap'),
      IndexedColumn('port'),
    ]),
    Index('idx_used_ports_combo', [IndexedColumn('lcp_nap_port')]),
  ],
);

// Gene - Dec, 13, 2026: PowerSync v15 work_clock_sessions columns and indexes (UUID primary key id auto-added)
const List<Column> _workClockSessionsColumns = [
  Column.integer('server_id'),
  Column.text('entity_type'),
  Column.integer('entity_id'),
  Column.integer('user_id'),
  Column.text('status'),
  Column.text('started_at_utc'),
  Column.text('stopped_at_utc'),
  Column.integer('duration_seconds'),
  Column.text('start_notes'),
  Column.text('stop_notes'),
  Column.text('pause_reason'),
  Column.text('source'),
  Column.text('created_at_utc'),
  Column.text('modified_at_utc'),
];

const List<Index> _workClockSessionsIndexes = [
  Index('idx_wcs_entity', [
    IndexedColumn('entity_type'),
    IndexedColumn('entity_id'),
    IndexedColumn('started_at_utc'),
  ]),
  Index('idx_wcs_user_status', [
    IndexedColumn('user_id'),
    IndexedColumn('status'),
    IndexedColumn('started_at_utc'),
  ]),
];

const Table workClockSessionsLocalTable = Table.localOnly(
  'work_clock_sessions',
  _workClockSessionsColumns,
  indexes: _workClockSessionsIndexes,
);

const Table workClockSessionsTable = Table(
  'work_clock_sessions',
  _workClockSessionsColumns,
  indexes: _workClockSessionsIndexes,
);

// Gene - Dec, 17, 2026: PowerSync v16 synced field inventory & order material tables
const List<Column> _teamStockBalancesColumns = [
  Column.integer('location_id'),
  Column.integer('team_id'),
  Column.integer('item_id'),
  Column.real('qty_on_hand_base'),
  Column.real('qty_reserved_base'),
  Column.real('total_stock_in_base'),
  Column.text('last_movement_at_utc'),
  Column.text('modified_at_utc'),
];

const List<Index> _teamStockBalancesIndexes = [
  Index('idx_tsb_team_item', [
    IndexedColumn('team_id'),
    IndexedColumn('item_id'),
  ]),
  Index('idx_tsb_item', [IndexedColumn('item_id')]),
];

const Table teamStockBalancesLocalTable = Table.localOnly(
  'team_stock_balances',
  _teamStockBalancesColumns,
  indexes: _teamStockBalancesIndexes,
);

const Table teamStockBalancesTable = Table(
  'team_stock_balances',
  _teamStockBalancesColumns,
  indexes: _teamStockBalancesIndexes,
);

const List<Column> _teamSerializedUnitsColumns = [
  Column.integer('item_id'),
  Column.text('serial_number'),
  Column.text('mac_address'),
  Column.text('status'),
  Column.integer('current_location_id'),
  Column.integer('current_team_id'),
  Column.text('account_no'),
  Column.text('last_order_type'),
  Column.integer('last_order_id'),
  Column.text('issued_at_utc'),
  Column.text('pulled_out_at_utc'),
  Column.text('notes'),
];

const List<Index> _teamSerializedUnitsIndexes = [
  Index('idx_tsu_sn', [IndexedColumn('serial_number')]),
  Index('idx_tsu_team_status', [
    IndexedColumn('current_team_id'),
    IndexedColumn('status'),
  ]),
];

const Table teamSerializedUnitsLocalTable = Table.localOnly(
  'team_serialized_units',
  _teamSerializedUnitsColumns,
  indexes: _teamSerializedUnitsIndexes,
);

const Table teamSerializedUnitsTable = Table(
  'team_serialized_units',
  _teamSerializedUnitsColumns,
  indexes: _teamSerializedUnitsIndexes,
);

const List<Column> _teamBorrowedLogsColumns = [
  Column.integer('item_id'),
  Column.text('asset_tag_or_serial'),
  Column.integer('quantity'),
  Column.integer('returned_quantity'),
  Column.integer('borrower_team_id'),
  Column.integer('borrower_user_id'),
  Column.text('issued_at_utc'),
  Column.text('expected_return_date'),
  Column.text('status'),
  Column.text('remarks'),
];

const List<Index> _teamBorrowedLogsIndexes = [
  Index('idx_tbl_team_status', [
    IndexedColumn('borrower_team_id'),
    IndexedColumn('status'),
  ]),
];

const Table teamBorrowedLogsLocalTable = Table.localOnly(
  'team_borrowed_logs',
  _teamBorrowedLogsColumns,
  indexes: _teamBorrowedLogsIndexes,
);

const Table teamBorrowedLogsTable = Table(
  'team_borrowed_logs',
  _teamBorrowedLogsColumns,
  indexes: _teamBorrowedLogsIndexes,
);

const List<Column> _orderMaterialsColumns = [
  Column.integer('server_id'),
  Column.text('entity_type'),
  Column.integer('entity_id'),
  Column.integer('item_id'),
  Column.integer('location_id'),
  Column.integer('team_id'),
  Column.real('quantity_base'),
  Column.real('quantity_input'),
  Column.text('input_unit'),
  Column.real('posted_quantity_base'),
  Column.text('serial_number'),
  Column.text('action_type'),
  Column.text('status'),
  Column.integer('has_variance'),
  Column.integer('is_anomaly'),
  Column.text('anomaly_reason'),
  Column.text('remarks'),
  Column.integer('recorded_by_user_id'),
  Column.text('recorded_by_email'),
  Column.text('source'),
  Column.text('recorded_at_utc'),
  Column.text('modified_at_utc'),
];

const List<Index> _orderMaterialsIndexes = [
  Index('idx_om_entity', [
    IndexedColumn('entity_type'),
    IndexedColumn('entity_id'),
  ]),
  Index('idx_om_item', [IndexedColumn('item_id')]),
];

const Table orderMaterialsLocalTable = Table.localOnly(
  'order_materials',
  _orderMaterialsColumns,
  indexes: _orderMaterialsIndexes,
);

const Table orderMaterialsTable = Table(
  'order_materials',
  _orderMaterialsColumns,
  indexes: _orderMaterialsIndexes,
);

// Gene - Dec, 17, 2026: PowerSync v16 local-only lookup tables (14..18) populated via GET /api/sync/lookups
const Table invCategoriesTable = Table.localOnly(
  'inv_categories',
  [
    Column.text('code'),
    Column.text('name'),
    Column.text('description'),
    Column.text('default_tracking_mode'),
    Column.text('default_field_scope'),
    Column.integer('sort_order'),
    Column.integer('is_active'),
  ],
);

const Table invItemsTable = Table.localOnly(
  'inv_items',
  [
    Column.text('sku_code'),
    Column.text('legacy_appsheet_row_id'),
    Column.integer('category_id'),
    Column.text('item_name'),
    Column.text('item_description'),
    Column.text('display_name'),
    Column.text('tracking_mode'),
    Column.text('field_scope'),
    Column.text('stock_unit'),
    Column.text('consume_unit'),
    Column.real('conversion_factor'),
    Column.real('reorder_level_base'),
    Column.real('max_per_order_threshold'),
    Column.integer('router_id'),
    Column.text('image_url'),
    Column.integer('is_active'),
  ],
  indexes: [
    Index('idx_inv_items_mode_scope', [
      IndexedColumn('tracking_mode'),
      IndexedColumn('field_scope'),
    ]),
    Index('idx_inv_items_cat', [IndexedColumn('category_id')]),
    Index('idx_inv_items_legacy', [IndexedColumn('legacy_appsheet_row_id')]),
  ],
);

const Table invLocationsTable = Table.localOnly(
  'inv_locations',
  [
    Column.text('code'),
    Column.text('name'),
    Column.text('location_type'),
    Column.integer('team_id'),
    Column.integer('allow_negative_on_field_usage'),
    Column.integer('is_active'),
  ],
);

const Table invKitsTable = Table.localOnly(
  'inv_kits',
  [
    Column.text('code'),
    Column.text('name'),
    Column.text('kit_type'),
    Column.text('description'),
    Column.integer('is_active'),
  ],
);

const Table invKitItemsTable = Table.localOnly(
  'inv_kit_items',
  [
    Column.integer('kit_id'),
    Column.integer('item_id'),
    Column.real('default_quantity'),
    Column.text('unit'),
    Column.integer('sort_order'),
  ],
);

// Gene - Dec, 17, 2026: PowerSync v17 synced Materials Transfer Form tables
const List<Column> _teamTransferFormsColumns = [
  Column.integer('server_id'),
  Column.text('reference_no'),
  Column.text('transfer_type'),
  Column.text('status'),
  Column.integer('from_location_id'),
  Column.text('from_location_name'),
  Column.integer('to_location_id'),
  Column.text('to_location_name'),
  Column.integer('team_id'),
  Column.text('team_name'),
  Column.text('destination_label'),
  Column.text('transfer_date'),
  Column.text('released_by_name'),
  Column.text('released_at_utc'),
  Column.integer('received_by_user_id'),
  Column.text('received_by_name'),
  Column.text('received_by_signature'),
  Column.integer('has_received_signature'),
  Column.text('received_at_utc'),
  Column.text('remarks'),
  Column.text('receipt_remarks'),
  Column.text('modified_at_utc'),
];

const List<Index> _teamTransferFormsIndexes = [
  Index('idx_ttf_team_status', [
    IndexedColumn('team_id'),
    IndexedColumn('status'),
  ]),
];

const Table teamTransferFormsLocalTable = Table.localOnly(
  'team_transfer_forms',
  _teamTransferFormsColumns,
  indexes: _teamTransferFormsIndexes,
);

const Table teamTransferFormsTable = Table(
  'team_transfer_forms',
  _teamTransferFormsColumns,
  indexes: _teamTransferFormsIndexes,
);

const List<Column> _teamTransferFormItemsColumns = [
  Column.integer('transfer_form_id'),
  Column.text('transfer_uid'),
  Column.integer('team_id'),
  Column.integer('line_no'),
  Column.integer('item_id'),
  Column.text('item_sku_code'),
  Column.text('item_display_name'),
  Column.text('uom'),
  Column.real('requested_qty'),
  Column.real('actual_issued_qty'),
  Column.real('actual_issued_base'),
  Column.text('serial_numbers_json'),
  Column.text('remarks'),
];

const List<Index> _teamTransferFormItemsIndexes = [
  Index('idx_ttfi_uid', [IndexedColumn('transfer_uid')]),
];

const Table teamTransferFormItemsLocalTable = Table.localOnly(
  'team_transfer_form_items',
  _teamTransferFormItemsColumns,
  indexes: _teamTransferFormItemsIndexes,
);

const Table teamTransferFormItemsTable = Table(
  'team_transfer_form_items',
  _teamTransferFormItemsColumns,
  indexes: _teamTransferFormItemsIndexes,
);
