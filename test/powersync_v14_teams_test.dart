// Gene - Dec, 13, 2026: End-to-end verification suite for PowerSync v14 Teams, WorkAssignments, users lookup sync, SQLite CAST joins, clean write payloads, and offline-first widgets.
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
import 'package:swithfiber_tech_ps/core/database/daos/lookups_dao.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/lookups_sync_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_gateway_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/services/auth_service.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/features/settings/screens/settings_screen.dart';
import 'package:swithfiber_tech_ps/features/teams/models/team_models.dart';
import 'package:swithfiber_tech_ps/features/teams/signals/teams_signals.dart';
import 'package:swithfiber_tech_ps/features/teams/widgets/assignment_widgets.dart';

class _CapturedRequest {
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String rawText;

  const _CapturedRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.rawText,
  });
}

class _MockV14Adapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(_CapturedRequest req) handler;
  final List<_CapturedRequest> requests = [];

  _MockV14Adapter(this.handler);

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
    final rawText =
        chunks.isEmpty ? '' : utf8.decode(chunks, allowMalformed: true);
    final req = _CapturedRequest(
      method: options.method.toUpperCase(),
      uri: options.uri,
      headers: options.headers,
      rawText: rawText,
    );
    requests.add(req);
    return handler(req);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(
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

  late Directory tempDir;
  var dbSeq = 0;

  setUp(() {
    ApiClient.blockNetworkForTesting = true;
    tempDir = Directory.systemTemp.createTempSync('sf_v14_teams_test_');
    FlutterSecureStorage.setMockInitialValues({});
    PhotoStorageService.instance.setDirectoryForTesting(tempDir);
    AuthSignals.instance.currentUser.value = null;
  });

  tearDown(() {
    ApiClient.blockNetworkForTesting = false;
    PhotoStorageService.instance.setDirectoryForTesting(null);
    AuthSignals.instance.currentUser.value = null;
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<PowerSyncDatabase> openReplicatedDb() async {
    final db = Zone.root.run(
      () => PowerSyncDatabase(
        schema: powerSyncReplicatedSchema,
        path: p.join(tempDir.path, 'v14_replicated_${++dbSeq}.db'),
      ),
    );
    await db.initialize();
    return db;
  }

  Future<AppDatabase> openLocalDb() async {
    final psDb = Zone.root.run(
      () => PowerSyncDatabase(
        schema: powerSyncSchema,
        path: p.join(tempDir.path, 'v14_local_${++dbSeq}.db'),
      ),
    );
    await psDb.initialize();
    return AppDatabase(psDb);
  }

  Future<void> seedV14TeamsAndOrders(AppDatabase db) async {
    await db.writeTransaction((tx) async {
      await tx.execute(
        'INSERT INTO users (id, first_name, last_name, full_name, username, email, access_level_id, active) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          '10',
          'Juan',
          'Santos',
          'Juan Santos',
          'juan_tech',
          'juan@example.com',
          3,
          1,
        ],
      );
      await tx.execute(
        'INSERT INTO users (id, first_name, last_name, full_name, username, email, access_level_id, active) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          '11',
          'Maria',
          'Reyes',
          'Maria Reyes',
          'maria_lead',
          'maria@example.com',
          3,
          1,
        ],
      );
      await tx.execute(
        'INSERT INTO users (id, first_name, last_name, full_name, username, email, access_level_id, active) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [
          '12',
          'Pedro',
          'Cruz',
          'Pedro Cruz',
          'pedro_helper',
          'pedro@example.com',
          3,
          1,
        ],
      );

      await tx.execute(
        'INSERT INTO teams (id, code, name, team_type, description, email, leader_user_id, color, is_active) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          '5',
          'T1',
          'Team Alpha',
          'INSTALL',
          'North installation crew',
          'tech1@example.com',
          11,
          '#2563EB',
          1,
        ],
      );
      await tx.execute(
        'INSERT INTO teams (id, code, name, team_type, description, email, leader_user_id, color, is_active) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          '6',
          'T2',
          'Team Beta',
          'REPAIR',
          'Fiber splice crew',
          null,
          10,
          '#059669',
          1,
        ],
      );

      // 3 members in Team Alpha (LEAD, MEMBER, HELPER) to verify single-row SQLite join.
      await tx.execute(
        'INSERT INTO team_members (id, team_id, user_id, role_in_team, is_active, joined_date) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        ['101', 5, 11, 'LEAD', 1, '2026-01-01'],
      );
      await tx.execute(
        'INSERT INTO team_members (id, team_id, user_id, role_in_team, is_active, joined_date) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        ['102', 5, 10, 'MEMBER', 1, '2026-01-02'],
      );
      await tx.execute(
        'INSERT INTO team_members (id, team_id, user_id, role_in_team, is_active, joined_date) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        ['103', 5, 12, 'HELPER', 1, '2026-01-03'],
      );
      // Juan is LEAD of Team Beta.
      await tx.execute(
        'INSERT INTO team_members (id, team_id, user_id, role_in_team, is_active, joined_date) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        ['104', 6, 10, 'LEAD', 1, '2026-02-01'],
      );
    });
  }

  group('PowerSync v14 Schema, Lookups, and SQLite CAST Joins', () {
    test('v14 schema defines synced CDC tables, indexes, and local users table',
        () {
      /*
      expect(powerSyncSchema.tables.length, 24);
      expect(powerSyncReplicatedSchema.tables.length, 24);
      */
      /*
      // Gene - Dec, 13, 2026: count includes local-only used_ports table
      expect(powerSyncSchema.tables.length, 25);
      expect(powerSyncReplicatedSchema.tables.length, 25);
      */
      // Gene - Dec, 17, 2026: PowerSync v17 adds team_transfer_forms & team_transfer_form_items (37 total)
      expect(powerSyncSchema.tables.length, 37);
      expect(powerSyncReplicatedSchema.tables.length, 37);
      expect(() => powerSyncSchema.validate(), returnsNormally);
      expect(() => powerSyncReplicatedSchema.validate(), returnsNormally);

      final repByName = {
        for (final t in powerSyncReplicatedSchema.tables) t.name: t,
      };
      expect(repByName['teams']!.localOnly, isFalse);
      expect(repByName['team_members']!.localOnly, isFalse);
      expect(repByName['work_assignments']!.localOnly, isFalse);
      expect(repByName['users']!.localOnly, isTrue);

      final userCols = repByName['users']!.columns.map((c) => c.name).toSet();
      expect(userCols, containsAll(['full_name', 'username', 'email', 'active']));
      expect(userCols, isNot(contains('password')));

      final jo = repByName['job_orders']!;
      expect(
        jo.columns.firstWhere((c) => c.name == 'assigned_team_id').type,
        ColumnType.integer,
      );
      expect(jo.indexes.map((i) => i.name), contains('idx_jo_assigned_team_id'));

      final so = repByName['service_orders']!;
      expect(
        so.columns.firstWhere((c) => c.name == 'assigned_team_id').type,
        ColumnType.integer,
      );
      expect(so.indexes.map((i) => i.name), contains('idx_so_assigned_team_id'));
    });

    test(
        'LookupsSyncService syncs all 12 tables including users without password inside one transaction',
        () async {
      final db = await openLocalDb();
      final adapter = _MockV14Adapter((req) async {
        expect(req.uri.path, '/api/sync/lookups');
        return _jsonResponse(
          {
            'tables': {
              'plans': [
                {'id': 1, 'name': 'Fiber 1500', 'amount': 1500},
              ],
              'users': [
                {
                  'id': 10,
                  'fname': 'Juan',
                  'lname': 'Santos',
                  'username': 'juan_tech',
                  'email': 'juan@example.com',
                  'access_level_id': 3,
                  'active': true,
                  'password': 'must-be-ignored',
                },
                {
                  'id': 11,
                  'full_name': 'Maria Reyes',
                  'username': 'maria_lead',
                  'email': 'maria@example.com',
                  'accessLevelId': '3',
                  'isactive': 1,
                },
              ],
            },
          },
          headers: {
            'etag': ['"lookups-v14-1"'],
          },
        );
      });

      try {
        /*
        expect(LookupsDao.allTableNames.length, 12);
        */
        // Gene - Dec, 17, 2026: v16 adds 5 inv_* lookup tables (18 total)
        expect(LookupsDao.allTableNames.length, 18);
        expect(LookupsDao.allTableNames, contains('users'));
        expect(LookupsDao.allTableNames, contains('used_ports'));
        expect(LookupsDao.allTableNames, contains('inv_items'));

        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-token',
          AppConstants.keyPowerSyncEndpoint: 'https://ps.example.com',
        });

        final syncService = LookupsSyncService(
          lookupsDao: db.lookupsDao,
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
          authService: AuthService(
            gatewayClient: PowerSyncGatewayClient(
              baseUrl: 'https://gateway.example.com',
              dio: Dio()..httpClientAdapter = adapter,
            ),
          ),
        );

        await syncService.sync();

        final users = await db.lookupsDao.getUsers();
        expect(users.length, 2);
        expect(users.first.firstName, 'Juan');
        expect(users.first.lastName, 'Santos');
        expect(users.first.displayName, 'Juan Santos');
        expect(users.first.active, isTrue);
        expect(users[1].displayName, 'Maria Reyes');
        expect(users[1].accessLevelId, 3);
      } finally {
        await db.close();
      }
    });

    test(
        'TeamsDao executes CAST TEXT/INTEGER joins without duplicating multi-member teams',
        () async {
      final db = await openLocalDb();
      try {
        await seedV14TeamsAndOrders(db);
        await db.jobOrdersDao.insertAllJobs([
          JobOrderDto(
            id: 701,
            ticketNumber: 'JO-701',
            customerName: 'Subscriber Team',
            address: '12 Oak St',
            status: 'Scheduled',
            assignedEmail: 'tech1@example.com',
            assignedTeamId: 5,
          ),
        ]);
        await db.serviceOrdersDao.insertAllOrders([
          const ServiceOrderDto(
            id: 801,
            accountNumber: 'SO-801',
            fullName: 'Repair Team Sub',
            contactNumber: '09170000801',
            emailAddress: 'sub801@example.com',
            address: '34 Pine St',
            concern: 'High Loss',
            assignedEmail: null,
            assignedTeamId: 6,
          ),
        ]);

        await db.writeTransaction((tx) async {
          await tx.execute(
            'INSERT INTO work_assignments (id, entity_type, entity_id, assignee_type, team_id, user_id, is_primary, is_active, assigned_by) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            ['501', 'JOB_ORDER', 701, 'TEAM', 5, null, 1, 1, 'dispatch@example.com'],
          );
          await tx.execute(
            'INSERT INTO work_assignments (id, entity_type, entity_id, assignee_type, team_id, user_id, is_primary, is_active, assigned_by) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
            ['502', 'JOB_ORDER', 701, 'USER', null, 12, 0, 1, 'dispatch@example.com'],
          );
        });

        final joTeam = await db.teamsDao.getTeamForJobOrder(701);
        expect(joTeam?.id, 5);
        expect(joTeam?.displayName, 'Team Alpha');

        final soTeam = await db.teamsDao.getTeamForServiceOrder(801);
        expect(soTeam?.id, 6);
        expect(soTeam?.displayName, 'Team Beta');

        final assignments = await db.teamsDao.getOrderAssignments(
          entityType: 'JOB_ORDER',
          entityId: 701,
        );
        expect(assignments.length, 2);
        expect(assignments.first.isTeam, isTrue);
        expect(assignments.first.teamName, 'Team Alpha');
        expect(assignments[1].isUser, isTrue);
        expect(assignments[1].resolvedUserName, 'Pedro Cruz');

        // Legacy shared team account login (uid = null, email = tech1@example.com)
        // must still return 1 team with all 3 active teammates ordered by role.
        final sharedTeams = await db.teamsDao.getUserTeamsWithMembers(
          email: 'tech1@example.com',
        );
        expect(sharedTeams.length, 1);
        expect(sharedTeams.single.name, 'Team Alpha');
        expect(
          sharedTeams.single.members.map((m) => '${m.displayName}:${m.roleLabel}'),
          [
            'Maria Reyes:Lead',
            'Juan Santos:Member',
            'Pedro Cruz:Helper',
          ],
        );
      } finally {
        await db.close();
      }
    });
  });

  group('Auth v14 Parsing, Visibility, Filters, and Payloads', () {
    test(
        'GatewayLoginResult & UserModel persist numericUserId and teams while keeping offline state intact',
        () {
      final login = GatewayLoginResult.fromJson({
        'email': 'Juan@Example.com',
        'token': 'session-jwt',
        'powersync': {
          'token': 'ps-jwt',
          'userId': 'juan@example.com',
          'numericUserId': 10,
          'endpoint': 'https://ps.example.com',
        },
        'teams': [
          {
            'id': 5,
            'code': 'T1',
            'name': 'Team Alpha',
            'teamType': 'INSTALL',
            'email': 'tech1@example.com',
            'color': '#2563EB',
            'roleInTeam': 'MEMBER',
          },
        ],
      });

      expect(login.powerSync?.numericUserId, 10);
      expect(login.teams.length, 1);
      expect(login.teams.single.name, 'Team Alpha');

      final user = UserModel.fromJson({
        'id': 10,
        'username': 'juan_tech',
        'fname': 'Juan',
        'lname': 'Santos',
        'email': 'juan@example.com',
        'numericUserId': login.powerSync?.numericUserId,
        'teams': [for (final t in login.teams) t.toJson()],
      });

      final roundTripped = UserModel.fromRawJson(user.toRawJson());
      expect(roundTripped.effectiveNumericUserId, 10);
      expect(roundTripped.teams.length, 1);
      expect(roundTripped.teams.single.roleLabel, 'Member');

      AuthSignals.instance.currentUser.value = roundTripped;
      AuthSignals.instance.applyGatewaySessionMetadata(
        numericUserId: 10,
        teams: [
          ...login.teams,
          const UserTeamSummary(
            id: 6,
            code: 'T2',
            name: 'Team Beta',
            roleInTeam: 'LEAD',
          ),
        ],
      );
      expect(AuthSignals.instance.currentUser.value?.teams.length, 2);
    });

    test(
        'Individual tech sees team-assigned JOs/SOs (shared email or NULL email), co-assignments, and Direct/Team filters work',
        () async {
      final db = await openLocalDb();
      try {
        await seedV14TeamsAndOrders(db);
        AuthSignals.instance.currentUser.value = UserModel(
          id: 10,
          numericUserId: 10,
          username: 'juan_tech',
          fname: 'Juan',
          lname: 'Santos',
          email: 'juan@example.com',
        );

        final teamsSignals = TeamsSignals(db.teamsDao, AuthSignals.instance);
        final jobRepo = JobRepository(db.jobOrdersDao);
        final jobsSignals = JobsSignals(jobRepo, teamsSignals: teamsSignals);
        final soSignals = ServiceOrdersSignals(
          dao: db.serviceOrdersDao,
          teamsSignals: teamsSignals,
        );
        jobsSignals.setTechnicianEmail('juan@example.com');
        soSignals.setTechnicianEmail('juan@example.com');

        await db.jobOrdersDao.insertAllJobs([
          // Direct job
          JobOrderDto(
            id: 1,
            ticketNumber: 'JO-DIRECT',
            customerName: 'Direct Sub',
            address: '1 Direct St',
            status: 'Scheduled',
            assignedEmail: 'juan@example.com',
          ),
          // Team job with shared team email != current user's email
          JobOrderDto(
            id: 2,
            ticketNumber: 'JO-TEAM5',
            customerName: 'Team Alpha Sub',
            address: '2 Alpha St',
            status: 'Scheduled',
            assignedEmail: 'tech1@example.com',
            assignedTeamId: 5,
          ),
          // Team job with NULL assigned_email
          JobOrderDto(
            id: 3,
            ticketNumber: 'JO-TEAM6',
            customerName: 'Team Beta Sub',
            address: '3 Beta St',
            status: 'Scheduled',
            assignedEmail: null,
            assignedTeamId: 6,
          ),
          // Someone else's job
          JobOrderDto(
            id: 4,
            ticketNumber: 'JO-OTHER',
            customerName: 'Other Sub',
            address: '4 Other St',
            status: 'Scheduled',
            assignedEmail: 'unrelated@example.com',
          ),
        ]);

        await db.serviceOrdersDao.insertAllOrders([
          const ServiceOrderDto(
            id: 11,
            accountNumber: 'SO-DIRECT',
            fullName: 'Direct Repair',
            contactNumber: '09170000011',
            emailAddress: 'd@example.com',
            address: '1 Repair St',
            concern: 'LOS',
            visitStatus: 'Scheduled',
            assignedEmail: 'juan@example.com',
          ),
          const ServiceOrderDto(
            id: 12,
            accountNumber: 'SO-TEAM',
            fullName: 'Team Repair',
            contactNumber: '09170000012',
            emailAddress: 't@example.com',
            address: '2 Repair St',
            concern: 'High Loss',
            visitStatus: 'Scheduled',
            assignedEmail: null,
            assignedTeamId: 5,
          ),
        ]);

        await db.writeTransaction((tx) async {
          await tx.execute(
            'INSERT INTO work_assignments (id, entity_type, entity_id, assignee_type, user_id, team_id, is_primary, is_active) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            ['901', 'JOB_ORDER', 1, 'USER', 10, null, 1, 1],
          );
          await tx.execute(
            'INSERT INTO work_assignments (id, entity_type, entity_id, assignee_type, user_id, team_id, is_primary, is_active) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            ['902', 'JOB_ORDER', 2, 'TEAM', null, 5, 1, 1],
          );
          await tx.execute(
            'INSERT INTO work_assignments (id, entity_type, entity_id, assignee_type, user_id, team_id, is_primary, is_active) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            ['903', 'JOB_ORDER', 2, 'TEAM', null, 6, 0, 1],
          );
          await tx.execute(
            'INSERT INTO work_assignments (id, entity_type, entity_id, assignee_type, user_id, team_id, is_primary, is_active) '
            'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            ['904', 'JOB_ORDER', 3, 'TEAM', null, 6, 1, 1],
          );
        });

        await Future<void>.delayed(const Duration(milliseconds: 120));

        expect(
          jobsSignals.filteredJobs.value.map((j) => j.id).toSet(),
          {1, 2, 3},
        );
        expect(
          soSignals.filteredOrders.value.map((o) => o.id).toSet(),
          {11, 12},
        );

        jobsSignals.setAssignmentFilter(const AssignmentFilter.direct());
        expect(jobsSignals.filteredJobs.value.map((j) => j.id).toSet(), {1});

        jobsSignals.setAssignmentFilter(const AssignmentFilter.team());
        expect(jobsSignals.filteredJobs.value.map((j) => j.id).toSet(), {2, 3});

        jobsSignals.setAssignmentFilter(const AssignmentFilter.specificTeam(6));
        expect(jobsSignals.filteredJobs.value.map((j) => j.id).toSet(), {2, 3});

        soSignals.setAssignmentFilter(const AssignmentFilter.team());
        expect(soSignals.filteredOrders.value.map((o) => o.id).toSet(), {12});

        // Verify summary resolution & legacy fallback (job 2 has TEAM 5 primary + TEAM 6 co-assignee; SO 12 has no work_assignments -> falls back via assignedTeamId).
        final job2Summary = jobsSignals.resolveAssignment(
          jobsSignals.allJobs.value.firstWhere((j) => j.id == 2),
        );
        expect(job2Summary.primary?.isTeam, isTrue);
        expect(job2Summary.primary?.teamName, 'Team Alpha');
        expect(job2Summary.extraCount, 1);
        expect(job2Summary.assignees[1].teamName, 'Team Beta');

        final so12Summary = soSignals.resolveAssignment(
          soSignals.allOrders.value.firstWhere((o) => o.id == 12),
        );
        expect(so12Summary.primary?.isFallback, isTrue);
        expect(so12Summary.primary?.teamName, 'Team Alpha');

        await teamsSignals.dispose();
        await jobsSignals.dispose();
        soSignals.dispose();
      } finally {
        await db.close();
      }
    });

    test(
        'Upload connector strips assigned_team_id and assigned_email while keeping modified_by and 409 REASSIGNED handling',
        () async {
      final db = await openReplicatedDb();
      final appDb = AppDatabase(db);
      final uploadedPayloads = <String>[];

      final adapter = _MockV14Adapter((req) async {
        if (req.uri.path == '/api/JobOrders/901') {
          uploadedPayloads.add(req.rawText);
          return _jsonResponse({'ok': true});
        }
        return _jsonResponse(
          {
            'error': 'Reassigned',
            'code': 'REASSIGNED',
            'serverRecord': {'id': 902, 'status': 'Scheduled'},
          },
          statusCode: 409,
        );
      });

      try {
        FlutterSecureStorage.setMockInitialValues({
          AppConstants.keyPowerSyncGatewayToken: 'gw-v14-token',
        });

        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, assigned_email, assigned_team_id) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
          [
            '901',
            'JO-901',
            'Team Sub',
            'Main St',
            'Scheduled',
            'tech1@example.com',
            5,
          ],
        );
        await db.execute(
          'UPDATE job_orders SET remarks = ?, modified_by = ?, assigned_email = ?, assigned_team_id = ? WHERE id = ?',
          ['Done work', 'juan@example.com', 'tech1@example.com', 5, '901'],
        );

        await db.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status) '
          'VALUES (?, ?, ?, ?, ?)',
          ['902', 'JO-902', 'Reassigned Sub', '2nd St', 'Scheduled'],
        );
        await db.execute(
          'UPDATE job_orders SET status = ? WHERE id = ?',
          ['Activated', '902'],
        );

        final connector = SwitchFiberBackendConnector(
          endpoint: 'https://powersync.example.com',
          gatewayClient: PowerSyncGatewayClient(
            baseUrl: 'https://gateway.example.com',
            dio: Dio()..httpClientAdapter = adapter,
          ),
          pendingAttachments: appDb.pendingAttachmentsDao,
          syncConflicts: appDb.syncConflictsDao,
          localIdMap: appDb.localIdMapDao,
        );

        await connector.uploadData(db);

        expect(uploadedPayloads.length, 1);
        final payloadText = uploadedPayloads.single;
        expect(payloadText, contains('Done work'));
        expect(payloadText, contains('juan@example.com'));
        expect(payloadText.contains('assigned_email'), isFalse);
        expect(payloadText.contains('assigned_team_id'), isFalse);
        expect(payloadText.contains('assignedEmail'), isFalse);
        expect(payloadText.contains('assignedTeamId'), isFalse);

        final conflicts = await appDb.syncConflictsDao.getUnresolved();
        expect(conflicts.length, 1);
        expect(conflicts.single.entityId, '902');
        expect(conflicts.single.reason, 'REASSIGNED');
      } finally {
        await appDb.close();
      }
    });
  });

  group('Teams & WorkAssignments Offline-First UI Widgets (402dp & 200% scale)',
      () {
    testWidgets(
        'AssignmentBadge, AssignmentFilterBar, AssignedToSection, and UserTeamsProfileSection render without overflow',
        (tester) async {
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(402 * 2.0, 900 * 2.0);
      addTearDown(tester.view.reset);

      AssignmentFilter? lastFilter;
      const summary = OrderAssignmentSummary(
        assignees: [
          ResolvedAssignee(
            assigneeType: 'TEAM',
            isPrimary: true,
            teamId: 5,
            teamCode: 'T1',
            teamName: 'Team Alpha Fiber',
            teamType: 'INSTALL',
            teamColor: '#2563EB',
            teamMembers: [
              TeamMemberView(
                userId: 11,
                displayName: 'Maria Reyes',
                roleInTeam: 'LEAD',
                isLeader: true,
              ),
              TeamMemberView(
                userId: 10,
                displayName: 'Juan Santos',
                roleInTeam: 'MEMBER',
                isCurrentUser: true,
              ),
            ],
          ),
          ResolvedAssignee(
            assigneeType: 'USER',
            userId: 12,
            userName: 'Pedro Cruz',
            userEmail: 'pedro@example.com',
          ),
        ],
      );

      const userTeams = [
        UserTeamProfile(
          id: 5,
          code: 'T1',
          name: 'Team Alpha Fiber',
          teamType: 'INSTALL',
          email: 'tech1@example.com',
          color: '#2563EB',
          roleInTeam: 'MEMBER',
          members: [
            TeamMemberView(
              userId: 11,
              displayName: 'Maria Reyes',
              roleInTeam: 'LEAD',
              isLeader: true,
            ),
            TeamMemberView(
              userId: 10,
              displayName: 'Juan Santos',
              roleInTeam: 'MEMBER',
              isCurrentUser: true,
            ),
          ],
        ),
        UserTeamProfile(
          id: 6,
          code: 'T2',
          name: 'Team Beta Splice',
          teamType: 'REPAIR',
          color: '#059669',
          roleInTeam: 'LEAD',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AssignmentBadge(summary: summary),
                    const SizedBox(height: 12),
                    AssignmentFilterBar(
                      selected: const AssignmentFilter.all(),
                      teams: userTeams,
                      padding: EdgeInsets.zero,
                      onSelected: (f) => lastFilter = f,
                    ),
                    const SizedBox(height: 12),
                    const AssignedToSection(summary: summary),
                    const UserTeamsProfileSection(teams: userTeams),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Team Alpha Fiber'), findsWidgets);
      expect(find.text('+1'), findsOneWidget);
      expect(find.text('Pedro Cruz'), findsOneWidget);
      expect(find.text('Juan Santos (You)'), findsNWidgets(2));
      expect(find.text('Team Beta Splice'), findsWidgets);

      final team6Chip = find.byKey(const Key('assignment_filter_team_6'));
      await tester.ensureVisible(team6Chip);
      await tester.pumpAndSettle();
      await tester.tap(team6Chip);
      await tester.pump();
      expect(lastFilter, const AssignmentFilter.specificTeam(6));

      // Collapse and re-expand teammates inside AssignedToSection.
      await tester.tap(find.text('2 active members'));
      await tester.pumpAndSettle();
      expect(find.text('Juan Santos (You)'), findsOneWidget);
      await tester.tap(find.text('2 active members'));
      await tester.pumpAndSettle();
      expect(find.text('Juan Santos (You)'), findsNWidgets(2));
    });

    testWidgets(
        'SettingsScreen falls back to auth.teams offline when TeamsSignals is omitted',
        (tester) async {
      late AppDatabase db;
      late JobsSignals jobsSignals;

      await tester.runAsync(() async {
        db = AppDatabase.forTesting();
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

      AuthSignals.instance.currentUser.value = UserModel(
        id: 10,
        numericUserId: 10,
        username: 'juan_tech',
        fname: 'Juan',
        lname: 'Santos',
        email: 'juan@example.com',
        teams: [
          UserTeamSummary(
            id: 5,
            code: 'T1',
            name: 'Team Alpha Fiber',
            teamType: 'INSTALL',
            email: 'tech1@example.com',
            color: '#2563EB',
            roleInTeam: 'LEAD',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: SettingsScreen(
            authSignals: AuthSignals.instance,
            jobsSignals: jobsSignals,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('user_teams_profile_section')), findsOneWidget);
      expect(find.text('MY TEAM'), findsOneWidget);
      expect(find.text('Team Alpha Fiber'), findsOneWidget);
      expect(find.text('Lead'), findsOneWidget);
    });
  });
}
