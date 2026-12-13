// Gene - Dec, 13, 2026: Offline-first widgets for v14 Teams & WorkAssignments badges, filters, detail view, and profile section.
import 'package:flutter/material.dart';

import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../models/team_models.dart';

/// Compact pill showing primary Team or direct assignee on JO/SO list and history rows, plus "+N" for co-assignees.
class AssignmentBadge extends StatelessWidget {
  final OrderAssignmentSummary summary;

  const AssignmentBadge({
    super.key,
    required this.summary,
  });

  @override
  Widget build(BuildContext context) {
    final primary = summary.primary;
    if (primary == null) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final secondaryInk = AppTheme.secondaryInkOf(context);
    final hairline = AppTheme.hairlineOf(context);

    final Color bg;
    final Color border;
    final Color ink;
    final IconData icon;

    if (primary.isTeam) {
      final palette = teamBadgeColors(context, primary.teamColor);
      bg = palette.background;
      border = palette.border;
      ink = palette.ink;
      icon = Icons.groups_rounded;
    } else if (primary.isCurrentUser) {
      bg = AppTheme.fillOf(context);
      border = hairline;
      ink = AppTheme.inkOf(context);
      icon = Icons.person_outline_rounded;
    } else {
      bg = isDark
          ? Color.lerp(AppTheme.darkCard, AppTheme.infoInkDark, 0.20)!
          : AppTheme.infoSubtle;
      border = isDark
          ? Color.lerp(AppTheme.darkCard, AppTheme.infoInkDark, 0.45)!
          : Color.lerp(AppTheme.lightCard, AppTheme.infoInk, 0.32)!;
      ink = AppTheme.infoInkOf(context);
      icon = Icons.person_outline_rounded;
    }

    final extraCount = summary.extraCount;

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: ink),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  primary.badgeLabel,
                  style: context.text.labelSmall!.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        if (extraCount > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: AppTheme.fillOf(context),
              borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
              border: Border.all(color: hairline),
            ),
            child: Text(
              '+$extraCount',
              style: context.text.labelSmall!.copyWith(
                color: secondaryInk,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}

/// Horizontal chip bar to filter JO/SO queues by All, Direct, Team, or a specific team.
class AssignmentFilterBar extends StatelessWidget {
  final AssignmentFilter selected;
  final List<UserTeamProfile> teams;
  final ValueChanged<AssignmentFilter> onSelected;
  final EdgeInsetsGeometry padding;

  const AssignmentFilterBar({
    super.key,
    required this.selected,
    required this.teams,
    required this.onSelected,
    this.padding = const EdgeInsets.fromLTRB(16, 0, 16, 8),
  });

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      ChoiceChip(
        key: const Key('assignment_filter_all'),
        label: const Text('All'),
        selected: selected.kind == AssignmentFilterKind.all,
        onSelected: (_) => onSelected(const AssignmentFilter.all()),
      ),
      ChoiceChip(
        key: const Key('assignment_filter_direct'),
        label: const Text('Direct'),
        selected: selected.kind == AssignmentFilterKind.direct,
        onSelected: (_) => onSelected(const AssignmentFilter.direct()),
      ),
      ChoiceChip(
        key: const Key('assignment_filter_team'),
        label: const Text('Team'),
        selected: selected.kind == AssignmentFilterKind.team,
        onSelected: (_) => onSelected(const AssignmentFilter.team()),
      ),
      if (teams.length > 1)
        for (final team in teams)
          ChoiceChip(
            key: Key('assignment_filter_team_${team.id}'),
            avatar: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: parseTeamColor(team.color),
                shape: BoxShape.circle,
              ),
            ),
            label: Text(team.displayName),
            selected: selected.kind == AssignmentFilterKind.specificTeam &&
                selected.teamId == team.id,
            onSelected: (_) =>
                onSelected(AssignmentFilter.specificTeam(team.id)),
          ),
    ];

    return Padding(
      padding: padding,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              chips[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Detail screen card listing all active assignees from work_assignments, with team members and legacy fallback.
class AssignedToSection extends StatefulWidget {
  final OrderAssignmentSummary summary;

  const AssignedToSection({
    super.key,
    required this.summary,
  });

  @override
  State<AssignedToSection> createState() => _AssignedToSectionState();
}

class _AssignedToSectionState extends State<AssignedToSection> {
  final Set<int> _collapsedTeamIds = <int>{};

  @override
  Widget build(BuildContext context) {
    final secondaryInk = AppTheme.secondaryInkOf(context);
    final hairline = AppTheme.hairlineOf(context);
    final assignees = widget.summary.assignees;

    return Container(
      key: const Key('assigned_to_section'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.cardOf(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        border: Border.all(color: hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.assignment_ind_outlined,
                size: 20,
                color: secondaryInk,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'ASSIGNED TO',
                  style: context.text.labelMedium!.copyWith(
                    color: secondaryInk,
                  ),
                ),
              ),
              if (assignees.length > 1)
                Text(
                  '${assignees.length} assignees',
                  style: context.text.labelSmall!.copyWith(color: secondaryInk),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (assignees.isEmpty)
            Text(
              'No active assignee recorded yet',
              style: context.text.bodyMedium!.copyWith(color: secondaryInk),
            )
          else
            for (var i = 0; i < assignees.length; i++) ...[
              if (i > 0) Divider(height: 20, color: hairline),
              _buildAssigneeTile(
                context,
                assignees[i],
                showPrimaryTag: assignees.length > 1 && assignees[i].isPrimary,
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildAssigneeTile(
    BuildContext context,
    ResolvedAssignee assignee, {
    required bool showPrimaryTag,
  }) {
    final secondaryInk = AppTheme.secondaryInkOf(context);
    final hairline = AppTheme.hairlineOf(context);

    if (assignee.isTeam) {
      final palette = teamBadgeColors(context, assignee.teamColor);
      final tid = assignee.teamId ?? -1;
      final hasMembers = assignee.teamMembers.isNotEmpty;
      final isExpanded = !_collapsedTeamIds.contains(tid);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: hasMembers
                ? () {
                    setState(() {
                      if (_collapsedTeamIds.contains(tid)) {
                        _collapsedTeamIds.remove(tid);
                      } else {
                        _collapsedTeamIds.add(tid);
                      }
                    });
                  }
                : null,
            borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppTheme.minTarget),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: palette.background,
                      borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
                      border: Border.all(color: palette.border),
                    ),
                    child: Icon(
                      Icons.groups_rounded,
                      size: 20,
                      color: palette.ink,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              assignee.detailLabel,
                              style: context.text.titleSmall,
                            ),
                            if (assignee.teamType?.isNotEmpty == true)
                              _RoleStamp(
                                label: assignee.teamType!,
                                background: palette.background,
                                border: palette.border,
                                ink: palette.ink,
                              ),
                            if (showPrimaryTag)
                              _RoleStamp(
                                label: 'Primary',
                                background: AppTheme.fillOf(context),
                                border: hairline,
                                ink: secondaryInk,
                              ),
                          ],
                        ),
                        if (hasMembers)
                          Text(
                            '${assignee.teamMembers.length} active '
                            '${assignee.teamMembers.length == 1 ? 'member' : 'members'}',
                            style: context.text.bodySmall,
                          )
                        else if (assignee.teamEmail?.isNotEmpty == true)
                          Text(
                            assignee.teamEmail!,
                            style: context.text.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  if (hasMembers)
                    Icon(
                      isExpanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 24,
                      color: secondaryInk,
                    ),
                ],
              ),
            ),
          ),
          if (hasMembers && isExpanded) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.fillOf(context),
                borderRadius: BorderRadius.circular(AppTheme.radiusInput),
                border: Border.all(color: hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var m = 0; m < assignee.teamMembers.length; m++) ...[
                    if (m > 0) const SizedBox(height: 6),
                    _TeamMemberRow(member: assignee.teamMembers[m]),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    }

    final displayName = assignee.detailLabel;
    final subLine = assignee.userEmail?.trim().isNotEmpty == true &&
            assignee.userEmail!.trim() != displayName
        ? assignee.userEmail!.trim()
        : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: AppTheme.fillOf(context),
            borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
            border: Border.all(color: hairline),
          ),
          child: Icon(
            Icons.person_outline_rounded,
            size: 20,
            color: AppTheme.inkOf(context),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(displayName, style: context.text.titleSmall),
                  if (assignee.isCurrentUser)
                    _RoleStamp(
                      label: 'You',
                      background: AppTheme.fillOf(context),
                      border: hairline,
                      ink: AppTheme.inkOf(context),
                    ),
                  if (showPrimaryTag)
                    _RoleStamp(
                      label: 'Primary',
                      background: AppTheme.fillOf(context),
                      border: hairline,
                      ink: secondaryInk,
                    ),
                ],
              ),
              if (subLine != null)
                Text(
                  subLine,
                  style: context.text.bodySmall,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Profile/Settings section displaying the signed-in technician's active teams, role, and teammates.
class UserTeamsProfileSection extends StatelessWidget {
  final List<UserTeamProfile> teams;

  const UserTeamsProfileSection({
    super.key,
    required this.teams,
  });

  @override
  Widget build(BuildContext context) {
    final secondaryInk = AppTheme.secondaryInkOf(context);
    final hairline = AppTheme.hairlineOf(context);

    return Column(
      key: const Key('user_teams_profile_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(
          teams.length > 1 ? 'MY TEAMS' : 'MY TEAM',
          style: context.text.labelMedium!.copyWith(color: secondaryInk),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.cardOf(context),
            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
            border: Border.all(color: hairline),
          ),
          child: teams.isEmpty
              ? Row(
                  children: [
                    Icon(
                      Icons.groups_outlined,
                      size: 20,
                      color: secondaryInk,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Individual technician account (no active team)',
                        style: context.text.bodyMedium!
                            .copyWith(color: secondaryInk),
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < teams.length; i++) ...[
                      if (i > 0) Divider(height: 24, color: hairline),
                      _UserTeamTile(team: teams[i]),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _UserTeamTile extends StatelessWidget {
  final UserTeamProfile team;

  const _UserTeamTile({required this.team});

  @override
  Widget build(BuildContext context) {
    final palette = teamBadgeColors(context, team.color);
    final secondaryInk = AppTheme.secondaryInkOf(context);
    final hairline = AppTheme.hairlineOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: palette.background,
                borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
                border: Border.all(color: palette.border),
              ),
              child: Icon(
                Icons.groups_rounded,
                size: 20,
                color: palette.ink,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(team.displayName, style: context.text.titleSmall),
                      _RoleStamp(
                        label: team.roleLabel,
                        background: palette.background,
                        border: palette.border,
                        ink: palette.ink,
                      ),
                      if (team.teamType.isNotEmpty)
                        _RoleStamp(
                          label: team.teamType,
                          background: AppTheme.fillOf(context),
                          border: hairline,
                          ink: secondaryInk,
                        ),
                    ],
                  ),
                  if (team.email?.isNotEmpty == true)
                    Text(team.email!, style: context.text.bodySmall),
                ],
              ),
            ),
          ],
        ),
        if (team.members.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.fillOf(context),
              borderRadius: BorderRadius.circular(AppTheme.radiusInput),
              border: Border.all(color: hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'TEAMMATES',
                  style: context.text.labelSmall!.copyWith(
                    color: secondaryInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                for (var i = 0; i < team.members.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  _TeamMemberRow(member: team.members[i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _TeamMemberRow extends StatelessWidget {
  final TeamMemberView member;

  const _TeamMemberRow({required this.member});

  @override
  Widget build(BuildContext context) {
    final hairline = AppTheme.hairlineOf(context);
    final secondaryInk = AppTheme.secondaryInkOf(context);

    return Row(
      children: [
        Icon(
          member.isLeader ? Icons.star_outline_rounded : Icons.person_outline,
          size: 20,
          color: member.isCurrentUser ? AppTheme.inkOf(context) : secondaryInk,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            member.isCurrentUser
                ? '${member.displayName} (You)'
                : member.displayName,
            style: context.text.bodyMedium,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        _RoleStamp(
          label: member.roleLabel,
          background: AppTheme.cardOf(context),
          border: hairline,
          ink: secondaryInk,
        ),
      ],
    );
  }
}

class _RoleStamp extends StatelessWidget {
  final String label;
  final Color background;
  final Color border;
  final Color ink;

  const _RoleStamp({
    required this.label,
    required this.background,
    required this.border,
    required this.ink,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: context.text.labelSmall!.copyWith(
          color: ink,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
