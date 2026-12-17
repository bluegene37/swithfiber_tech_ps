import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart' show ColumnType;
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('PowerSync Client Setup Tests', () {
    test(
        'PowerSync endpoint and dev key default to empty without --dart-define',
        () {
      expect(AppConstants.defaultPowerSyncEndpoint, isEmpty);
      expect(AppConstants.devSecretKey, isEmpty);
    });

    test('PowerSync schema v13 defines core, lookup, and operational tables',
        () {
      // Gene - Nov, 28, 2026: Schema v13 enforces MSSQL-aligned TEXT/INTEGER column types across job_orders, service_orders, lcp_nap_locations, lookups, and operational tables.
      /*
      expect(powerSyncSchema.tables.length, 19);
      */
      /*
      // Gene - Dec, 11, 2026: count includes local-only app_preferences table
      expect(powerSyncSchema.tables.length, 20);
      */
      /*
      // Gene - Dec, 13, 2026: v14 adds teams, team_members, work_assignments, and local users lookup tables
      expect(powerSyncSchema.tables.length, 24);
      */
      /*
      // Gene - Dec, 13, 2026: added local-only used_ports table
      expect(powerSyncSchema.tables.length, 25);
      */
      // Gene - Dec, 17, 2026: PowerSync v17 adds team_transfer_forms & team_transfer_form_items (37 total)
      expect(powerSyncSchema.tables.length, 37);

      final tableNames = powerSyncSchema.tables.map((t) => t.name).toList();
      expect(tableNames, contains('job_orders'));
      expect(tableNames, contains('service_orders'));
      expect(tableNames, contains('lcp_nap_locations'));
      expect(tableNames, contains('sync_error_logs'));
      expect(tableNames, contains('work_timing_history'));
      expect(tableNames, contains('inventory_items'));
      expect(tableNames, contains('inventory_categories'));
      expect(tableNames, contains('inventory_logs'));
      expect(tableNames, contains('plans'));
      expect(tableNames, contains('lcp'));
      expect(tableNames, contains('nap'));
      expect(tableNames, contains('vlans'));
      expect(tableNames, contains('lcpnap'));
      expect(tableNames, contains('ports'));
      expect(tableNames, contains('lcpnap_ports'));
      expect(tableNames, contains('routers'));
      expect(tableNames, contains('pending_attachments'));
      expect(tableNames, contains('sync_conflicts'));
      expect(tableNames, contains('local_id_map'));
      expect(tableNames, contains('app_preferences'));
      expect(tableNames, contains('teams'));
      expect(tableNames, contains('team_members'));
      expect(tableNames, contains('work_assignments'));
      expect(tableNames, contains('users'));
      expect(tableNames, contains('used_ports'));
      expect(tableNames, contains('work_clock_sessions'));

      // Verify PowerSync v13 column types
      final jobOrders =
          powerSyncSchema.tables.firstWhere((t) => t.name == 'job_orders');
      final jobColTypes = {
        for (final c in jobOrders.columns) c.name: c.type,
      };
      expect(jobColTypes['assigned_team_id'], ColumnType.integer);
      expect(
        jobOrders.indexes.map((i) => i.name),
        contains('idx_jo_assigned_team_id'),
      );
      for (final col in [
        'plan_id',
        'lcp_id',
        'nap_id',
        'port_id',
        'vlan_id',
        'application_id',
        'lcp',
        'port',
        'vlan',
        'speedtest_image',
        'item_quantity_1',
        'item_quantity_10',
      ]) {
        expect(jobColTypes[col], ColumnType.text,
            reason: 'job_orders.$col must be TEXT in v13');
      }

      final serviceOrders =
          powerSyncSchema.tables.firstWhere((t) => t.name == 'service_orders');
      final soColTypes = {
        for (final c in serviceOrders.columns) c.name: c.type,
      };
      expect(soColTypes['assigned_team_id'], ColumnType.integer);
      expect(
        serviceOrders.indexes.map((i) => i.name),
        contains('idx_so_assigned_team_id'),
      );
      expect(soColTypes['item_name'], ColumnType.text);
      expect(soColTypes['item_quantity'], ColumnType.integer);
      expect(soColTypes['item_quantity_1'], ColumnType.integer);
      expect(soColTypes['item_quantity_10'], ColumnType.integer);
      expect(soColTypes['service_charge'], ColumnType.real);
      // Gene - Dec, 14, 2026: verify image4 column exists on service_orders schema
      expect(soColTypes['image4'], ColumnType.text);

      final lcpNap = powerSyncSchema.tables
          .firstWhere((t) => t.name == 'lcp_nap_locations');
      expect(
        lcpNap.columns.firstWhere((c) => c.name == 'port_total').type,
        ColumnType.integer,
      );

      final timingHistory = powerSyncSchema.tables
          .firstWhere((t) => t.name == 'work_timing_history');
      final appPrefs = powerSyncSchema.tables
          .firstWhere((t) => t.name == 'app_preferences');
      final users = powerSyncSchema.tables.firstWhere((t) => t.name == 'users');
      final usedPorts =
          powerSyncSchema.tables.firstWhere((t) => t.name == 'used_ports');
      expect(jobOrders.localOnly, isTrue);
      expect(serviceOrders.localOnly, isTrue);
      expect(timingHistory.localOnly, isTrue);
      expect(appPrefs.localOnly, isTrue);
      expect(users.localOnly, isTrue);
      expect(users.columns.map((c) => c.name), isNot(contains('password')));
      expect(usedPorts.localOnly, isTrue);
      expect(
        usedPorts.indexes.map((i) => i.name),
        containsAll(['idx_used_ports_lcp_nap_port', 'idx_used_ports_combo']),
      );

      final replicatedUsers = powerSyncReplicatedSchema.tables
          .firstWhere((t) => t.name == 'users');
      final replicatedUsedPorts = powerSyncReplicatedSchema.tables
          .firstWhere((t) => t.name == 'used_ports');
      final replicatedTeams = powerSyncReplicatedSchema.tables
          .firstWhere((t) => t.name == 'teams');
      final replicatedMembers = powerSyncReplicatedSchema.tables
          .firstWhere((t) => t.name == 'team_members');
      final replicatedAssignments = powerSyncReplicatedSchema.tables
          .firstWhere((t) => t.name == 'work_assignments');
      expect(replicatedUsers.localOnly, isTrue);
      expect(replicatedUsedPorts.localOnly, isTrue);
      expect(replicatedTeams.localOnly, isFalse);
      expect(replicatedMembers.localOnly, isFalse);
      expect(replicatedAssignments.localOnly, isFalse);

      // Gene - Dec, 13, 2026: verify v15 work_clock_sessions schema columns, indexes, and replicated status
      final localClockTable = powerSyncSchema.tables
          .firstWhere((t) => t.name == 'work_clock_sessions');
      final replicatedClockTable = powerSyncReplicatedSchema.tables
          .firstWhere((t) => t.name == 'work_clock_sessions');
      expect(localClockTable.localOnly, isTrue);
      expect(replicatedClockTable.localOnly, isFalse);
      expect(
        localClockTable.columns.map((c) => c.name).toList(),
        equals([
          'server_id',
          'entity_type',
          'entity_id',
          'user_id',
          'status',
          'started_at_utc',
          'stopped_at_utc',
          'duration_seconds',
          'start_notes',
          'stop_notes',
          'pause_reason',
          'source',
          'created_at_utc',
          'modified_at_utc',
        ]),
      );
      expect(
        localClockTable.indexes.map((i) => i.name),
        containsAll(['idx_wcs_entity', 'idx_wcs_user_status']),
      );

      expect(() => powerSyncSchema.validate(), returnsNormally);
    });

    test(
        'SwitchFiberBackendConnector returns null when endpoint/key are unconfigured',
        () async {
      final connector = SwitchFiberBackendConnector();
      expect(connector.hasEndpoint, isFalse);
      expect(await connector.fetchCredentials(), isNull);
    });

    test(
        'SwitchFiberBackendConnector enforces RS256-only and returns null for HS256 dev-key fallback',
        () async {
      final connector = SwitchFiberBackendConnector(
        endpoint: 'https://powersync.example.com',
        devSecretKey: 'test-dev-secret-key',
      );
      final creds = await connector.fetchCredentials();
      expect(creds, isNull);
    });

    test('SwitchFiberBackendConnector returns credentials when token exists',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyPowerSyncToken: 'test-jwt-token-123',
      });

      final connector = SwitchFiberBackendConnector(
        endpoint: 'https://powersync.example.com',
      );
      final creds = await connector.fetchCredentials();
      expect(creds, isNotNull);
      expect(creds!.token, 'test-jwt-token-123');
      expect(creds.endpoint, 'https://powersync.example.com');
    });

    test(
        'SwitchFiberBackendConnector extracts logged-in technician email from session with stored token',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyPowerSyncToken: 'test-rs256-token',
        AppConstants.keyUserSession:
            '{"id":42,"username":"tech_juan","email":"juan.delacruz@switchfiber.ph"}',
      });

      final connector = SwitchFiberBackendConnector(
        endpoint: 'https://powersync.example.com',
      );
      final creds = await connector.fetchCredentials();
      expect(creds, isNotNull);
      expect(creds!.userId, 'juan.delacruz@switchfiber.ph');
    });

    test('PowerSyncService singleton starts uninitialized', () {
      final service = PowerSyncService.instance;
      expect(service.isInitialized, isFalse);
      expect(() => service.db, throwsStateError);
    });
  });
}
