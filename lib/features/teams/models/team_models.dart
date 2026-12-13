// Gene - Dec, 13, 2026: Immutable models, assignment filters, and team color contrast helpers for PowerSync v14 Teams and WorkAssignments.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/database/sql_values.dart';
import '../../../core/theme/app_theme.dart';

String formatTeamRoleLabel(String? role) {
  final clean = role?.trim().toUpperCase() ?? '';
  if (clean.isEmpty) return 'Member';
  return switch (clean) {
    'LEAD' || 'LEADER' => 'Lead',
    'MEMBER' => 'Member',
    'HELPER' => 'Helper',
    _ => clean[0] + clean.substring(1).toLowerCase(),
  };
}

/// Team membership summary returned inside POST /api/Auth/login and /refresh.
class UserTeamSummary {
  final int id;
  final String code;
  final String name;
  final String teamType;
  final String? email;
  final String? color;
  final String roleInTeam;

  const UserTeamSummary({
    required this.id,
    this.code = '',
    required this.name,
    this.teamType = '',
    this.email,
    this.color,
    this.roleInTeam = 'MEMBER',
  });

  String get displayName =>
      name.trim().isNotEmpty ? name.trim() : (code.trim().isNotEmpty ? code.trim() : 'Team #$id');

  String get roleLabel => formatTeamRoleLabel(roleInTeam);

  factory UserTeamSummary.fromJson(Map<String, dynamic> json) {
    return UserTeamSummary(
      id: rowInt(json['id']),
      code: (json['code'] ?? '').toString().trim(),
      name: (json['name'] ?? '').toString().trim(),
      teamType: (json['teamType'] ?? json['team_type'] ?? '').toString().trim(),
      email: _cleanOptionalText(json['email']),
      color: _cleanOptionalText(json['color']),
      roleInTeam: (json['roleInTeam'] ?? json['role_in_team'] ?? 'MEMBER')
          .toString()
          .trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'teamType': teamType,
        if (email != null) 'email': email,
        if (color != null) 'color': color,
        'roleInTeam': roleInTeam,
      };
}

class TeamDto {
  final int id;
  final String code;
  final String name;
  final String teamType;
  final String? description;
  final String? email;
  final int? leaderUserId;
  final String? color;
  final bool isActive;
  final String? createdBy;
  final String? createdDate;
  final String? modifiedBy;
  final String? modifiedDate;

  const TeamDto({
    required this.id,
    this.code = '',
    required this.name,
    this.teamType = '',
    this.description,
    this.email,
    this.leaderUserId,
    this.color,
    this.isActive = true,
    this.createdBy,
    this.createdDate,
    this.modifiedBy,
    this.modifiedDate,
  });

  String get displayName =>
      name.trim().isNotEmpty ? name.trim() : (code.trim().isNotEmpty ? code.trim() : 'Team #$id');

  factory TeamDto.fromRow(Map<String, Object?> row) => TeamDto(
        id: rowInt(row['id']),
        code: rowText(row['code'])?.trim() ?? '',
        name: rowText(row['name'])?.trim() ?? '',
        teamType: rowText(row['team_type'])?.trim() ?? '',
        description: _cleanOptionalText(row['description']),
        email: _cleanOptionalText(row['email']),
        leaderUserId: rowIntOrNull(row['leader_user_id']),
        color: _cleanOptionalText(row['color']),
        isActive: rowBool(row['is_active'], fallback: true),
        createdBy: _cleanOptionalText(row['created_by']),
        createdDate: _cleanOptionalText(row['created_date']),
        modifiedBy: _cleanOptionalText(row['modified_by']),
        modifiedDate: _cleanOptionalText(row['modified_date']),
      );
}

class LookupUserDto {
  final int id;
  final String firstName;
  final String lastName;
  final String fullName;
  final String username;
  final String email;
  final int? accessLevelId;
  final bool active;

  const LookupUserDto({
    required this.id,
    this.firstName = '',
    this.lastName = '',
    this.fullName = '',
    this.username = '',
    this.email = '',
    this.accessLevelId,
    this.active = true,
  });

  String get displayName {
    if (fullName.trim().isNotEmpty) return fullName.trim();
    final combined = '${firstName.trim()} ${lastName.trim()}'.trim();
    if (combined.isNotEmpty) return combined;
    if (username.trim().isNotEmpty) return username.trim();
    if (email.trim().isNotEmpty) return email.trim();
    return 'User #$id';
  }

