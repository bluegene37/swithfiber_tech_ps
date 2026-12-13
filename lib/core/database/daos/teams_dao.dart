// Gene - Dec, 13, 2026: DAO for teams, team_members, work_assignments, and local users using consistent TEXT id casts.
import '../../../features/teams/models/team_models.dart';
import '../app_database.dart';
import '../sql_values.dart';

class TeamsDao {
  final AppDatabase _db;

  TeamsDao(this._db);

  Stream<List<TeamDto>> watchActiveTeams() => _db
      .watch(
        'SELECT * FROM teams '
        'WHERE COALESCE(is_active, 1) = 1 '
        "ORDER BY LOWER(COALESCE(NULLIF(TRIM(name), ''), code, '')) ASC",
      )
      .map((rows) => [for (final r in rows) TeamDto.fromRow(r)]);

  Stream<List<TeamMemberDto>> watchActiveTeamMembersWithUsers() => _db
      .watch(
        'SELECT '
        'tm.id, tm.team_id, tm.user_id, tm.role_in_team, tm.is_active, tm.joined_date, '
        'u.first_name AS u_first_name, u.last_name AS u_last_name, '
        'u.full_name AS u_full_name, u.username AS u_username, '
        'u.email AS u_email, u.access_level_id AS u_access_level_id, u.active AS u_active '
        'FROM team_members tm '
        'LEFT JOIN users u ON CAST(tm.user_id AS TEXT) = u.id '
        'WHERE COALESCE(tm.is_active, 1) = 1 '
        'ORDER BY '
        "CASE UPPER(COALESCE(tm.role_in_team, '')) "
        "WHEN 'LEAD' THEN 0 WHEN 'LEADER' THEN 0 WHEN 'MEMBER' THEN 1 ELSE 2 END, "
        "LOWER(COALESCE(NULLIF(TRIM(u.full_name), ''), u.username, u.email, '')) ASC",
      )
      .map((rows) => [for (final r in rows) TeamMemberDto.fromJoinedRow(r)]);

  Stream<List<WorkAssignmentDto>> watchActiveWorkAssignments() => _db
      .watch(
        'SELECT '
        'wa.id, wa.entity_type, wa.entity_id, wa.assignee_type, wa.user_id, wa.team_id, '
        'wa.is_primary, wa.is_active, wa.assigned_by, wa.assigned_at_utc, '
        't.code AS t_code, t.name AS t_name, t.team_type AS t_team_type, '
        't.email AS t_email, t.color AS t_color, t.leader_user_id AS t_leader_user_id, '
        'u.first_name AS u_first_name, u.last_name AS u_last_name, '
        'u.full_name AS u_full_name, u.username AS u_username, u.email AS u_email '
        'FROM work_assignments wa '
        'LEFT JOIN teams t ON CAST(wa.team_id AS TEXT) = t.id '
        'LEFT JOIN users u ON CAST(wa.user_id AS TEXT) = u.id '
        'WHERE COALESCE(wa.is_active, 1) = 1 '
        'ORDER BY wa.is_primary DESC, CAST(wa.id AS INTEGER) ASC',
      )
      .map((rows) => [for (final r in rows) WorkAssignmentDto.fromJoinedRow(r)]);

  Stream<List<LookupUserDto>> watchActiveUsers() => _db
      .watch(
        'SELECT * FROM users '
        'WHERE COALESCE(active, 1) = 1 '
        "ORDER BY LOWER(COALESCE(NULLIF(TRIM(full_name), ''), username, email, '')) ASC",
      )
      .map((rows) => [for (final r in rows) LookupUserDto.fromRow(r)]);

  /// Queries active work_assignments for a specific JOB_ORDER or SERVICE_ORDER joined with teams and users.
  Future<List<WorkAssignmentDto>> getOrderAssignments({
    required String entityType,
    required int entityId,
  }) async {
    final rows = await _db.getAll(
      'SELECT '
      'wa.id, wa.entity_type, wa.entity_id, wa.assignee_type, wa.user_id, wa.team_id, '
      'wa.is_primary, wa.is_active, wa.assigned_by, wa.assigned_at_utc, '
      't.code AS t_code, t.name AS t_name, t.team_type AS t_team_type, '
      't.email AS t_email, t.color AS t_color, t.leader_user_id AS t_leader_user_id, '
      'u.first_name AS u_first_name, u.last_name AS u_last_name, '
      'u.full_name AS u_full_name, u.username AS u_username, u.email AS u_email '
      'FROM work_assignments wa '
      'LEFT JOIN teams t ON CAST(wa.team_id AS TEXT) = t.id '
      'LEFT JOIN users u ON CAST(wa.user_id AS TEXT) = u.id '
      'WHERE UPPER(wa.entity_type) = UPPER(?) '
      'AND wa.entity_id = CAST(? AS INTEGER) '
      'AND COALESCE(wa.is_active, 1) = 1 '
      'ORDER BY wa.is_primary DESC, CAST(wa.id AS INTEGER) ASC',
      [entityType, entityId],
    );
    return [for (final r in rows) WorkAssignmentDto.fromJoinedRow(r)];
  }

