// Gene - Dec, 13, 2026: Reactive store for v14 teams, teammates, and work_assignments with auth.teams fallback.
import 'dart:async';

import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/database/daos/teams_dao.dart';
/*
import '../../auth/models/user_model.dart';
*/
import '../../auth/signals/auth_signals.dart';
import '../models/team_models.dart';

class TeamsSignals {
  final TeamsDao? _dao;
  final AuthSignals _authSignals;

  final activeTeams = signal<List<TeamDto>>(const []);
  final teamMembers = signal<List<TeamMemberDto>>(const []);
  final workAssignments = signal<List<WorkAssignmentDto>>(const []);
  final users = signal<List<LookupUserDto>>(const []);

  final List<StreamSubscription<dynamic>> _subs = [];
  bool _disposed = false;

  TeamsSignals([TeamsDao? dao, AuthSignals? authSignals])
      : _dao = dao,
        _authSignals = authSignals ?? AuthSignals.instance {
    if (_dao != null) {
      _subs.add(_dao.watchActiveTeams().listen(
            (rows) {
              if (!_disposed) activeTeams.value = rows;
            },
            onError: (_) {},
          ));
      _subs.add(_dao.watchActiveTeamMembersWithUsers().listen(
            (rows) {
              if (!_disposed) teamMembers.value = rows;
            },
            onError: (_) {},
          ));
      _subs.add(_dao.watchActiveWorkAssignments().listen(
            (rows) {
              if (!_disposed) workAssignments.value = rows;
            },
            onError: (_) {},
          ));
      _subs.add(_dao.watchActiveUsers().listen(
            (rows) {
              if (!_disposed) users.value = rows;
            },
            onError: (_) {},
          ));
    }
  }

  late final ReadonlySignal<Map<int, TeamDto>> teamsById = computed(() => {
        for (final t in activeTeams.value) t.id: t,
      });

  late final ReadonlySignal<Map<String, TeamDto>> teamsByEmail = computed(() {
    final map = <String, TeamDto>{};
    for (final t in activeTeams.value) {
      final email = t.email?.trim().toLowerCase() ?? '';
      if (email.isNotEmpty) map[email] = t;
    }
    return map;
  });

  late final ReadonlySignal<Map<int, LookupUserDto>> usersById = computed(() => {
        for (final u in users.value) u.id: u,
      });

  late final ReadonlySignal<Map<String, LookupUserDto>> usersByEmail =
      computed(() {
    final map = <String, LookupUserDto>{};
    for (final u in users.value) {
      final email = u.email.trim().toLowerCase();
      if (email.isNotEmpty) map[email] = u;
    }
    return map;
  });

  late final ReadonlySignal<Map<int, List<TeamMemberView>>> membersByTeamId =
      computed(() {
    final user = _authSignals.currentUser.value;
    final uid = user?.effectiveNumericUserId ?? 0;
    final userEmail = user?.email.trim().toLowerCase() ?? '';
    final lookupUsers = usersById.value;
    final map = <int, List<TeamMemberView>>{};

    for (final m in teamMembers.value) {
      final lookupUser = m.user ?? lookupUsers[m.userId];
      final memberEmail = lookupUser?.email.trim().toLowerCase() ?? '';
      final isMe = (uid > 0 && m.userId == uid) ||
          (userEmail.isNotEmpty && memberEmail == userEmail);
      final displayName = lookupUser?.displayName ?? m.displayName;
      final view = TeamMemberView(
        userId: m.userId,
        displayName: displayName,
        username: lookupUser?.username ?? '',
        email: lookupUser?.email ?? '',
        roleInTeam: m.roleInTeam,
        isLeader: m.roleInTeam.toUpperCase() == 'LEAD' ||
            m.roleInTeam.toUpperCase() == 'LEADER',
        isCurrentUser: isMe,
      );
      map.putIfAbsent(m.teamId, () => []).add(view);
    }
    return map;
  });

  late final ReadonlySignal<Map<String, List<WorkAssignmentDto>>>
      assignmentsByOrderKey = computed(() {
    final map = <String, List<WorkAssignmentDto>>{};
    for (final wa in workAssignments.value) {
      final key = '${wa.entityType.toUpperCase()}:${wa.entityId}';
      map.putIfAbsent(key, () => []).add(wa);
    }
    return map;
  });