  factory LookupUserDto.fromRow(Map<String, Object?> row) => LookupUserDto(
        id: rowInt(row['id']),
        firstName: rowText(row['first_name'])?.trim() ?? '',
        lastName: rowText(row['last_name'])?.trim() ?? '',
        fullName: rowText(row['full_name'])?.trim() ?? '',
        username: rowText(row['username'])?.trim() ?? '',
        email: rowText(row['email'])?.trim() ?? '',
        accessLevelId: rowIntOrNull(row['access_level_id']),
        active: rowBool(row['active'], fallback: true),
      );
}

class TeamMemberDto {
  final int id;
  final int teamId;
  final int userId;
  final String roleInTeam;
  final bool isActive;
  final String? joinedDate;
  final LookupUserDto? user;

  const TeamMemberDto({
    required this.id,
    required this.teamId,
    required this.userId,
    this.roleInTeam = 'MEMBER',
    this.isActive = true,
    this.joinedDate,
    this.user,
  });

  String get displayName => user?.displayName ?? 'User #$userId';

  String get roleLabel => formatTeamRoleLabel(roleInTeam);

  factory TeamMemberDto.fromJoinedRow(Map<String, Object?> row) {
    final uid = rowInt(row['user_id']);
    final hasUserFields = row['u_full_name'] != null ||
        row['u_first_name'] != null ||
        row['u_last_name'] != null ||
        row['u_username'] != null ||
        row['u_email'] != null;
    final user = hasUserFields
        ? LookupUserDto(
            id: uid,
            firstName: rowText(row['u_first_name'])?.trim() ?? '',
            lastName: rowText(row['u_last_name'])?.trim() ?? '',
            fullName: rowText(row['u_full_name'])?.trim() ?? '',
            username: rowText(row['u_username'])?.trim() ?? '',
            email: rowText(row['u_email'])?.trim() ?? '',
            accessLevelId: rowIntOrNull(row['u_access_level_id']),
            active: rowBool(row['u_active'], fallback: true),
          )
        : null;
    return TeamMemberDto(
      id: rowInt(row['id']),
      teamId: rowInt(row['team_id']),
      userId: uid,
      roleInTeam: (rowText(row['role_in_team']) ?? 'MEMBER').trim(),
      isActive: rowBool(row['is_active'], fallback: true),
      joinedDate: _cleanOptionalText(row['joined_date']),
      user: user,
    );
  }
}

class WorkAssignmentDto {
  final int id;
  final String entityType;
  final int entityId;
  final String assigneeType;
  final int? userId;
  final int? teamId;
  final bool isPrimary;
  final bool isActive;
  final String? assignedBy;
  final String? assignedAtUtc;
  final String? teamCode;
  final String? teamName;
  final String? teamType;
  final String? teamEmail;
  final String? teamColor;
  final int? teamLeaderUserId;
  final String? userFirstName;
  final String? userLastName;
  final String? userFullName;
  final String? userName;
  final String? userEmail;

  const WorkAssignmentDto({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.assigneeType,
    this.userId,
    this.teamId,
    this.isPrimary = false,
    this.isActive = true,
    this.assignedBy,
    this.assignedAtUtc,
    this.teamCode,
    this.teamName,
    this.teamType,
    this.teamEmail,
    this.teamColor,
    this.teamLeaderUserId,
    this.userFirstName,
    this.userLastName,
    this.userFullName,
    this.userName,
    this.userEmail,
  });

  bool get isTeam => assigneeType.toUpperCase() == 'TEAM';
  bool get isUser => assigneeType.toUpperCase() == 'USER';

  String get resolvedTeamName {
    final name = teamName?.trim() ?? '';
    if (name.isNotEmpty) return name;
    final code = teamCode?.trim() ?? '';
    if (code.isNotEmpty) return code;
    return teamId != null ? 'Team #$teamId' : 'Team';
  }

  String get resolvedUserName {
    if ((userFullName?.trim() ?? '').isNotEmpty) return userFullName!.trim();
    final combined = '${userFirstName?.trim() ?? ''} ${userLastName?.trim() ?? ''}'.trim();
    if (combined.isNotEmpty) return combined;
    if ((userName?.trim() ?? '').isNotEmpty) return userName!.trim();
    if ((userEmail?.trim() ?? '').isNotEmpty) return userEmail!.trim();
    return userId != null ? 'User #$userId' : 'Technician';
  }