  /// Resolves active teams and their teammates for a technician by numeric user ID or legacy shared team email.
  Future<List<UserTeamProfile>> getUserTeamsWithMembers({
    int? numericUserId,
    String? email,
  }) async {
    final cleanEmail = email?.trim().toLowerCase() ?? '';
    final uid = numericUserId ?? 0;

    /*
    final teamRows = await _db.getAll(
      'SELECT DISTINCT t.*, tm.role_in_team '
      'FROM teams t '
      'LEFT JOIN team_members tm '
      '  ON CAST(tm.team_id AS TEXT) = t.id '
      '  AND COALESCE(tm.is_active, 1) = 1 '
      'WHERE COALESCE(t.is_active, 1) = 1 '
      'AND ('
      '  (? > 0 AND tm.user_id = CAST(? AS INTEGER)) '
      '  OR (? > 0 AND t.leader_user_id = CAST(? AS INTEGER)) '
      "  OR (? != '' AND LOWER(COALESCE(t.email, '')) = ?)"
      ') '
      "ORDER BY LOWER(COALESCE(NULLIF(TRIM(t.name), ''), t.code, '')) ASC",
      [uid, uid, uid, uid, cleanEmail, cleanEmail],
    );
    */
    // Gene - Dec, 13, 2026: filter team_members by uid in JOIN ON so matching by leader or email never duplicates rows
    final teamRows = await _db.getAll(
      'SELECT t.*, tm.role_in_team '
      'FROM teams t '
      'LEFT JOIN team_members tm '
      '  ON CAST(tm.team_id AS TEXT) = t.id '
      '  AND COALESCE(tm.is_active, 1) = 1 '
      '  AND (? > 0 AND tm.user_id = CAST(? AS INTEGER)) '
      'WHERE COALESCE(t.is_active, 1) = 1 '
      'AND ('
      '  tm.user_id IS NOT NULL '
      '  OR (? > 0 AND t.leader_user_id = CAST(? AS INTEGER)) '
      "  OR (? != '' AND LOWER(COALESCE(t.email, '')) = ?)"
      ') '
      "ORDER BY LOWER(COALESCE(NULLIF(TRIM(t.name), ''), t.code, '')) ASC",
      [uid, uid, uid, uid, cleanEmail, cleanEmail],
    );

    if (teamRows.isEmpty) return const [];

    final memberRows = await _db.getAll(
      'SELECT '
      'tm.id, tm.team_id, tm.user_id, tm.role_in_team, tm.is_active, tm.joined_date, '
      'u.first_name AS u_first_name, u.last_name AS u_last_name, '
      'u.full_name AS u_full_name, u.username AS u_username, '
      'u.email AS u_email, u.access_level_id AS u_access_level_id, u.active AS u_active '
      'FROM team_members tm '
      'LEFT JOIN users u ON CAST(tm.user_id AS TEXT) = u.id '
      'WHERE COALESCE(tm.is_active, 1) = 1 '
      'ORDER BY '
      "CASE UPPER(COALESCE(tm.role_in_team, '')) "
      "WHEN 'LEAD' THEN 0 WHEN 'LEADER' THEN 0 WHEN 'MEMBER' THEN 1 ELSE 2 END, "
      "LOWER(COALESCE(NULLIF(TRIM(u.full_name), ''), u.username, u.email, '')) ASC",
    );

    final membersByTeamId = <int, List<TeamMemberView>>{};
    for (final r in memberRows) {
      final dto = TeamMemberDto.fromJoinedRow(r);
      membersByTeamId.putIfAbsent(dto.teamId, () => []).add(
            TeamMemberView(
              userId: dto.userId,
              displayName: dto.displayName,
              username: dto.user?.username ?? '',
              email: dto.user?.email ?? '',
              roleInTeam: dto.roleInTeam,
              isLeader: dto.roleInTeam.toUpperCase() == 'LEAD' ||
                  dto.roleInTeam.toUpperCase() == 'LEADER',
              isCurrentUser: uid > 0 && dto.userId == uid,
            ),
          );
    }

    return [
      for (final row in teamRows)
        () {
          final team = TeamDto.fromRow(row);
          final role = rowText(row['role_in_team'])?.trim();
          final resolvedRole = (role != null && role.isNotEmpty)
              ? role
              : (uid > 0 && team.leaderUserId == uid ? 'LEAD' : 'MEMBER');
          return UserTeamProfile(
            id: team.id,
            code: team.code,
            name: team.displayName,
            teamType: team.teamType,
            email: team.email,
            color: team.color,
            roleInTeam: resolvedRole,
            members: membersByTeamId[team.id] ?? const [],
          );
        }(),
    ];
  }

  /// Joins job_orders.assigned_team_id against teams.id using CAST(... AS TEXT).
  Future<TeamDto?> getTeamForJobOrder(int jobOrderId) async {
    final row = await _db.getOptional(
      'SELECT t.* FROM job_orders jo '
      'INNER JOIN teams t ON CAST(jo.assigned_team_id AS TEXT) = t.id '
      'WHERE jo.id = ? AND COALESCE(t.is_active, 1) = 1',
      [idText(jobOrderId)],
    );
    return row == null ? null : TeamDto.fromRow(row);
  }

  /// Joins service_orders.assigned_team_id against teams.id using CAST(... AS TEXT).
  Future<TeamDto?> getTeamForServiceOrder(int serviceOrderId) async {
    final row = await _db.getOptional(
      'SELECT t.* FROM service_orders so '
      'INNER JOIN teams t ON CAST(so.assigned_team_id AS TEXT) = t.id '
      'WHERE so.id = ? AND COALESCE(t.is_active, 1) = 1',
      [idText(serviceOrderId)],
    );
    return row == null ? null : TeamDto.fromRow(row);
  }
}