  /// Active teams for the signed-in user from synced CDC tables, with auth.teams fallback before initial sync.
  late final ReadonlySignal<List<UserTeamProfile>> myTeams = computed(() {
    final user = _authSignals.currentUser.value;
    if (user == null) return const [];

    final uid = user.effectiveNumericUserId;
    final email = user.email.trim().toLowerCase();
    final syncedTeams = teamsById.value;
    final membersMap = membersByTeamId.value;

    final authRoleByTeamId = <int, String>{
      for (final t in user.teams) t.id: t.roleInTeam,
    };

    final resolved = <int, UserTeamProfile>{};

    // First collect memberships from synced team_members rows.
    for (final tm in teamMembers.value) {
      if (uid <= 0 || tm.userId != uid) continue;
      final t = syncedTeams[tm.teamId];
      if (t == null) continue;
      resolved[t.id] = UserTeamProfile(
        id: t.id,
        code: t.code,
        name: t.displayName,
        teamType: t.teamType,
        email: t.email,
        color: t.color,
        roleInTeam: tm.roleInTeam,
        members: membersMap[t.id] ?? const [],
      );
    }

    // Also include synced teams where the user is leader or legacy shared email matches.
    for (final t in activeTeams.value) {
      if (resolved.containsKey(t.id)) continue;
      final isLeader = uid > 0 && t.leaderUserId == uid;
      final isSharedEmail =
          email.isNotEmpty && (t.email?.trim().toLowerCase() ?? '') == email;
      if (!isLeader && !isSharedEmail) continue;
      resolved[t.id] = UserTeamProfile(
        id: t.id,
        code: t.code,
        name: t.displayName,
        teamType: t.teamType,
        email: t.email,
        color: t.color,
        roleInTeam: authRoleByTeamId[t.id] ?? (isLeader ? 'LEAD' : 'MEMBER'),
        members: membersMap[t.id] ?? const [],
      );
    }

    // Fall back to auth.teams when offline before initial PowerSync checkpoint finishes.
    for (final t in user.teams) {
      if (resolved.containsKey(t.id)) continue;
      final synced = syncedTeams[t.id];
      resolved[t.id] = UserTeamProfile(
        id: t.id,
        code: synced?.code.isNotEmpty == true ? synced!.code : t.code,
        name: synced != null ? synced.displayName : t.displayName,
        teamType:
            synced?.teamType.isNotEmpty == true ? synced!.teamType : t.teamType,
        email: synced?.email ?? t.email,
        color: synced?.color ?? t.color,
        roleInTeam: t.roleInTeam,
        members: membersMap[t.id] ?? const [],
      );
    }

    final list = resolved.values.toList()
      ..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
    return list;
  });

  late final ReadonlySignal<Set<int>> myTeamIds = computed(
    () => {for (final t in myTeams.value) t.id},
  );

  late final ReadonlySignal<Set<String>> myTeamEmails = computed(() {
    final emails = <String>{};
    for (final t in myTeams.value) {
      final email = t.email?.trim().toLowerCase() ?? '';
      if (email.isNotEmpty) emails.add(email);
    }
    return emails;
  });