  factory WorkAssignmentDto.fromJoinedRow(Map<String, Object?> row) =>
      WorkAssignmentDto(
        id: rowInt(row['id']),
        entityType: (rowText(row['entity_type']) ?? '').trim().toUpperCase(),
        entityId: rowInt(row['entity_id']),
        assigneeType:
            (rowText(row['assignee_type']) ?? '').trim().toUpperCase(),
        userId: rowIntOrNull(row['user_id']),
        teamId: rowIntOrNull(row['team_id']),
        isPrimary: rowBool(row['is_primary']),
        isActive: rowBool(row['is_active'], fallback: true),
        assignedBy: _cleanOptionalText(row['assigned_by']),
        assignedAtUtc: _cleanOptionalText(row['assigned_at_utc']),
        teamCode: _cleanOptionalText(row['t_code']),
        teamName: _cleanOptionalText(row['t_name']),
        teamType: _cleanOptionalText(row['t_team_type']),
        teamEmail: _cleanOptionalText(row['t_email']),
        teamColor: _cleanOptionalText(row['t_color']),
        teamLeaderUserId: rowIntOrNull(row['t_leader_user_id']),
        userFirstName: _cleanOptionalText(row['u_first_name']),
        userLastName: _cleanOptionalText(row['u_last_name']),
        userFullName: _cleanOptionalText(row['u_full_name']),
        userName: _cleanOptionalText(row['u_username']),
        userEmail: _cleanOptionalText(row['u_email']),
      );
}

class TeamMemberView {
  final int userId;
  final String displayName;
  final String username;
  final String email;
  final String roleInTeam;
  final bool isLeader;
  final bool isCurrentUser;

  const TeamMemberView({
    required this.userId,
    required this.displayName,
    this.username = '',
    this.email = '',
    this.roleInTeam = 'MEMBER',
    this.isLeader = false,
    this.isCurrentUser = false,
  });

  String get roleLabel => formatTeamRoleLabel(roleInTeam);
}

class UserTeamProfile {
  final int id;
  final String code;
  final String name;
  final String teamType;
  final String? email;
  final String? color;
  final String roleInTeam;
  final List<TeamMemberView> members;

  const UserTeamProfile({
    required this.id,
    this.code = '',
    required this.name,
    this.teamType = '',
    this.email,
    this.color,
    this.roleInTeam = 'MEMBER',
    this.members = const [],
  });

  String get displayName =>
      name.trim().isNotEmpty ? name.trim() : (code.trim().isNotEmpty ? code.trim() : 'Team #$id');

  String get roleLabel => formatTeamRoleLabel(roleInTeam);
}

class ResolvedAssignee {
  final String assigneeType;
  final bool isPrimary;
  final int? teamId;
  final String? teamCode;
  final String? teamName;
  final String? teamType;
  final String? teamColor;
  final String? teamEmail;
  final List<TeamMemberView> teamMembers;
  final int? userId;
  final String? userName;
  final String? userEmail;
  final bool isCurrentUser;
  final bool isFallback;

  const ResolvedAssignee({
    required this.assigneeType,
    this.isPrimary = false,
    this.teamId,
    this.teamCode,
    this.teamName,
    this.teamType,
    this.teamColor,
    this.teamEmail,
    this.teamMembers = const [],
    this.userId,
    this.userName,
    this.userEmail,
    this.isCurrentUser = false,
    this.isFallback = false,
  });

  bool get isTeam => assigneeType == 'TEAM';
  bool get isUser => assigneeType == 'USER';

  String get badgeLabel {
    if (isTeam) {
      final cleanName = teamName?.trim() ?? '';
      if (cleanName.isNotEmpty) return cleanName;
      final cleanCode = teamCode?.trim() ?? '';
      if (cleanCode.isNotEmpty) return cleanCode;
      return teamId != null ? 'Team #$teamId' : 'Team';
    }
    if (isCurrentUser) return 'Assigned to me';
    final cleanUser = userName?.trim() ?? '';
    if (cleanUser.isNotEmpty) return cleanUser;
    final cleanEmail = userEmail?.trim() ?? '';
    if (cleanEmail.isNotEmpty) return cleanEmail;
    return userId != null ? 'User #$userId' : 'Assigned';
  }

  String get detailLabel {
    if (isTeam) return badgeLabel;
    final cleanUser = userName?.trim() ?? '';
    if (cleanUser.isNotEmpty) return cleanUser;
    final cleanEmail = userEmail?.trim() ?? '';
    if (cleanEmail.isNotEmpty) return cleanEmail;
    return isCurrentUser ? 'Assigned to me' : 'Technician';
  }
}

class OrderAssignmentSummary {
  final List<ResolvedAssignee> assignees;

  const OrderAssignmentSummary({this.assignees = const []});

  ResolvedAssignee? get primary => assignees.isEmpty ? null : assignees.first;
  int get extraCount => assignees.length > 1 ? assignees.length - 1 : 0;
  bool get isEmpty => assignees.isEmpty;
  bool get hasTeamAssignment => assignees.any((a) => a.isTeam);
  bool get hasDirectUserAssignment => assignees.any((a) => a.isUser);
  bool matchesTeam(int teamId) =>
      assignees.any((a) => a.isTeam && a.teamId == teamId);
}

enum AssignmentFilterKind {
  all,
  direct,
  team,
  specificTeam,
}

class AssignmentFilter {
  final AssignmentFilterKind kind;
  final int? teamId;

  const AssignmentFilter._(this.kind, [this.teamId]);

  const AssignmentFilter.all() : this._(AssignmentFilterKind.all);
  const AssignmentFilter.direct() : this._(AssignmentFilterKind.direct);
  const AssignmentFilter.team() : this._(AssignmentFilterKind.team);
  const AssignmentFilter.specificTeam(int teamId)
      : this._(AssignmentFilterKind.specificTeam, teamId);

  bool matches(OrderAssignmentSummary summary) {
    return switch (kind) {
      AssignmentFilterKind.all => true,
      AssignmentFilterKind.direct => summary.hasDirectUserAssignment,
      AssignmentFilterKind.team => summary.hasTeamAssignment,
      AssignmentFilterKind.specificTeam =>
        teamId != null && summary.matchesTeam(teamId!),
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AssignmentFilter &&
          other.kind == kind &&
          other.teamId == teamId;

  @override
  int get hashCode => Object.hash(kind, teamId);
}

String? _cleanOptionalText(Object? raw) {
  final s = raw?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

/// Parses #RGB, #RRGGBB, or #AARRGGBB hex strings into a Color, falling back on invalid input.
Color parseTeamColor(String? hex, {Color fallback = AppTheme.info}) {
  final raw = hex?.trim() ?? '';
  if (raw.isEmpty) return fallback;
  var cleaned = raw.startsWith('#') ? raw.substring(1) : raw;
  if (cleaned.startsWith('0x') || cleaned.startsWith('0X')) {
    cleaned = cleaned.substring(2);
  }
  if (cleaned.length == 3) {
    cleaned = cleaned.split('').map((c) => '$c$c').join();
  }
  if (cleaned.length == 6) {
    cleaned = 'FF$cleaned';
  }
  if (cleaned.length != 8) return fallback;
  final parsed = int.tryParse(cleaned, radix: 16);
  return parsed == null ? fallback : Color(parsed);
}

class TeamBadgeColors {
  final Color base;
  final Color background;
  final Color border;
  final Color ink;

  const TeamBadgeColors({
    required this.base,
    required this.background,
    required this.border,
    required this.ink,
  });
}

TeamBadgeColors teamBadgeColors(BuildContext context, String? hex) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final base = parseTeamColor(hex, fallback: AppTheme.info);
  final surface = isDark ? AppTheme.darkCard : AppTheme.lightCard;
  final bg = Color.lerp(surface, base, isDark ? 0.22 : 0.14)!;
  final border = Color.lerp(surface, base, isDark ? 0.50 : 0.36)!;
  final ink = _wcagContrastInk(base, bg, isDark: isDark);
  return TeamBadgeColors(
    base: base,
    background: bg,
    border: border,
    ink: ink,
  );
}

Color _wcagContrastInk(Color base, Color bg, {required bool isDark}) {
  final hsl = HSLColor.fromColor(base);
  if (isDark) {
    for (var l = math.max(hsl.lightness, 0.58); l <= 0.94; l += 0.04) {
      final candidate = hsl.withLightness(l).withSaturation(
            math.min(hsl.saturation, 0.85),
          ).toColor();
      if (_contrastRatio(candidate, bg) >= 4.6) return candidate;
    }
    return const Color(0xFFF4F1EA);
  }
  for (var l = math.min(hsl.lightness, 0.45); l >= 0.14; l -= 0.04) {
    final candidate = hsl.withLightness(l).toColor();
    if (_contrastRatio(candidate, bg) >= 4.6) return candidate;
  }
  return AppTheme.darkSlate;
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = fg.computeLuminance();
  final l2 = bg.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}