  OrderAssignmentSummary resolveOrderAssignment({
    required String entityType,
    required int entityId,
    int? assignedTeamId,
    String? assignedEmail,
  }) {
    final user = _authSignals.currentUser.value;
    final uid = user?.effectiveNumericUserId ?? 0;
    final currentEmail = user?.email.trim().toLowerCase() ?? '';

    final syncedTeams = teamsById.value;
    final teamEmailsMap = teamsByEmail.value;
    final authTeamsById = <int, UserTeamSummary>{
      for (final t in user?.teams ?? const <UserTeamSummary>[]) t.id: t,
    };
    final authTeamsByEmail = <String, UserTeamSummary>{
      for (final t in user?.teams ?? const <UserTeamSummary>[])
        if ((t.email?.trim().toLowerCase() ?? '').isNotEmpty)
          t.email!.trim().toLowerCase(): t,
    };
    final membersMap = membersByTeamId.value;
    final usersIdMap = usersById.value;
    final usersEmailMap = usersByEmail.value;

    final key = '${entityType.toUpperCase()}:$entityId';
    final rows = assignmentsByOrderKey.value[key] ?? const [];

    if (rows.isNotEmpty) {
      final resolved = <ResolvedAssignee>[];
      for (final wa in rows) {
        if (wa.isTeam && wa.teamId != null && wa.teamId! > 0) {
          final team = syncedTeams[wa.teamId!];
          final authTeam = authTeamsById[wa.teamId!];
          resolved.add(
            ResolvedAssignee(
              assigneeType: 'TEAM',
              isPrimary: wa.isPrimary,
              teamId: wa.teamId,
              teamCode: team?.code ?? wa.teamCode ?? authTeam?.code,
              teamName: team?.displayName ??
                  (wa.teamName?.trim().isNotEmpty == true
                      ? wa.teamName!.trim()
                      : authTeam?.displayName ?? wa.resolvedTeamName),
              teamType: team?.teamType ?? wa.teamType ?? authTeam?.teamType,
              teamColor: team?.color ?? wa.teamColor ?? authTeam?.color,
              teamEmail: team?.email ?? wa.teamEmail ?? authTeam?.email,
              teamMembers: membersMap[wa.teamId!] ?? const [],
            ),
          );
          continue;
        }

        if (wa.userId != null && wa.userId! > 0) {
          final lookupUser = usersIdMap[wa.userId!];
          final resolvedEmail =
              lookupUser?.email.trim() ?? wa.userEmail?.trim();
          final emailMatch = currentEmail.isNotEmpty &&
              (resolvedEmail?.toLowerCase() ?? '') == currentEmail;
          final isMe = (uid > 0 && wa.userId == uid) || emailMatch;
          final displayName = lookupUser?.displayName ??
              (wa.resolvedUserName != 'User #${wa.userId}'
                  ? wa.resolvedUserName
                  : (isMe ? (user?.fullName ?? 'Me') : wa.resolvedUserName));
          resolved.add(
            ResolvedAssignee(
              assigneeType: 'USER',
              isPrimary: wa.isPrimary,
              userId: wa.userId,
              userName: displayName,
              userEmail: resolvedEmail ?? (isMe ? user?.email : null),
              isCurrentUser: isMe,
            ),
          );
        }
      }
      if (resolved.isNotEmpty) {
        return OrderAssignmentSummary(assignees: resolved);
      }
    }

    // Legacy fallback when no work_assignments row exists yet.
    if (assignedTeamId != null && assignedTeamId > 0) {
      final team = syncedTeams[assignedTeamId];
      final authTeam = authTeamsById[assignedTeamId];
      return OrderAssignmentSummary(
        assignees: [
          ResolvedAssignee(
            assigneeType: 'TEAM',
            isPrimary: true,
            teamId: assignedTeamId,
            teamCode: team?.code ?? authTeam?.code,
            teamName:
                team?.displayName ?? authTeam?.displayName ?? 'Team #$assignedTeamId',
            teamType: team?.teamType ?? authTeam?.teamType,
            teamColor: team?.color ?? authTeam?.color,
            teamEmail: team?.email ?? authTeam?.email,
            teamMembers: membersMap[assignedTeamId] ?? const [],
            isFallback: true,
          ),
        ],
      );
    }

    final cleanAssigned = assignedEmail?.trim() ?? '';
    final lowerAssigned = cleanAssigned.toLowerCase();
    if (lowerAssigned.isNotEmpty) {
      final matchedTeam = teamEmailsMap[lowerAssigned];
      final matchedAuthTeam = authTeamsByEmail[lowerAssigned];
      if (matchedTeam != null || matchedAuthTeam != null) {
        final tid = matchedTeam?.id ?? matchedAuthTeam!.id;
        return OrderAssignmentSummary(
          assignees: [
            ResolvedAssignee(
              assigneeType: 'TEAM',
              isPrimary: true,
              teamId: tid,
              teamCode: matchedTeam?.code ?? matchedAuthTeam?.code,
              teamName:
                  matchedTeam?.displayName ?? matchedAuthTeam?.displayName,
              teamType: matchedTeam?.teamType ?? matchedAuthTeam?.teamType,
              teamColor: matchedTeam?.color ?? matchedAuthTeam?.color,
              teamEmail: matchedTeam?.email ?? matchedAuthTeam?.email,
              teamMembers: membersMap[tid] ?? const [],
              isFallback: true,
            ),
          ],
        );
      }

      final matchedUser = usersEmailMap[lowerAssigned];
      final isMe = currentEmail.isNotEmpty && lowerAssigned == currentEmail;
      return OrderAssignmentSummary(
        assignees: [
          ResolvedAssignee(
            assigneeType: 'USER',
            isPrimary: true,
            userId: matchedUser?.id ?? (isMe ? uid : null),
            userName: matchedUser?.displayName ??
                (isMe ? user?.fullName : cleanAssigned),
            userEmail: cleanAssigned,
            isCurrentUser: isMe,
            isFallback: true,
          ),
        ],
      );
    }

    return const OrderAssignmentSummary();
  }

  /// Checks whether an order is assigned directly, by team, or through active work_assignments.
  bool isOrderAssignedToCurrentUser({
    required String entityType,
    required int entityId,
    int? assignedTeamId,
    String? assignedEmail,
    String? userEmail,
    int? numericUserId,
  }) {
    final user = _authSignals.currentUser.value;
    final cleanEmail =
        (userEmail ?? user?.email ?? '').trim().toLowerCase();
    final uid = numericUserId ?? user?.effectiveNumericUserId ?? 0;

    final lowerAssigned = assignedEmail?.trim().toLowerCase() ?? '';
    if (cleanEmail.isNotEmpty && lowerAssigned == cleanEmail) {
      return true;
    }

    final teamIds = myTeamIds.value;
    if (assignedTeamId != null &&
        assignedTeamId > 0 &&
        teamIds.contains(assignedTeamId)) {
      return true;
    }

    if (lowerAssigned.isNotEmpty && myTeamEmails.value.contains(lowerAssigned)) {
      return true;
    }

    final key = '${entityType.toUpperCase()}:$entityId';
    final rows = assignmentsByOrderKey.value[key] ?? const [];
    for (final wa in rows) {
      if (wa.isUser && wa.userId != null && wa.userId! > 0) {
        if (uid > 0 && wa.userId == uid) return true;
        final lookupEmail = usersById.value[wa.userId!]?.email.trim().toLowerCase() ??
            wa.userEmail?.trim().toLowerCase() ??
            '';
        if (cleanEmail.isNotEmpty && lookupEmail == cleanEmail) return true;
      }
      if (wa.isTeam && wa.teamId != null && teamIds.contains(wa.teamId)) {
        return true;
      }
    }

    return false;
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
  }
}
