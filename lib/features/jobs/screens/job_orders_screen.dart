import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// Gene - Oct 8, 2026: Added intl import for date group formatting on the Jobs list.
import 'package:intl/intl.dart';
import 'package:signals_flutter/signals_flutter.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
// Gene - Nov, 28, 2026: Import PowerSyncService so _syncNow triggers live PowerSync reconnect in replicated mode.
import '../../../core/sync/powersync_service.dart';
import '../../../core/widgets/adaptive_dialogs.dart';
import '../../../core/widgets/app_search_field.dart';
import '../../../core/widgets/loading_states.dart';
// Gene - Dec, 14, 2026: show Land Mark and Front of House photos in expanded JO dropdown
import '../../../core/widgets/order_reference_photos_strip.dart';
import '../../../core/widgets/status_rail_row.dart';
// Gene - Nov, 25, 2026: Added WorkTimingBar for Start/Finish controls on Job Order list rows.
import '../../../core/widgets/work_timing_bar.dart';
import '../../work_clocks/widgets/order_clock_history_sheet.dart';
/*
// Gene - Nov, 26, 2026: Added WorkTimingEntry and WorkTimingHistoryScreen imports for Start/Finish history access.
import '../../../core/database/models/work_timing_entry.dart';
*/
// Gene - Dec, 13, 2026: use WorkClock v2 entity types and shared signals for My Clock History
import '../../../core/database/models/work_clock_session.dart';
import '../../diagnostics/screens/work_timing_history_screen.dart';
import '../../work_clocks/signals/work_clock_signals.dart';
import '../../auth/signals/auth_signals.dart';
import '../../lcp_nap/signals/lcp_nap_signals.dart';
import '../../service_orders/signals/service_orders_signals.dart';
// Gene - Dec, 13, 2026: import v14 teams models, signals, and assignment widgets for JO badges and filter chips
import '../../teams/models/team_models.dart';
import '../../teams/signals/teams_signals.dart';
import '../../teams/widgets/assignment_widgets.dart';
import '../models/job_order_images_model.dart';
import '../models/job_order_model.dart';
import '../signals/jobs_signals.dart';
import '../widgets/job_history_view.dart';
import '../widgets/job_navigation.dart';
import '../widgets/jobs_map_view.dart';
import '../widgets/job_contact.dart';
import '../widgets/today_glance_panel.dart';
// Gene - Dec, 14, 2026: import StatusChangeSheet for Rescheduled and Failed actions after Start
import '../widgets/status_change_sheet.dart';
import 'job_order_detail_screen.dart';
// Gene - Oct 13, 2026: Added imports for direct report creation shortcut from Job Orders list.
import '../../reports/screens/create_report_screen.dart';
import '../../reports/signals/report_signals.dart';

// Gene - Oct 13, 2026: Added JobGrouping enum to support grouping jobs by Date or Barangay.
enum JobGrouping { date, barangay }

/// The Today home (DESIGN.md, Screen placement): the technician's day on one
/// glance. A read-only panel at the top, the next job lifted with the
/// screen's one red verb, then plain rows. Done jobs sit behind a toggle,
/// search behind its icon, the map behind its icon. No app bar.
///
/// Keeps its old class name because the shell and the tablet master-detail
/// layout are built around it.
class JobOrdersScreen extends StatefulWidget {
  final JobsSignals jobsSignals;
  final AuthSignals? authSignals;
  final LcpNapSignals? lcpNapSignals;
  final ServiceOrdersSignals? serviceOrdersSignals;
  final TeamsSignals? teamsSignals;
  final WorkClockSignals? workClockSignals;
  final void Function(JobOrderDto job)? onSelectJobForDetails;
  final void Function(JobOrderDto job)? onSelectJobForReport;

  const JobOrdersScreen({
    super.key,
    required this.jobsSignals,
    this.authSignals,
    this.lcpNapSignals,
    this.serviceOrdersSignals,
    this.teamsSignals,
    this.workClockSignals,
    this.onSelectJobForDetails,
    this.onSelectJobForReport,
  });

  /// `4 jobs · 1 done today · next Batingan`
  static String summaryLine({
    required int scheduled,
    required int doneToday,
    required JobOrderDto? next,
  }) {
    final jobs = scheduled == 0
        ? 'No scheduled jobs'
        : '$scheduled ${scheduled == 1 ? 'job' : 'jobs'}';
    final done = '$doneToday done today';
    final where = next == null
        ? null
        : (next.barangay?.isNotEmpty == true
            ? next.barangay!
            : (next.city?.isNotEmpty == true ? next.city! : null));
    return [jobs, done, if (where != null) 'next $where'].join(' · ');
  }

  /// Exposed for testing and queue calculation.
  static JobOrderDto pickNext(List<JobOrderDto> jobs) =>
      _JobOrdersScreenState.pickNext(jobs);

  // Gene - Oct 8, 2026: Exposed dateGroupLabel to format date headers (e.g. 'Today · Oct 8, 2026' or 'Oct 9, 2026').
  static String dateGroupLabel(DateTime? date, {int? count}) =>
      _JobOrdersScreenState.dateGroupLabel(date, count: count);

  @override
  State<JobOrdersScreen> createState() => _JobOrdersScreenState();
}

class _JobOrdersScreenState extends State<JobOrdersScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _showDone = false;
  bool _showMap = false;
  bool _showSearch = false;
  int? _selectedJobId;
  // Gene - Oct 13, 2026: Added _grouping state to toggle grouping by date vs barangay.
  JobGrouping _grouping = JobGrouping.date;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /*
  void _openDetails(JobOrderDto job) {
    if (widget.onSelectJobForDetails != null) {
      widget.onSelectJobForDetails!(job);
      return;
    }

    final isTablet = MediaQuery.sizeOf(context).width >= 768;
    if (isTablet) {
      setState(() => _selectedJobId = job.id);
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => JobOrderDetailScreen(
          jobId: job.id,
          jobsSignals: widget.jobsSignals,
          lcpNapSignals: widget.lcpNapSignals,
          onOpenReport: widget.onSelectJobForReport,
          readOnly: _showDone,
        ),
      ),
    );
  }
  */
  // Gene - Nov, 20, 2026: Mark job order as read whenever its details are opened from the list, tablet pane, or map.
  // Gene - Nov, 26, 2026: Disable opening active Job Order details until the technician taps Start (and re-lock after Finish).
  void _openDetails(JobOrderDto job) {
    /*
    if (!_showDone && job.canActivate && !job.isTimingInProgress) {
      return;
    }
    */
    /*
    // Gene - Dec, 8, 2026: block opening details for rescheduled or unstarted jobs, and keep done jobs read-only
    if (!_showDone && !job.isWorkUnlocked) {
      return;
    }
    */
    // Gene - Dec, 13, 2026: allow opening details when job is ready to complete after Finish
    if (!_showDone && !job.isWorkUnlocked && !job.isReadyToComplete) {
      return;
    }
    if (_showDone && !job.isHistory) {
      return;
    }
    widget.jobsSignals.markJobAsRead(job.id);
    if (widget.onSelectJobForDetails != null) {
      widget.onSelectJobForDetails!(job);
      return;
    }

    final isTablet = MediaQuery.sizeOf(context).width >= 768;
    if (isTablet) {
      setState(() => _selectedJobId = job.id);
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => JobOrderDetailScreen(
          jobId: job.id,
          jobsSignals: widget.jobsSignals,
          lcpNapSignals: widget.lcpNapSignals,
          teamsSignals: widget.teamsSignals ?? widget.jobsSignals.teamsSignals,
          onOpenReport: widget.onSelectJobForReport,
          /*
          readOnly: _showDone,
          */
          readOnly: _showDone || job.isViewOnlyOrder,
        ),
      ),
    );
  }

  // Gene - Oct 13, 2026: Opens the completion report directly from the Job Orders list card shortcut.
  /*
  void _openReport(JobOrderDto job) {
    if (widget.onSelectJobForReport != null) {
      widget.onSelectJobForReport!(job);
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreateReportScreen(
          jobsSignals: widget.jobsSignals,
          reportSignals: ReportSignals()..setJobOrder(job),
          onReportSubmitted: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }

  // Gene - Dec, 13, 2026: complete a job from the list after Finish and reload local cache into history
  Future<void> _handleCompleteJobFromList(
    BuildContext context,
    JobOrderDto job,
  ) async {
    if (!job.isReadyToComplete) return;
    final confirmed = await showConfirmDialog(
      context,
      title: 'Mark as Completed?',
      message: '${job.ticketNumber} for ${job.customerName} will be marked '
          'Completed and moved to your job history. This cannot be undone '
          'from the app.',
      confirmLabel: 'Complete',
    );
    if (confirmed != true) return;
    final result = await widget.jobsSignals.completeJob(job);
    await widget.jobsSignals.reloadFromLocal();
    if (!context.mounted) return;
    if (_selectedJobId == job.id) {
      setState(() => _selectedJobId = null);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reachedServer = result == null || result.success;
    final detail = result?.failures.isNotEmpty == true
        ? result!.failures.first
        : result?.message;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(reachedServer
            ? '${job.ticketNumber} marked as completed. It now appears in History.'
            : '${job.ticketNumber} is saved on this phone and queued for sync.'
                '${detail == null ? '' : '\n$detail'}'),
        backgroundColor: reachedServer
            ? (isDark ? AppTheme.darkCard : AppTheme.darkSlate)
            : AppTheme.warning,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: reachedServer ? 4 : 10),
      ),
    );
  }
  */
  /*
  // Gene - Oct 13, 2026: Guarded _openReport so rescheduled jobs cannot open the report screen or modify records.
  void _openReport(JobOrderDto job) {
    // Gene - Nov 07, 2026: Wrapped single-line if statement in curly braces for linter compliance (curly_braces_in_flow_control_structures).
    // if (job.isRescheduled || job.siteException == SiteException.reschedule)
    //   return;
    if (job.isRescheduled || job.siteException == SiteException.reschedule) {
      return;
    }
    if (widget.onSelectJobForReport != null) {
      widget.onSelectJobForReport!(job);
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreateReportScreen(
          jobsSignals: widget.jobsSignals,
          reportSignals: ReportSignals()..setJobOrder(job),
          onReportSubmitted: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }

  // Gene - Dec, 13, 2026: complete a job from the list after Finish and reload local cache into history
  Future<void> _handleCompleteJobFromList(
    BuildContext context,
    JobOrderDto job,
  ) async {
    if (!job.isReadyToComplete) return;
    final confirmed = await showConfirmDialog(
      context,
      title: 'Mark as Completed?',
      message: '${job.ticketNumber} for ${job.customerName} will be marked '
          'Completed and moved to your job history. This cannot be undone '
          'from the app.',
      confirmLabel: 'Complete',
    );
    if (confirmed != true) return;
    final result = await widget.jobsSignals.completeJob(job);
    await widget.jobsSignals.reloadFromLocal();
    if (!context.mounted) return;
    if (_selectedJobId == job.id) {
      setState(() => _selectedJobId = null);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reachedServer = result == null || result.success;
    final detail = result?.failures.isNotEmpty == true
        ? result!.failures.first
        : result?.message;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(reachedServer
            ? '${job.ticketNumber} marked as completed. It now appears in History.'
            : '${job.ticketNumber} is saved on this phone and queued for sync.'
                '${detail == null ? '' : '\n$detail'}'),
        backgroundColor: reachedServer
            ? (isDark ? AppTheme.darkCard : AppTheme.darkSlate)
            : AppTheme.warning,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: reachedServer ? 4 : 10),
      ),
    );
  }
  */
  // Gene - Nov, 20, 2026: Mark job order as read when opening its completion report via the trailing shortcut.
  // Gene - Nov, 26, 2026: Block opening completion report unless Job Order is unlocked via Start.
  void _openReport(JobOrderDto job) {
    // if (job.isRescheduled || job.siteException == SiteException.reschedule) {
    //   return;
    // }
    if (job.isRescheduled ||
        job.siteException == SiteException.reschedule ||
        !job.isWorkUnlocked) {
      return;
    }
    widget.jobsSignals.markJobAsRead(job.id);
    if (widget.onSelectJobForReport != null) {
      widget.onSelectJobForReport!(job);
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CreateReportScreen(
          jobsSignals: widget.jobsSignals,
          reportSignals: ReportSignals()..setJobOrder(job),
          onReportSubmitted: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }

  // Gene - Dec, 13, 2026: complete a job from the list after Finish and reload local cache into history
  Future<void> _handleCompleteJobFromList(
    BuildContext context,
    JobOrderDto job,
  ) async {
    if (!job.isReadyToComplete) return;
    final confirmed = await showConfirmDialog(
      context,
      title: 'Mark as Completed?',
      message: '${job.ticketNumber} for ${job.customerName} will be marked '
          'Completed and moved to your job history. This cannot be undone '
          'from the app.',
      confirmLabel: 'Complete',
    );
    if (confirmed != true) return;
    final result = await widget.jobsSignals.completeJob(job);
    await widget.jobsSignals.reloadFromLocal();
    if (!context.mounted) return;
    if (_selectedJobId == job.id) {
      setState(() => _selectedJobId = null);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reachedServer = result == null || result.success;
    final detail = result?.failures.isNotEmpty == true
        ? result!.failures.first
        : result?.message;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(reachedServer
            ? '${job.ticketNumber} marked as completed. It now appears in History.'
            : '${job.ticketNumber} is saved on this phone and queued for sync.'
                '${detail == null ? '' : '\n$detail'}'),
        backgroundColor: reachedServer
            ? (isDark ? AppTheme.darkCard : AppTheme.darkSlate)
            : AppTheme.warning,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: reachedServer ? 4 : 10),
      ),
    );
  }

  // Gene - Dec, 14, 2026: mark started job Rescheduled or Failed directly from the card
  Future<void> _handleChangeJobStatusFromList(
    BuildContext context,
    JobOrderDto job, {
    required JobStatus initialStatus,
  }) async {
    if (!job.isWorkUnlocked) return;
    final messenger = ScaffoldMessenger.of(context);
    final change = await StatusChangeSheet.show(
      context,
      current: job.jobStatus ?? JobStatus.scheduled,
      currentRemarks: job.statusRemarks,
      initialStatus: initialStatus,
      allowComplete: false,
      allowOpenStatuses: true,
    );
    if (change == null || !context.mounted) return;
    final unchanged = change.status == (job.jobStatus ?? JobStatus.scheduled) &&
        (change.statusRemarks ?? '') == (job.statusRemarks?.trim() ?? '');
    if (unchanged) return;

    if (change.status == JobStatus.failed) {
      final reasonText = change.statusRemarks?.trim();
      final reasonNote = (reasonText != null && reasonText.isNotEmpty)
          ? ' ($reasonText)'
          : '';
      final confirmed = await showConfirmDialog(
        context,
        title: 'Mark as Failed?',
        message:
            '${job.ticketNumber} for ${job.customerName} will be marked Failed$reasonNote and moved to your job history. This cannot be undone from the app.',
        confirmLabel: 'Mark Failed',
        destructive: true,
      );
      if (confirmed != true || !context.mounted) return;
    }

    await widget.jobsSignals.changeJobStatus(
      job,
      status: change.status,
      statusRemarks: change.statusRemarks,
    );
    if (!context.mounted) return;
    if (change.status == JobStatus.failed && _selectedJobId == job.id) {
      setState(() => _selectedJobId = null);
    }

    final feedback = switch (change.status) {
      JobStatus.rescheduled => 'Marked Rescheduled · ${change.statusRemarks}',
      JobStatus.failed =>
        '${job.ticketNumber} marked Failed · ${change.statusRemarks}. Moved to History.',
      JobStatus.inProgress => 'Marked In Progress',
      _ => 'Back to Scheduled',
    };
    messenger.showSnackBar(
      SnackBar(
        content: Text(feedback),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _toggleSearch() {
    setState(() {
      _showSearch = !_showSearch;
      if (!_showSearch) {
        _searchController.clear();
        widget.jobsSignals.setSearch('');
      }
    });
  }

  /*
  Future<void> _syncNow(BuildContext context, JobsSignals signals) async {
    final result = await signals.repository.syncWorker.syncPendingJobs();
    await signals.fetchRemote();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.failedCount == 0 ? 'Synced with the server.' : result.message,
        ),
      ),
    );
  }

  /// The nearest scheduled job when the phone has a fix, else the first.
  /// Prioritizes active scheduled/in-progress jobs over rescheduled jobs.
  static JobOrderDto pickNext(List<JobOrderDto> jobs) {
    final active = jobs.where((j) => !j.isRescheduled).toList();
    final candidates = active.isNotEmpty ? active : jobs;
  */
  // Gene - Nov, 28, 2026: Treat both Rescheduled status and onsite Reschedule exception consistently, and make _syncNow reconnect PowerSync when replicated mode is active.
  static bool _isRescheduledJob(JobOrderDto j) =>
      j.isRescheduled || j.siteException == SiteException.reschedule;

  Future<void> _syncNow(BuildContext context, JobsSignals signals) async {
    if (PowerSyncService.instance.isInitialized &&
        PowerSyncService.instance.isReplicatedMode) {
      await signals.fetchRemote();
      if (!context.mounted) return;
      final crudCount = await PowerSyncService.instance.countPendingCrud();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            crudCount == 0
                ? 'Synced with the server.'
                : '$crudCount change${crudCount == 1 ? '' : 's'} waiting to upload.',
          ),
        ),
      );
      return;
    }
    final result = await signals.repository.syncWorker.syncPendingJobs();
    await signals.fetchRemote();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.failedCount == 0 ? 'Synced with the server.' : result.message,
        ),
      ),
    );
  }

  /// The nearest scheduled job when the phone has a fix, else the first.
  /// Prioritizes active scheduled/in-progress jobs over rescheduled jobs.
  static JobOrderDto pickNext(List<JobOrderDto> jobs) {
    final active = jobs.where((j) => !_isRescheduledJob(j)).toList();
    final candidates = active.isNotEmpty ? active : jobs;

    JobOrderDto best = candidates.first;
    double? bestMeters;
    for (final job in candidates) {
      final meters = distanceMetersFor(job);
      if (meters == null) continue;
      if (bestMeters == null || meters < bestMeters) {
        best = job;
        bestMeters = meters;
      }
    }
    return best;
  }

  static bool _isToday(DateTime? d) {
    if (d == null) return false;
    final now = DateTime.now();
    final local = d.toLocal();
    return local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
  }

  // Gene - Oct 8, 2026: Formats a date into a human-readable section label (e.g. 'Today · Oct 8, 2026', 'Tomorrow · Oct 9, 2026', etc.).
  static final DateFormat _groupDateFormat = DateFormat('MMM d, yyyy');

  static String dateGroupLabel(DateTime? date, {int? count}) {
    if (date == null) return 'No Scheduled Date';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(date.year, date.month, date.day);
    final diff = target.difference(today).inDays;

    final formatted = _groupDateFormat.format(date);
    final String dayPrefix;
    if (diff == 0) {
      dayPrefix = 'Today · $formatted';
    } else if (diff == 1) {
      dayPrefix = 'Tomorrow · $formatted';
    } else if (diff == -1) {
      dayPrefix = 'Yesterday · $formatted';
    } else {
      dayPrefix = formatted;
    }

    if (count != null && count > 1) {
      return '$dayPrefix ($count jobs)';
    }
    return dayPrefix;
  }

  @override
  Widget build(BuildContext context) {
    final signals = widget.jobsSignals;
    final isTablet = MediaQuery.sizeOf(context).width >= 768;
    final master = _buildMaster(context, signals);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: isTablet
            ? Row(
                children: [
                  SizedBox(width: 380, child: master),
                  VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: AppTheme.hairlineOf(context)),
                  Expanded(
                    child: _selectedJobId != null
                        ? JobOrderDetailScreen(
                            key: ValueKey(_selectedJobId),
                            jobId: _selectedJobId!,
                            jobsSignals: widget.jobsSignals,
                            lcpNapSignals: widget.lcpNapSignals,
                            teamsSignals:
                                widget.teamsSignals ?? widget.jobsSignals.teamsSignals,
                            onOpenReport: widget.onSelectJobForReport,
                            readOnly: _showDone,
                            automaticallyImplyLeading: false,
                          )
                        : _buildNoJobSelectedPlaceholder(context),
                  ),
                ],
              )
            : master,
      ),
    );
  }

  // Gene - Dec, 13, 2026: group filter controls so Today list can scroll them while keeping ActiveWorkOrderBanner pinned
  List<Widget> _buildQueueControls(BuildContext context, JobsSignals signals) {
    return [

      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Show done jobs',
                style: context.text.bodyMedium!.copyWith(
                  color: AppTheme.secondaryInkOf(context),
                ),
              ),
            ),
            Semantics(
              label: 'Show done jobs',
              toggled: _showDone,
              child: Switch.adaptive(
                value: _showDone,
                onChanged: (v) => setState(() {
                  _showDone = v;
                  if (v) _showMap = false;
                  _selectedJobId = null;
                }),
              ),
            ),
          ],
        ),
      ),

      if (!_showDone && !_showMap)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.15,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Group by',
                    style: context.text.bodyMedium!.copyWith(
                      color: AppTheme.secondaryInkOf(context),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SegmentedButton<JobGrouping>(
                  segments: const [
                    ButtonSegment(
                      value: JobGrouping.date,
                      label: Text('Date'),
                    ),
                    ButtonSegment(
                      value: JobGrouping.barangay,
                      label: Text('Barangay'),
                    ),
                  ],
                  selected: {_grouping},
                  showSelectedIcon: false,
                  onSelectionChanged: (selection) =>
                      setState(() => _grouping = selection.first),
                ),
              ],
            ),
          ),
        ),

      if (!_showDone && !_showMap)
        SignalBuilder(
          builder: (context) {
            final ts = widget.teamsSignals ?? signals.teamsSignals;
            final auth = widget.authSignals ?? AuthSignals.instance;
            final teams = ts != null
                ? ts.myTeams.value
                : [
                    for (final t in auth.currentUser.value?.teams ?? const [])
                      UserTeamProfile(
                        id: t.id,
                        code: t.code,
                        name: t.displayName,
                        teamType: t.teamType,
                        email: t.email,
                        color: t.color,
                        roleInTeam: t.roleInTeam,
                      ),
                  ];
            final selected = signals.assignmentFilter.value;
            final hasTeamJob = signals.allJobs.value.any(
              (j) =>
                  j.isOpen &&
                  ((j.assignedTeamId != null && j.assignedTeamId! > 0) ||
                      signals.resolveAssignment(j).hasTeamAssignment),
            );
            if (!hasTeamJob &&
                teams.isEmpty &&
                selected.kind == AssignmentFilterKind.all) {
              return const SizedBox.shrink();
            }
            return AssignmentFilterBar(
              selected: selected,
              teams: teams,
              onSelected: signals.setAssignmentFilter,
            );
          },
        ),
    ];
  }

  Widget _buildMaster(BuildContext context, JobsSignals signals) {
    final queueControls = _buildQueueControls(context, signals);
    final pinControlsAboveBody = _showDone || _showMap;
    return Column(
      children: [
        SignalBuilder(
          builder: (context) {
            final scheduled = signals.filteredJobs.value;
            final scheduledCount = signals.scheduledCount.value;
            final doneToday = signals.assignedJobs.value
                .where((j) => j.isHistory && _isToday(j.historyDate))
                .length;
            final next = scheduled.isEmpty ? null : pickNext(scheduled);
            final pending = signals.unsyncedCount.value;
            final syncing = signals.repository.syncWorker.isSyncing.value ||
                signals.isRefreshing.value;

            return TodayGlancePanel(
              jobCount: scheduledCount,
              summary: JobOrdersScreen.summaryLine(
                scheduled: scheduledCount,
                doneToday: doneToday,
                next: next,
              ),
              actions: [
                IconButton(
                  tooltip: _showSearch ? 'Hide search' : 'Search jobs',
                  isSelected: _showSearch,
                  onPressed: _toggleSearch,
                  icon: const Icon(CupertinoIcons.search),
                ),
                IconButton(
                  tooltip: _showMap ? 'Show list' : 'Show map',
                  isSelected: _showMap,
                  onPressed: () => setState(() {
                    _showMap = !_showMap;
                    if (_showMap) _showDone = false;
                  }),
                  icon: Icon(_showMap
                      ? CupertinoIcons.list_bullet
                      : CupertinoIcons.map),
                ),
                // Gene - Nov, 26, 2026: Added Timing History button in TodayGlancePanel actions.
                IconButton(
                  key: const ValueKey('jobs_timing_history_button'),
                  tooltip: 'Timing history',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => WorkTimingHistoryScreen(
                          dao: signals.timingHistory ??
                              widget.serviceOrdersSignals?.timingHistory,
                          workClockSignals:
                              widget.workClockSignals ?? signals.workClocks,
                          jobsSignals: signals,
                          serviceOrdersSignals: widget.serviceOrdersSignals,
                          lcpNapSignals: widget.lcpNapSignals,
                          teamsSignals: widget.teamsSignals,
                          initialOrderType: WorkClockEntityType.jobOrder,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.history_rounded),
                ),
                IconButton(
                  tooltip: 'Sync & refresh queue',
                  onPressed: syncing ? null : () => _syncNow(context, signals),
                  icon: Badge(
                    isLabelVisible: pending > 0,
                    label: Text('$pending'),
                    backgroundColor: AppTheme.primary,
                    child: syncing
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(CupertinoIcons.arrow_2_circlepath),
                  ),
                ),
              ],
            );
          },
        ),

        if (_showSearch)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: AppSearchField(
              controller: _searchController,
              hintText: 'Search subscriber, ticket #, address',
              onChanged: (text) {
                setState(() {});
                signals.setSearch(text);
              },
            ),
          ),

        // Offline state is one muted line, not a banner.
        SignalBuilder(
          builder: (context) {
            /*
            final pending = signals.unsyncedCount.value;
            if (pending == 0) return const SizedBox.shrink();
            return _PendingSyncLine(
              pending: pending,
              onSync: () => signals.repository.syncWorker.syncPendingJobs(),
            );
            */
            // Gene - Dec, 13, 2026: hide duplicate pending line in replicated mode where the shell already shows pending uploads
            if (PowerSyncService.instance.isInitialized &&
                PowerSyncService.instance.isReplicatedMode) {
              return const SizedBox.shrink();
            }
            final pending = signals.unsyncedCount.value;
            if (pending == 0) return const SizedBox.shrink();
            return _PendingSyncLine(
              pending: pending,
              onSync: () => _syncNow(context, signals),
            );
          },
        ),

        /*
        // Gene - Nov, 28, 2026: Surface an active-order banner with a direct Finish CTA whenever a Job Order or Service Order is currently started.
        if (!_showDone)
          Watch((context) {
            ...
          }),

        // Done jobs live behind one toggle instead of a second tab.
        Padding(...),

        // Gene - Oct 13, 2026: Added Group By toggle (Date vs Barangay) allowing technicians to group the queue chronologically or geographically.
        if (!_showDone && !_showMap)
          Padding(...),

        // Gene - Dec, 13, 2026: assignment filter bar (All, Direct, Team, or specific team) for v14 team-scoped queues
        if (!_showDone && !_showMap)
          SignalBuilder(...),
        */
        // Keep active-order timer banner pinned above the list while filter controls scroll with Today items.
        if (!_showDone)
          Watch((context) {
            final activeJob = signals.activeStartedJob.value;
            final activeOrder =
                widget.serviceOrdersSignals?.activeStartedOrder.value;
            if (activeJob == null && activeOrder == null) {
              return const SizedBox.shrink();
            }
            if (activeJob != null) {
              final busy =
                  signals.busyTimingJobIds.value.contains(activeJob.id);
              // Gene - Dec, 14, 2026: include total clock time and tap-to-history sheet on active JO banner
              final clockSummary = signals.workClocks.orderSummaryFor(
                WorkClockEntityType.jobOrder,
                activeJob.id,
              );
              /*
              return ActiveWorkOrderBanner(
                key: const ValueKey('active_work_order_banner'),
                orderLabel: 'JO #${activeJob.id} · ${activeJob.customerName}',
                startTime: activeJob.effectiveTimingStart,
                isBusy: busy,
                isServiceOrder: false,
                onFinish: () async {
                  final warning = await signals.finishJob(activeJob);
                  if (warning != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(warning),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              );
              */
              return ActiveWorkOrderBanner(
                key: const ValueKey('active_work_order_banner'),
                orderLabel: 'JO #${activeJob.id} · ${activeJob.customerName}',
                startTime: activeJob.effectiveTimingStart,
                totalCompletedSeconds: clockSummary.totalCompletedSeconds,
                sessionCount: clockSummary.sessionCount > 0
                    ? clockSummary.sessionCount
                    : activeJob.clockSessionCount,
                isBusy: busy,
                isServiceOrder: false,
                onTapClockRecord: () => OrderClockHistorySheet.show(
                  context: context,
                  entityType: WorkClockEntityType.jobOrder,
                  entityId: activeJob.id,
                  orderTitle: 'JO #${activeJob.id} · ${activeJob.customerName}',
                  workClockSignals: signals.workClocks,
                  fallbackStartTime: activeJob.effectiveTimingStart,
                  fallbackEndTime: activeJob.effectiveTimingEnd,
                  fallbackTechnicianName: activeJob.assignedEmail,
                ),
                onFinish: () async {
                  final warning = await signals.finishJob(activeJob);
                  if (warning != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(warning),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              );
            }
            final soSignals = widget.serviceOrdersSignals!;
            final order = activeOrder!;
            final busy = soSignals.busyTimingOrderIds.value.contains(order.id);
            final soCode = 'SO-${order.id.toString().padLeft(4, '0')}';
            final acct = order.accountNumber.trim();
            final label = acct.isNotEmpty
                ? '$soCode ($acct) · ${order.fullName}'
                : '$soCode · ${order.fullName}';
            // Gene - Dec, 14, 2026: include total clock time and tap-to-history sheet on active SO banner
            final soClockSummary = soSignals.workClocks.orderSummaryFor(
              WorkClockEntityType.serviceOrder,
              order.id,
            );
            /*
            return ActiveWorkOrderBanner(
              key: const ValueKey('active_work_order_banner'),
              orderLabel: label,
              startTime: order.effectiveTimingStart,
              isBusy: busy,
              isServiceOrder: true,
              onFinish: () async {
                final warning = await soSignals.finishOrder(order);
                if (warning != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(warning),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              },
            );
            */
            return ActiveWorkOrderBanner(
              key: const ValueKey('active_work_order_banner'),
              orderLabel: label,
              startTime: order.effectiveTimingStart,
              totalCompletedSeconds: soClockSummary.totalCompletedSeconds,
              sessionCount: soClockSummary.sessionCount > 0
                  ? soClockSummary.sessionCount
                  : order.clockSessionCount,
              isBusy: busy,
              isServiceOrder: true,
              onTapClockRecord: () => OrderClockHistorySheet.show(
                context: context,
                entityType: WorkClockEntityType.serviceOrder,
                entityId: order.id,
                orderTitle: label,
                workClockSignals: soSignals.workClocks,
                fallbackStartTime: order.effectiveTimingStart,
                fallbackEndTime: order.effectiveTimingEnd,
                fallbackTechnicianName: order.visitBy ?? order.assignedEmail,
              ),
              onFinish: () async {
                final warning = await soSignals.finishOrder(order);
                if (warning != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(warning),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              },
            );
          }),

        if (pinControlsAboveBody) ...queueControls,

        Expanded(
          child: _buildBody(
            context,
            signals,
            headerWidgets: pinControlsAboveBody ? const [] : queueControls,
          ),
        ),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    JobsSignals signals, {
    List<Widget> headerWidgets = const [],
  }) {
    if (_showDone) {
      return JobHistoryView(
        jobsSignals: signals,
        authSignals: widget.authSignals,
        onSelectJob: _openDetails,
      );
    }

    return SignalBuilder(
      builder: (context) {
        final jobs = signals.filteredJobs.value;
        final phase = signals.loadPhase.value;
        // Gene - Nov, 20, 2026: Subscribe to readJobIds so NEW tags and unread counts clear immediately when items are clicked or opened.
        final readJobIds = signals.readJobIds.value;

        if (phase == DataLoadPhase.downloading) {
          return Column(
            children: [
              ...headerWidgets,
              const Expanded(
                child: DownloadingIndicator(
                  title: 'Downloading Job Orders',
                  subtitle: 'Fetching your scheduled dispatches from the server...',
                ),
              ),
            ],
          );
        }
        if (phase == DataLoadPhase.skeleton) {
          return Column(
            children: [
              ...headerWidgets,
              const Expanded(child: SkeletonCardList()),
            ],
          );
        }

        if (_showMap) {
          return JobsMapView(
            jobsSignals: signals,
            lcpNapSignals: widget.lcpNapSignals,
            onOpenJob: _openDetails,
          );
        }

        if (jobs.isEmpty) {
          final query = _searchController.text.trim();
          final emptyWidget = query.isNotEmpty
              ? _buildSearchEmptyState(signals, query)
              : (signals.assignmentFilter.value.kind !=
                      AssignmentFilterKind.all
                  ? _buildAssignmentFilterEmptyState(signals)
                  : _buildEmptyState(signals));
          return RefreshIndicator(
            onRefresh: signals.fetchRemote,
            color: AppTheme.primary,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                ...headerWidgets,
                const SizedBox(height: 16),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: emptyWidget,
                ),
              ],
            ),
          );
        }

        /*
        // Every job is the same card with the same three actions, so the
        // technician picks freely. The nearest job leads under a NEXT kicker;
        // a search shows plain matches in their own order.
        final searching = _searchController.text.trim().isNotEmpty;
        final next = searching ? null : pickNext(jobs);
        final ordered = [
          if (next != null) next,
          for (final job in jobs)
            if (job.id != next?.id && !job.isRescheduled) job,
          for (final job in jobs)
            if (job.id != next?.id && job.isRescheduled) job,
        ];

        return RefreshIndicator(
          onRefresh: signals.fetchRemote,
          color: AppTheme.primary,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              for (var i = 0; i < ordered.length; i++) ...[
                if (next != null && i == 0) const _Kicker('Next'),
                if (next != null && i == 1) const _Kicker('Then'),
                _JobRow(
                  job: ordered[i],
                  onTap: () => _openDetails(ordered[i]),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        );
        */
        /*
        // Gene - Oct 8, 2026: Group jobs by scheduled Date instead of Next and Then kickers.
        // Orders groups chronologically and keeps nearest GPS dispatch prioritized within its date.
        final searching = _searchController.text.trim().isNotEmpty;
        final next = searching ? null : pickNext(jobs);
        final prioritized = [
          if (next != null) next,
          for (final job in jobs)
            if (job.id != next?.id && !job.isRescheduled) job,
          for (final job in jobs)
            if (job.id != next?.id && job.isRescheduled) job,
        ];

        // Group prioritized jobs by scheduled calendar day
        final Map<String, List<JobOrderDto>> groupedJobs = {};
        final Map<String, DateTime?> groupDates = {};

        for (final job in prioritized) {
          final date = job.scheduledDate;
          final key = date != null
              ? '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'
              : 'unscheduled';
          groupedJobs.putIfAbsent(key, () => []).add(job);
          if (!groupDates.containsKey(key)) {
            groupDates[key] =
                date != null ? DateTime(date.year, date.month, date.day) : null;
          }
        }

        // Sort groups chronologically: past/today first, future dates following, unscheduled last
        final sortedKeys = groupedJobs.keys.toList()
          ..sort((a, b) {
            final dateA = groupDates[a];
            final dateB = groupDates[b];
            if (dateA == null && dateB == null) return 0;
            if (dateA == null) return 1;
            if (dateB == null) return -1;
            return dateA.compareTo(dateB);
          });

/*
        return RefreshIndicator(
          onRefresh: signals.fetchRemote,
          color: AppTheme.primary,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              for (final key in sortedKeys) ...[
                _Kicker(dateGroupLabel(groupDates[key])),
                for (final job in groupedJobs[key]!) ...[
                  _JobRow(
                    job: job,
                    onTap: () => _openDetails(job),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ],
          ),
        );
*/
        // Gene - Oct 13, 2026: If grouped by Barangay, group all jobs across all dates strictly by Barangay with 1 header per barangay.
        if (_grouping == JobGrouping.barangay) {
          final bgyMap = <String, List<JobOrderDto>>{};
          for (final job in prioritized) {
            final bgy =
                (job.barangay != null && job.barangay!.trim().isNotEmpty)
                    ? job.barangay!.trim()
                    : 'Other Area';
            bgyMap.putIfAbsent(bgy, () => []).add(job);
          }
          final sortedBgys = bgyMap.keys.toList()
            ..sort((a, b) {
              if (a == 'Other Area') return 1;
              if (b == 'Other Area') return -1;
              return a.compareTo(b);
            });

          return RefreshIndicator(
            onRefresh: signals.fetchRemote,
            color: AppTheme.primary,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                for (final bgy in sortedBgys) ...[
                  _BarangayHeader(
                    barangay: bgy,
                    count: bgyMap[bgy]!.length,
                  ),
                  for (final job in bgyMap[bgy]!) ...[
                    /*
                    _JobRow(
                      job: job,
                      onTap: () => _openDetails(job),
                      onOpenReport: () => _openReport(job),
                    ),
                    */
                    // Gene - Nov, 20, 2026: Pass unread NEW state and read-marking callback to _JobRow in Barangay view.
                    // Gene - Nov, 26, 2026: Forward serviceOrdersSignals to hide Start across Job Orders and Service Orders when one is active.
                    _JobRow(
                      job: job,
                      jobsSignals: signals,
                      serviceOrdersSignals: widget.serviceOrdersSignals,
                      isNew: job.jobStatus == JobStatus.scheduled &&
                          !readJobIds.contains(job.id),
                      onMarkRead: () => signals.markJobAsRead(job.id),
                      onTap: () => _openDetails(job),
                      onOpenReport: () => _openReport(job),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ],
            ),
          );
        }

        // Gene - Oct 12, 2026: Sub-cluster jobs by Barangay under each Date group matching AppSheet hierarchy.
        return RefreshIndicator(
          onRefresh: signals.fetchRemote,
          color: AppTheme.primary,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              for (final key in sortedKeys) ...[
                _Kicker(dateGroupLabel(groupDates[key])),
                ...() {
                  final bgyMap = <String, List<JobOrderDto>>{};
                  for (final job in groupedJobs[key]!) {
                    final bgy = (job.barangay != null &&
                            job.barangay!.trim().isNotEmpty)
                        ? job.barangay!.trim()
                        : 'Other Area';
                    bgyMap.putIfAbsent(bgy, () => []).add(job);
                  }
                  final sortedBgys = bgyMap.keys.toList()
                    ..sort((a, b) {
                      if (a == 'Other Area') return 1;
                      if (b == 'Other Area') return -1;
                      return a.compareTo(b);
                    });

                  return [
                    for (final bgy in sortedBgys) ...[
                      if (sortedBgys.length > 1 || bgy != 'Other Area')
                        _BarangayHeader(
                          barangay: bgy,
                          count: bgyMap[bgy]!.length,
                        ),
                      for (final job in bgyMap[bgy]!) ...[
                        /*
                        _JobRow(
                          job: job,
                          onTap: () => _openDetails(job),
                          onOpenReport: () => _openReport(job),
                        ),
                        */
                        // Gene - Nov, 20, 2026: Pass unread NEW state and read-marking callback to _JobRow in Date view.
                        // Gene - Nov, 26, 2026: Forward serviceOrdersSignals to hide Start across Job Orders and Service Orders when one is active.
                        _JobRow(
                          job: job,
                          jobsSignals: signals,
                          serviceOrdersSignals: widget.serviceOrdersSignals,
                          isNew: job.jobStatus == JobStatus.scheduled &&
                              !readJobIds.contains(job.id),
                          onMarkRead: () => signals.markJobAsRead(job.id),
                          onTap: () => _openDetails(job),
                          onOpenReport: () => _openReport(job),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ];
                }(),
              ],
            ],
          ),
        );
        */
        // Gene - Nov, 28, 2026: Partition active vs Rescheduled jobs so both Date and Barangay views group all Rescheduled jobs together at the bottom.
        final searching = _searchController.text.trim().isNotEmpty;
        final activeJobs =
            jobs.where((job) => !_isRescheduledJob(job)).toList();
        final rescheduledJobs =
            jobs.where((job) => _isRescheduledJob(job)).toList()
              ..sort((a, b) {
                final dA = a.scheduledDate;
                final dB = b.scheduledDate;
                if (dA == null && dB != null) return 1;
                if (dA != null && dB == null) return -1;
                if (dA != null && dB != null) {
                  final dateCmp = dA.compareTo(dB);
                  if (dateCmp != 0) return dateCmp;
                }
                final nameCmp = a.customerName.compareTo(b.customerName);
                if (nameCmp != 0) return nameCmp;
                return a.id.compareTo(b.id);
              });

        final next =
            (searching || activeJobs.isEmpty) ? null : pickNext(activeJobs);
        final prioritized = [
          if (next != null) next,
          for (final job in activeJobs)
            if (job.id != next?.id) job,
        ];

        /*
        Widget buildRow(JobOrderDto job) => _JobRow(
              key: ValueKey('job_row_${job.id}'),
              job: job,
              jobsSignals: signals,
              serviceOrdersSignals: widget.serviceOrdersSignals,
              isNew: job.jobStatus == JobStatus.scheduled &&
                  !readJobIds.contains(job.id),
              onMarkRead: () => signals.markJobAsRead(job.id),
              onTap: () => _openDetails(job),
              onOpenReport: () => _openReport(job),
            );
        */
        // Gene - Dec, 13, 2026: resolve team/direct assignment summary for each list row
        Widget buildRow(JobOrderDto job) {
          final ts = widget.teamsSignals ?? signals.teamsSignals;
          final assignmentSummary = ts != null
              ? ts.resolveOrderAssignment(
                  entityType: 'JOB_ORDER',
                  entityId: job.id,
                  assignedTeamId: job.assignedTeamId,
                  assignedEmail: job.assignedEmail,
                )
              : signals.resolveAssignment(job);
          return _JobRow(
            key: ValueKey('job_row_${job.id}'),
            job: job,
            jobsSignals: signals,
            serviceOrdersSignals: widget.serviceOrdersSignals,
            assignmentSummary: assignmentSummary,
            isNew: job.jobStatus == JobStatus.scheduled &&
                !readJobIds.contains(job.id),
            onMarkRead: () => signals.markJobAsRead(job.id),
            onTap: () => _openDetails(job),
            onOpenReport: () => _openReport(job),
            onComplete: job.isReadyToComplete
                ? () => _handleCompleteJobFromList(context, job)
                : null,
            // Gene - Dec, 14, 2026: wire started-state Rescheduled and Failed callbacks on list cards
            onReschedule: job.isWorkUnlocked
                ? () => _handleChangeJobStatusFromList(
                      context,
                      job,
                      initialStatus: JobStatus.rescheduled,
                    )
                : null,
            onFail: job.isWorkUnlocked
                ? () => _handleChangeJobStatusFromList(
                      context,
                      job,
                      initialStatus: JobStatus.failed,
                    )
                : null,
          );
        }

        List<Widget> buildRescheduledSection() {
          if (rescheduledJobs.isEmpty) return const <Widget>[];
          return [
            if (prioritized.isNotEmpty) const SizedBox(height: 8),
            _RescheduledSectionHeader(count: rescheduledJobs.length),
            for (final job in rescheduledJobs) ...[
              buildRow(job),
              const SizedBox(height: 8),
            ],
          ];
        }

        Widget padH(Widget child) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: child,
            );

        // If grouped by Barangay, group active jobs strictly by Barangay and place Rescheduled at the bottom.
        if (_grouping == JobGrouping.barangay) {
          final bgyMap = <String, List<JobOrderDto>>{};
          for (final job in prioritized) {
            final bgy =
                (job.barangay != null && job.barangay!.trim().isNotEmpty)
                    ? job.barangay!.trim()
                    : 'Other Area';
            bgyMap.putIfAbsent(bgy, () => []).add(job);
          }
          final sortedBgys = bgyMap.keys.toList()
            ..sort((a, b) {
              if (a == 'Other Area') return 1;
              if (b == 'Other Area') return -1;
              return a.compareTo(b);
            });

          /*
          return RefreshIndicator(
            onRefresh: signals.fetchRemote,
            color: AppTheme.primary,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                for (final bgy in sortedBgys) ...[
                  _BarangayHeader(
                    barangay: bgy,
                    count: bgyMap[bgy]!.length,
                  ),
                  for (final job in bgyMap[bgy]!) ...[
                    buildRow(job),
                    const SizedBox(height: 8),
                  ],
                ],
                ...buildRescheduledSection(),
              ],
            ),
          );
          */
          // Gene - Dec, 13, 2026: scroll queue controls alongside barangay groups so small phones always show the list
          return RefreshIndicator(
            onRefresh: signals.fetchRemote,
            color: AppTheme.primary,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
              children: [
                ...headerWidgets,
                for (final bgy in sortedBgys) ...[
                  padH(_BarangayHeader(
                    barangay: bgy,
                    count: bgyMap[bgy]!.length,
                  )),
                  for (final job in bgyMap[bgy]!) ...[
                    padH(buildRow(job)),
                    const SizedBox(height: 8),
                  ],
                ],
                for (final w in buildRescheduledSection()) padH(w),
              ],
            ),
          );
        }

        // Group active jobs by scheduled calendar day, sub-clustered by Barangay, with Rescheduled at the bottom.
        final Map<String, List<JobOrderDto>> groupedJobs = {};
        final Map<String, DateTime?> groupDates = {};

        for (final job in prioritized) {
          final date = job.scheduledDate;
          final key = date != null
              ? '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'
              : 'unscheduled';
          groupedJobs.putIfAbsent(key, () => []).add(job);
          if (!groupDates.containsKey(key)) {
            groupDates[key] =
                date != null ? DateTime(date.year, date.month, date.day) : null;
          }
        }

        final sortedKeys = groupedJobs.keys.toList()
          ..sort((a, b) {
            final dateA = groupDates[a];
            final dateB = groupDates[b];
            if (dateA == null && dateB == null) return 0;
            if (dateA == null) return 1;
            if (dateB == null) return -1;
            return dateA.compareTo(dateB);
          });

        /*
        return RefreshIndicator(
          onRefresh: signals.fetchRemote,
          color: AppTheme.primary,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              for (final key in sortedKeys) ...[
                _Kicker(dateGroupLabel(groupDates[key])),
                ...() {
                  final bgyMap = <String, List<JobOrderDto>>{};
                  for (final job in groupedJobs[key]!) {
                    final bgy = (job.barangay != null &&
                            job.barangay!.trim().isNotEmpty)
                        ? job.barangay!.trim()
                        : 'Other Area';
                    bgyMap.putIfAbsent(bgy, () => []).add(job);
                  }
                  final sortedBgys = bgyMap.keys.toList()
                    ..sort((a, b) {
                      if (a == 'Other Area') return 1;
                      if (b == 'Other Area') return -1;
                      return a.compareTo(b);
                    });

                  return [
                    for (final bgy in sortedBgys) ...[
                      if (sortedBgys.length > 1 || bgy != 'Other Area')
                        _BarangayHeader(
                          barangay: bgy,
                          count: bgyMap[bgy]!.length,
                        ),
                      for (final job in bgyMap[bgy]!) ...[
                        buildRow(job),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ];
                }(),
              ],
              ...buildRescheduledSection(),
            ],
          ),
        );
        */
        // Gene - Dec, 13, 2026: scroll queue controls alongside date groups so banners never squeeze out the list
        return RefreshIndicator(
          onRefresh: signals.fetchRemote,
          color: AppTheme.primary,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
            children: [
              ...headerWidgets,
              for (final key in sortedKeys) ...[
                padH(_Kicker(dateGroupLabel(groupDates[key]))),
                ...() {
                  final bgyMap = <String, List<JobOrderDto>>{};
                  for (final job in groupedJobs[key]!) {
                    final bgy = (job.barangay != null &&
                            job.barangay!.trim().isNotEmpty)
                        ? job.barangay!.trim()
                        : 'Other Area';
                    bgyMap.putIfAbsent(bgy, () => []).add(job);
                  }
                  final sortedBgys = bgyMap.keys.toList()
                    ..sort((a, b) {
                      if (a == 'Other Area') return 1;
                      if (b == 'Other Area') return -1;
                      return a.compareTo(b);
                    });

                  return [
                    for (final bgy in sortedBgys) ...[
                      if (sortedBgys.length > 1 || bgy != 'Other Area')
                        padH(_BarangayHeader(
                          barangay: bgy,
                          count: bgyMap[bgy]!.length,
                        )),
                      for (final job in bgyMap[bgy]!) ...[
                        padH(buildRow(job)),
                        const SizedBox(height: 8),
                      ],
                    ],
                  ];
                }(),
              ],
              for (final w in buildRescheduledSection()) padH(w),
            ],
          ),
        );
      },
    );
  }

  Widget _buildNoJobSelectedPlaceholder(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.doc_text_search,
              size: 36,
              color: AppTheme.secondaryInkOf(context),
            ),
            const SizedBox(height: 14),
            Text('Select a Job Order', style: context.text.titleMedium),
            const SizedBox(height: 6),
            Text(
              'Choose a job from the list to view its details and workflow actions.',
              style: context.text.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  // Gene - Dec, 13, 2026: empty state when Direct or Team chip filter hides all open jobs
  Widget _buildAssignmentFilterEmptyState(JobsSignals signals) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.groups_outlined,
          size: 32,
          color: AppTheme.secondaryInkOf(context),
        ),
        const SizedBox(height: 10),
        Text(
          'No jobs for this assignment filter',
          style: context.text.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 4),
        Text(
          'Switch back to All to see direct and team dispatches.',
          textAlign: TextAlign.center,
          style: context.text.bodySmall,
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: () =>
              signals.setAssignmentFilter(const AssignmentFilter.all()),
          icon: const Icon(CupertinoIcons.clear_circled, size: 20),
          label: const Text('Show All Jobs'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(140, 48)),
        ),
      ],
    );
  }

  Widget _buildSearchEmptyState(JobsSignals signals, String query) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          CupertinoIcons.search,
          size: 32,
          color: AppTheme.secondaryInkOf(context),
        ),
        const SizedBox(height: 10),
        Text(
          'No jobs matching "$query"',
          style: context.text.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 4),
        Text(
          'Check for typos or clear your search to see all scheduled jobs.',
          textAlign: TextAlign.center,
          style: context.text.bodySmall,
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: () {
            _searchController.clear();
            signals.setSearch('');
            setState(() {});
          },
          icon: const Icon(CupertinoIcons.clear_circled, size: 20),
          label: const Text('Clear Search'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(140, 48)),
        ),
      ],
    );
  }

  Widget _buildEmptyState(JobsSignals signals) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          CupertinoIcons.calendar_badge_plus,
          size: 32,
          color: AppTheme.secondaryInkOf(context),
        ),
        const SizedBox(height: 10),
        Text('No Scheduled Jobs Pending', style: context.text.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Every scheduled job has been activated. Pull down to refresh from the server.',
          textAlign: TextAlign.center,
          style: context.text.bodySmall,
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: signals.fetchRemote,
          icon: const Icon(CupertinoIcons.arrow_2_circlepath, size: 20),
          label: const Text('Pull Scheduled From Server'),
        ),
      ],
    );
  }
}

/// A small uppercase label above a group of rows: `NEXT`, `THEN`.
class _Kicker extends StatelessWidget {
  final String text;

  const _Kicker(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 4, 0, 6),
      child: Text(
        text.toUpperCase(),
        style: context.text.labelMedium!.copyWith(
          color: AppTheme.secondaryInkOf(context),
        ),
      ),
    );
  }
}

// Gene - Oct 12, 2026: Sub-header banner grouping jobs within a calendar day by Barangay.
class _BarangayHeader extends StatelessWidget {
  final String barangay;
  final int count;

  const _BarangayHeader({required this.barangay, required this.count});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
      child: Row(
        children: [
          // Gene - Oct 12, 2026: Set location icon size to 20 to satisfy field UI standard floor.
          const Icon(
            Icons.location_on_rounded,
            size: 20,
            color: AppTheme.primary,
          ),
          const SizedBox(width: 6),
/*
          Text(
            barangay == 'Other Area' ? barangay : 'Brgy. $barangay',
            style: context.text.labelLarge!.copyWith(
              fontWeight: FontWeight.w700,
              color: AppTheme.brandInkOf(context),
            ),
          ),
*/
          // Gene - Oct 12, 2026: Expanded barangay label with ellipsis to prevent overflow at 200% text scale.
          Expanded(
            child: Text(
              barangay == 'Other Area' ? barangay : 'Brgy. $barangay',
              style: context.text.labelLarge!.copyWith(
                fontWeight: FontWeight.w700,
                color: AppTheme.brandInkOf(context),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: AppTheme.fillOf(context),
              borderRadius: BorderRadius.circular(10),
            ),
            // Gene - Oct 12, 2026: Used theme labelSmall token instead of literal fontSize.
            child: Text(
              '$count ${count == 1 ? 'job' : 'jobs'}',
              style: context.text.labelSmall!.copyWith(
                color: AppTheme.secondaryInkOf(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Gene - Nov, 28, 2026: Dedicated bottom section header for Rescheduled Job Orders across Date and Barangay groupings.
class _RescheduledSectionHeader extends StatelessWidget {
  final int count;

  const _RescheduledSectionHeader({required this.count});

  @override
  Widget build(BuildContext context) {
    final warningInk = AppTheme.warningInkOf(context);
    return Container(
      key: const ValueKey('rescheduled_group_header'),
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Row(
        children: [
          Icon(
            Icons.event_repeat_rounded,
            size: 20,
            color: warningInk,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Rescheduled',
              style: context.text.labelLarge!.copyWith(
                fontWeight: FontWeight.w700,
                color: warningInk,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: AppTheme.fillOf(context),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count ${count == 1 ? 'job' : 'jobs'}',
              style: context.text.labelSmall!.copyWith(
                color: AppTheme.secondaryInkOf(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One scheduled job as a status-rail card: distance in the lead column, the
/// subscriber, the ticket with the record id in brackets as the mono data
/// line, then icon-led detail lines at one size (address, plant ids, plan,
/// phone, email) with a copy button for the contact, the status word, and
/// the same three actions on every card: Navigate, Call, SMS. Tapping the
/// card opens the job.
/*
class _JobRow extends StatelessWidget {
  final JobOrderDto job;
  final VoidCallback onTap;

  const _JobRow({required this.job, required this.onTap});

  /// A plant value the server left blank or wrote as "0" is unassigned.
  static String? _assigned(String? raw) {
    final v = raw?.trim();
    return v == null || v.isEmpty || v == '0' ? null : v;
  }

  /// `202609051153198108414 (3980)`: the application ticket and the record id.
  static String ticketLine(JobOrderDto job) =>
      '${job.ticketNumber} (${job.id})';

  @override
  Widget build(BuildContext context) {
    final (label, rail, ink) = jobStatusWord(context, job);
    final place = [
      job.address.trim(),
      if (job.barangay?.isNotEmpty == true) job.barangay!,
      if (job.city?.isNotEmpty == true) job.city!,
    ].where((s) => s.isNotEmpty).join(', ');
    final napText = _assigned(job.nap) ??
        (job.napId != null && job.napId! > 0 ? 'NAP ${job.napId}' : null);
    final plant = [
      if (job.lcpId != null && job.lcpId! > 0) 'LCP ${job.lcpId}',
      if (napText != null) napText,
      if (_assigned(job.portId) != null) _assigned(job.portId)!,
    ].join(' · ');
    final phone = [
      if (job.contactNumber?.trim().isNotEmpty == true)
        job.contactNumber!.trim(),
      if (job.secondContactNumber != null) job.secondContactNumber!,
    ].join(' · ');
    final email = job.subscriberEmail;
    /*
    // Gene - Nov, 26, 2026: Disable Details, Navigate, Call, SMS, and Copy contact until technician taps Start (and re-lock on Finish).
    final isTimingLocked = job.canActivate && !job.isTimingInProgress;
    */
    // Gene - Dec, 8, 2026: lock Navigate, Call, SMS, Details, and Copy contact on rescheduled, completed, and unstarted jobs
    final isActionLocked = !job.isWorkUnlocked;

    return StatusRailRow(
      leading: distanceLabelFor(job),
      railColor: rail,
      statusInk: ink,
      headerBadge:
          (widget.assignmentSummary != null && !widget.assignmentSummary!.isEmpty)
              ? AssignmentBadge(summary: widget.assignmentSummary!)
              : null,
      title: job.customerName,
      data: ticketLine(job),
      extra: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (place.isNotEmpty)
            _DetailLine(icon: Icons.location_on_outlined, text: place),
          if (plant.isNotEmpty)
            _DetailLine(icon: Icons.hub_outlined, text: plant, mono: true),
          if (job.planName?.isNotEmpty == true)
            _DetailLine(icon: Icons.wifi_rounded, text: job.planName!),
          _ContactLines(phone: phone, email: email, job: job),
        ],
      ),
      statusLabel: label,
      onTap: onTap,
      actions: [
        StatusRailAction(
          icon: Icons.navigation_rounded,
          label: 'Navigate',
          onTap: () => navigateToJob(job),
        ),
        StatusRailAction(
          icon: Icons.call_rounded,
          label: 'Call',
          onTap: () => callJob(context, job),
        ),
        StatusRailAction(
          icon: Icons.sms_rounded,
          label: 'SMS',
          onTap: () => smsJob(context, job),
        ),
      ],
    );
  }
}
*/
// Gene - Oct 6, 2026: Made _JobRow expandable so secondary details (address, plant, contact, actions) are collapsed by default and toggleable via trailing chevron button.
// Gene - Oct 13, 2026: Added onOpenReport callback to trigger direct completion report creation from trailing shortcut.
/*
class _JobRow extends StatefulWidget {
  final JobOrderDto job;
  final VoidCallback onTap;
  final VoidCallback? onOpenReport;

  const _JobRow({required this.job, required this.onTap, this.onOpenReport});
*/
// Gene - Nov, 20, 2026: Added isNew and onMarkRead properties to _JobRow for unread NEW badge display and click-to-read tracking.
class _JobRow extends StatefulWidget {
  final JobOrderDto job;
  // Gene - Nov, 25, 2026: Added optional JobsSignals to drive Start/Finish timing bar directly from list rows.
  final JobsSignals? jobsSignals;
  // Gene - Nov, 26, 2026: Added optional ServiceOrdersSignals so Job rows know if a Service Order is already active.
  final ServiceOrdersSignals? serviceOrdersSignals;
  final bool isNew;
  final VoidCallback? onMarkRead;
  final VoidCallback onTap;
  final VoidCallback? onOpenReport;
  // Gene - Dec, 13, 2026: callback for completing a finished+reported JO directly from the list card
  final VoidCallback? onComplete;
  // Gene - Dec, 14, 2026: callbacks for Rescheduled and Failed buttons shown after Start
  final VoidCallback? onReschedule;
  final VoidCallback? onFail;

  // Gene - Nov, 28, 2026: Accept super.key so keyed test and list ordering assertions work across groupings.
  // Gene - Dec, 13, 2026: optional v14 assignmentSummary shown via StatusRailRow.headerBadge
  final OrderAssignmentSummary? assignmentSummary;

  /*
  const _JobRow({
    super.key,
    required this.job,
    this.jobsSignals,
    this.serviceOrdersSignals,
    this.assignmentSummary,
    this.isNew = false,
    this.onMarkRead,
    required this.onTap,
    this.onOpenReport,
    this.onComplete,
  });
  */
  const _JobRow({
    super.key,
    required this.job,
    this.jobsSignals,
    this.serviceOrdersSignals,
    this.assignmentSummary,
    this.isNew = false,
    this.onMarkRead,
    required this.onTap,
    this.onOpenReport,
    this.onComplete,
    this.onReschedule,
    this.onFail,
  });

  /// A plant value the server left blank or wrote as "0" is unassigned.
  static String? _assigned(String? raw) {
    final v = raw?.trim();
    return v == null || v.isEmpty || v == '0' ? null : v;
  }

  /// `202609051153198108414 (3980)`: the application ticket and the record id.
  static String ticketLine(JobOrderDto job) =>
      '${job.ticketNumber} (${job.id})';

  @override
  State<_JobRow> createState() => _JobRowState();
}

class _JobRowState extends State<_JobRow> {
  bool _isExpanded = false;
  // Gene - Dec, 14, 2026: lazily load server reference photos when JO dropdown expands
  JobOrderImagesDto? _serverImages;
  bool _loadingImages = false;
  bool _imagesLoaded = false;

  bool _needsRemoteReferenceImages(JobOrderDto job) {
    final signals = widget.jobsSignals;
    if (signals == null || signals.isJobNotAssigned(job.id)) return false;
    final hasLocalHouse =
        OrderReferencePhotosStrip.isLocallyRenderableOrHttp(job.houseFront);
    final rawLandmark = job.installationLandmarkImage?.trim() ?? '';
    final landmarkNeedsFetch = rawLandmark.isNotEmpty &&
        !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(rawLandmark);
    return !hasLocalHouse || landmarkNeedsFetch;
  }

  Future<void> _loadReferenceImages() async {
    final signals = widget.jobsSignals;
    if (signals == null || _loadingImages) return;
    if (mounted) setState(() => _loadingImages = true);
    try {
      final fetched = await signals.getJobOrderImages(widget.job.id);
      if (mounted) {
        setState(() {
          _serverImages = fetched;
          _imagesLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _imagesLoaded = true);
      }
    } finally {
      if (mounted) {
        setState(() => _loadingImages = false);
      }
    }
  }

  @override
  void didUpdateWidget(covariant _JobRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.job.id != widget.job.id ||
        oldWidget.job.updatedAt != widget.job.updatedAt) {
      _serverImages = null;
      _imagesLoaded = false;
      if (_isExpanded && _needsRemoteReferenceImages(widget.job)) {
        unawaited(_loadReferenceImages());
      }
    }
  }

  // Gene - Nov, 20, 2026: Mark job as read when its list card or expand chevron is tapped.
  void _toggleExpanded() {
    widget.onMarkRead?.call();
    /*
    setState(() => _isExpanded = !_isExpanded);
    */
    final nextExpanded = !_isExpanded;
    setState(() => _isExpanded = nextExpanded);
    if (nextExpanded &&
        !_imagesLoaded &&
        !_loadingImages &&
        _needsRemoteReferenceImages(widget.job)) {
      unawaited(_loadReferenceImages());
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final (label, rail, ink) = jobStatusWord(context, job);
    final place = [
      job.address.trim(),
      if (job.barangay?.isNotEmpty == true) job.barangay!,
      if (job.city?.isNotEmpty == true) job.city!,
    ].where((s) => s.isNotEmpty).join(', ');
    final napText = _JobRow._assigned(job.nap) ??
        (job.napId != null && job.napId! > 0 ? 'NAP ${job.napId}' : null);
    final plant = [
      if (job.lcpId != null && job.lcpId! > 0) 'LCP ${job.lcpId}',
      if (napText != null) napText,
      if (_JobRow._assigned(job.portId) != null) _JobRow._assigned(job.portId)!,
    ].join(' · ');
    final phone = [
      if (job.contactNumber?.trim().isNotEmpty == true)
        job.contactNumber!.trim(),
      if (job.secondContactNumber != null) job.secondContactNumber!,
    ].join(' · ');
    final email = job.subscriberEmail;
    /*
    // Gene - Nov, 26, 2026: Disable Details, Navigate, Call, SMS, and Copy contact until technician taps Start (and re-lock on Finish).
    final isTimingLocked = job.canActivate && !job.isTimingInProgress;
    */
    // Gene - Dec, 8, 2026: lock Navigate, Call, SMS, Details, and Copy contact on rescheduled, completed, and unstarted jobs
    final isActionLocked = !job.isWorkUnlocked;

/*
    return StatusRailRow(
      leading: distanceLabelFor(job),
      railColor: rail,
      statusInk: ink,
      headerBadge:
          (widget.assignmentSummary != null && !widget.assignmentSummary!.isEmpty)
              ? AssignmentBadge(summary: widget.assignmentSummary!)
              : null,
      title: job.customerName,
      data: _JobRow.ticketLine(job),
      trailing: IconButton(
        key: ValueKey('job_expand_toggle_${job.id}'),
        icon: Icon(
          _isExpanded
              ? Icons.keyboard_arrow_up_rounded
              : Icons.keyboard_arrow_down_rounded,
          color: AppTheme.secondaryInkOf(context),
        ),
        tooltip: _isExpanded ? 'Collapse details' : 'Expand details',
        onPressed: () => setState(() => _isExpanded = !_isExpanded),
      ),
      extra: _isExpanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (place.isNotEmpty)
                  _DetailLine(icon: Icons.location_on_outlined, text: place),
                if (plant.isNotEmpty)
                  _DetailLine(
                      icon: Icons.hub_outlined, text: plant, mono: true),
                if (job.planName?.isNotEmpty == true)
                  _DetailLine(icon: Icons.wifi_rounded, text: job.planName!),
                // _ContactLines(phone: phone, email: email, job: job),
                /*
                _ContactLines(
                  phone: phone,
                  email: email,
                  job: job,
                  enabled: !isTimingLocked,
                ),
                */
                _ContactLines(
                  phone: phone,
                  email: email,
                  job: job,
                  enabled: !isActionLocked,
                ),
              ],
            )
          : null,
      statusLabel: label,
      onTap: widget.onTap,
      actions: _isExpanded
          ? [
              StatusRailAction(
                icon: Icons.navigation_rounded,
                label: 'Navigate',
                onTap: () => navigateToJob(job),
              ),
              StatusRailAction(
                icon: Icons.call_rounded,
                label: 'Call',
                onTap: () => callJob(context, job),
              ),
              StatusRailAction(
                icon: Icons.sms_rounded,
                label: 'SMS',
                onTap: () => smsJob(context, job),
              ),
            ]
          : null,
    );
*/
    // Gene - Oct 13, 2026: Made card tap toggle expand/collapse so tapping the card never triggers accidental navigation, and moved Details navigation to a dedicated action button at the end of the action footer.
    return StatusRailRow(
      leading: distanceLabelFor(job),
      railColor: rail,
      statusInk: ink,
      headerBadge:
          (widget.assignmentSummary != null && !widget.assignmentSummary!.isEmpty)
              ? AssignmentBadge(summary: widget.assignmentSummary!)
              : null,
      title: job.customerName,
      data: _JobRow.ticketLine(job),
      /*
      trailing: IconButton(
        key: ValueKey('job_expand_toggle_${job.id}'),
        icon: Icon(
          _isExpanded
              ? Icons.keyboard_arrow_up_rounded
              : Icons.keyboard_arrow_down_rounded,
          color: AppTheme.secondaryInkOf(context),
        ),
        tooltip: _isExpanded ? 'Collapse details' : 'Expand details',
        onPressed: () => setState(() => _isExpanded = !_isExpanded),
      ),
      */
      /*
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('job_expand_toggle_${job.id}'),
            icon: Icon(
              _isExpanded
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              color: AppTheme.secondaryInkOf(context),
            ),
            tooltip: _isExpanded ? 'Collapse details' : 'Expand details',
            onPressed: () => setState(() => _isExpanded = !_isExpanded),
          ),
          IconButton(
            key: ValueKey('job_report_shortcut_${job.id}'),
            icon: const Icon(
              Icons.chevron_right_rounded,
              color: AppTheme.primary,
            ),
            tooltip: 'Open report',
            onPressed: widget.onOpenReport,
          ),
        ],
      ),
      */
      // Gene - Oct 13, 2026: Positioned expand toggle chevron inside the card body, and dedicated trailing '>' button separated by vertical hairline divider.
      expandToggle: IconButton(
        key: ValueKey('job_expand_toggle_${job.id}'),
        icon: Icon(
          _isExpanded
              ? Icons.keyboard_arrow_up_rounded
              : Icons.keyboard_arrow_down_rounded,
          color: AppTheme.secondaryInkOf(context),
        ),
        tooltip: _isExpanded ? 'Collapse details' : 'Expand details',
        // Gene - Nov, 20, 2026: Use _toggleExpanded so chevron tap also marks the job as read.
        // onPressed: () => setState(() => _isExpanded = !_isExpanded),
        onPressed: _toggleExpanded,
      ),
      /*
      trailing: Tooltip(
        message: 'Open report',
        child: InkWell(
          key: ValueKey('job_report_shortcut_${job.id}'),
          onTap: widget.onOpenReport,
          child: const SizedBox(
            width: 48,
            child: Center(
              child: Icon(
                Icons.chevron_right_rounded,
                size: 26,
                color: AppTheme.primary,
              ),
            ),
          ),
        ),
      ),
      */
      // Gene - Oct 13, 2026: Disabled report shortcut button '>' for rescheduled jobs to prevent opening reports or modifying records.
      // Gene - Nov, 25, 2026: Also gate report shortcut until technician taps Start (and re-lock after Finish).
      trailing: () {
        /*
        final isRescheduled =
            job.isRescheduled || job.siteException == SiteException.reschedule;
        final isTimingLocked = job.canActivate && !job.isTimingInProgress;
        final isLocked = isRescheduled || isTimingLocked;
        final tooltip = isRescheduled
            ? 'Rescheduled (report locked)'
            : isTimingLocked
                ? (job.isTimingFinished
                    ? 'Work finished (report locked)'
                    : 'Tap Start to open report')
                : 'Open report';
        */
        final isRescheduled = job.isRescheduledOrder;
        final isLocked = isRescheduled || isActionLocked;
        final tooltip = isRescheduled
            ? 'Rescheduled (report locked)'
            : isActionLocked
                ? (job.isTimingFinished
                    ? 'Work finished (report locked)'
                    : 'Tap Start to open report')
                : 'Open report';
        return Tooltip(
          message: tooltip,
          child: InkWell(
            key: ValueKey('job_report_shortcut_${job.id}'),
            onTap: isLocked
                ? null
                : () {
                    widget.onMarkRead?.call();
                    widget.onOpenReport?.call();
                  },
            child: SizedBox(
              width: 48,
              child: Center(
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 26,
                  color: isLocked
                      ? (Theme.of(context).brightness == Brightness.dark
                          ? Colors.white24
                          : Colors.black26)
                      : AppTheme.primary,
                ),
              ),
            ),
          ),
        );
      }(),
      /*
      extra: _isExpanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (place.isNotEmpty)
                  _DetailLine(icon: Icons.location_on_outlined, text: place),
                if (plant.isNotEmpty)
                  _DetailLine(
                      icon: Icons.hub_outlined, text: plant, mono: true),
                if (job.planName?.isNotEmpty == true)
                  _DetailLine(icon: Icons.wifi_rounded, text: job.planName!),
                // _ContactLines(phone: phone, email: email, job: job),
                /*
                _ContactLines(
                  phone: phone,
                  email: email,
                  job: job,
                  enabled: !isTimingLocked,
                ),
                */
                _ContactLines(
                  phone: phone,
                  email: email,
                  job: job,
                  enabled: !isActionLocked,
                ),
              ],
            )
          : null,
      */
      // Gene - Dec, 12, 2026: hide address, phone, and email until the record is started
      extra: _isExpanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isActionLocked && place.isNotEmpty)
                  _DetailLine(icon: Icons.location_on_outlined, text: place),
                if (plant.isNotEmpty)
                  _DetailLine(
                      icon: Icons.hub_outlined, text: plant, mono: true),
                if (job.planName?.isNotEmpty == true)
                  _DetailLine(icon: Icons.wifi_rounded, text: job.planName!),
                if (!isActionLocked)
                  _ContactLines(
                    phone: phone,
                    email: email,
                    job: job,
                    enabled: true,
                  )
                else
                  _DetailLine(
                    key: ValueKey('job_contact_locked_${job.id}'),
                    icon: Icons.lock_outline_rounded,
                    text: job.isViewOnlyOrder
                        ? 'Address & contact hidden'
                        : job.isTimingFinished
                            ? 'Tap Start Again to view address & contact'
                            : 'Start record to view address & contact',
                  ),
                // Gene - Dec, 14, 2026: show Land Mark and Front of House photos whenever JO dropdown is expanded
                OrderReferencePhotosStrip(
                  key: ValueKey('job_reference_photos_${job.id}'),
                  landmarkCardKey: ValueKey('job_landmark_photo_${job.id}'),
                  houseFrontCardKey: ValueKey('job_house_front_photo_${job.id}'),
                  landmarkValue: job.installationLandmarkImage,
                  landmarkBytes: _serverImages?.installationLandmark?.bytes,
                  houseFrontValue: job.houseFront,
                  houseFrontBytes: _serverImages?.houseFront?.bytes,
                  isLoading: _loadingImages,
                  allowExternalNavigation: !isActionLocked,
                ),
              ],
            )
          : null,
      statusLabel: label,
      // Gene - Nov, 20, 2026: Pass isNew flag to StatusRailRow and mark job as read on card tap.
      isNew: widget.isNew,
      // onTap: () => setState(() => _isExpanded = !_isExpanded),
      onTap: _toggleExpanded,
/*
      actions: _isExpanded
          ? [
              StatusRailAction(
                icon: Icons.navigation_rounded,
                label: 'Navigate',
                onTap: () => navigateToJob(job),
              ),
              StatusRailAction(
                icon: Icons.call_rounded,
                label: 'Call',
                onTap: () => callJob(context, job),
              ),
              StatusRailAction(
                icon: Icons.sms_rounded,
                label: 'SMS',
                onTap: () => smsJob(context, job),
              ),
              StatusRailAction(
                icon: Icons.assignment_outlined,
                label: 'Details',
                onTap: widget.onTap,
              ),
            ]
          : null,
*/
/*
      // Gene - Oct 13, 2026: Always show action buttons at the bottom of the card/list item, decoupled from expand/collapse.
      actions: [
        StatusRailAction(
          icon: Icons.navigation_rounded,
          label: 'Navigate',
          onTap: () => navigateToJob(job),
        ),
        StatusRailAction(
          icon: Icons.call_rounded,
          label: 'Call',
          onTap: () => callJob(context, job),
        ),
        StatusRailAction(
          icon: Icons.sms_rounded,
          label: 'SMS',
          onTap: () => smsJob(context, job),
        ),
        StatusRailAction(
          icon: Icons.assignment_outlined,
          label: 'Details',
          onTap: widget.onTap,
        ),
      ],
*/
      /*
      // Gene - Nov, 20, 2026: Mark job as read when interacting with any footer action (Navigate, Call, SMS, or Details).
      // Gene - Nov, 25, 2026: Added Start/Finish WorkTimingBar for active Job Orders above card footer actions.
      // Gene - Nov, 26, 2026: Hide Start when another Job Order or Service Order is already active, and disable Navigate/Call/SMS/Details while locked.
      timingBar: (job.canActivate && widget.jobsSignals != null)
          ? Watch((context) {
              final busy =
                  widget.jobsSignals!.busyTimingJobIds.value.contains(job.id);
              final activeJob = widget.jobsSignals!.activeStartedJob.value;
              final activeServiceOrder =
                  widget.serviceOrdersSignals?.activeStartedOrder.value;
              final hasOtherActiveOrder =
                  (activeJob != null && activeJob.id != job.id) ||
                      activeServiceOrder != null;
              return WorkTimingBar(
                status: job.workTimingStatus,
                startTime: job.effectiveTimingStart,
                endTime: job.effectiveTimingEnd,
                sessionCount: job.clockSessionCount,
                isBusy: busy,
                hideStart: hasOtherActiveOrder,
                startButtonKey: ValueKey('job_start_button_${job.id}'),
      */
      /*
      // Gene - Nov, 28, 2026: Suppress timingBar for rescheduled onsite exceptions (unless already in progress), check in-flight busy IDs, and pass an informative lockedHint.
      timingBar: (job.canActivate &&
              (job.siteException != SiteException.reschedule ||
                  job.isTimingInProgress) &&
              widget.jobsSignals != null)
      */
      // Gene - Dec, 8, 2026: hide Start button on rescheduled and history jobs while still letting an active timer finish
      timingBar: ((job.canActivate || job.isTimingInProgress) &&
              !job.isHistory &&
              (!job.isRescheduledOrder || job.isTimingInProgress) &&
              widget.jobsSignals != null)
          ? Watch((context) {
              final busy =
                  widget.jobsSignals!.busyTimingJobIds.value.contains(job.id);
              final activeJob = widget.jobsSignals!.activeStartedJob.value;
              final activeServiceOrder =
                  widget.serviceOrdersSignals?.activeStartedOrder.value;
              final hasOtherBusyJob = widget.jobsSignals!.busyTimingJobIds.value
                  .any((id) => id != job.id);
              final hasOtherBusyOrder = widget.serviceOrdersSignals
                      ?.busyTimingOrderIds.value.isNotEmpty ??
                  false;
              final hasOtherActiveOrder =
                  (activeJob != null && activeJob.id != job.id) ||
                      activeServiceOrder != null ||
                      hasOtherBusyJob ||
                      hasOtherBusyOrder;
              final lockedHint = (activeJob != null && activeJob.id != job.id)
                  ? 'Finish JO #${activeJob.id} first'
                  : activeServiceOrder != null
                      ? 'Finish ${activeServiceOrder.accountNumber} first'
                      : 'Finish active order first';
              // Gene - Dec, 14, 2026: wire cumulative time and tap-to-history on JO timing bar
              final clockSummary =
                  widget.jobsSignals!.workClocks.orderSummaryFor(
                WorkClockEntityType.jobOrder,
                job.id,
              );
              /*
              return WorkTimingBar(
                status: job.workTimingStatus,
                startTime: job.effectiveTimingStart,
                endTime: job.effectiveTimingEnd,
                sessionCount: job.clockSessionCount,
                isBusy: busy,
                hideStart: hasOtherActiveOrder,
                lockedHint: lockedHint,
                startButtonKey: ValueKey('job_start_button_${job.id}'),
                finishButtonKey: ValueKey('job_finish_button_${job.id}'),
                finishedButtonKey: ValueKey('job_finished_button_${job.id}'),
              */
              return WorkTimingBar(
                status: job.workTimingStatus,
                startTime: job.effectiveTimingStart,
                endTime: job.effectiveTimingEnd,
                sessionCount: clockSummary.sessionCount > 0
                    ? clockSummary.sessionCount
                    : job.clockSessionCount,
                totalCompletedSeconds: clockSummary.totalCompletedSeconds,
                clockRecordKey: ValueKey('job_clock_record_${job.id}'),
                onTapClockRecord: () {
                  widget.onMarkRead?.call();
                  OrderClockHistorySheet.show(
                    context: context,
                    entityType: WorkClockEntityType.jobOrder,
                    entityId: job.id,
                    orderTitle: 'JO #${job.id} · ${job.customerName}',
                    workClockSignals: widget.jobsSignals!.workClocks,
                    fallbackStartTime: job.effectiveTimingStart,
                    fallbackEndTime: job.effectiveTimingEnd,
                    fallbackTechnicianName: job.assignedEmail,
                  );
                },
                isBusy: busy,
                hideStart: hasOtherActiveOrder,
                lockedHint: lockedHint,
                startButtonKey: ValueKey('job_start_button_${job.id}'),
                finishButtonKey: ValueKey('job_finish_button_${job.id}'),
                finishedButtonKey: ValueKey('job_finished_button_${job.id}'),
                onStart: () async {
                  widget.onMarkRead?.call();
                  // final warning = await widget.jobsSignals!.startJob(job);
                  final warning = await widget.jobsSignals!.startJob(
                    job,
                    hasOtherActiveOrder: hasOtherActiveOrder,
                  );
                  if (warning != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(warning),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                onFinish: () async {
                  widget.onMarkRead?.call();
                  final warning = await widget.jobsSignals!.finishJob(job);
                  if (warning != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(warning),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                // Gene - Dec, 13, 2026: show Complete button beside Start Again once report is saved and work timing is finished
                trailingAction:
                    (job.isReadyToComplete && widget.onComplete != null)
                        ? FilledButton.icon(
                            key: ValueKey('job_complete_button_${job.id}'),
                            onPressed: busy
                                ? null
                                : () {
                                    widget.onMarkRead?.call();
                                    widget.onComplete?.call();
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.success,
                              foregroundColor: Colors.white,
                              minimumSize: const Size(124, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            icon:
                                const Icon(Icons.check_circle_rounded, size: 20),
                            label: const Text('Complete'),
                          )
                        : null,
                // Gene - Dec, 14, 2026: show Rescheduled and Failed buttons beside Finish after Start
                trailingActions: (job.workTimingStatus ==
                            WorkTimingStatus.inProgress &&
                        job.isWorkUnlocked)
                    ? [
                        if (widget.onReschedule != null)
                          WorkStatusQuickActionButton(
                            key: ValueKey('job_reschedule_button_${job.id}'),
                            label: 'Rescheduled',
                            icon: Icons.event_repeat_rounded,
                            inkColor: AppTheme.warningInkOf(context),
                            borderColor:
                                AppTheme.warning.withValues(alpha: 0.5),
                            onPressed: busy
                                ? null
                                : () {
                                    widget.onMarkRead?.call();
                                    widget.onReschedule?.call();
                                  },
                          ),
                        if (widget.onFail != null)
                          WorkStatusQuickActionButton(
                            key: ValueKey('job_failed_button_${job.id}'),
                            label: 'Failed',
                            icon: Icons.cancel_outlined,
                            inkColor: AppTheme.dangerInkOf(context),
                            borderColor: AppTheme.danger.withValues(alpha: 0.5),
                            onPressed: busy
                                ? null
                                : () {
                                    widget.onMarkRead?.call();
                                    widget.onFail?.call();
                                  },
                          ),
                      ]
                    : const [],
              );
            })
          : null,
      // actions: [
      //   StatusRailAction(
      //     icon: Icons.navigation_rounded,
      //     label: 'Navigate',
      //     onTap: () {
      //       widget.onMarkRead?.call();
      //       /*
      //       navigateToJob(job);
      //       */
      //       // Gene - Nov, 23, 2026: Pass BuildContext so Always Ask navigation preference can present app chooser sheet.
      //       navigateToJob(job, context: context);
      //     },
      //   ),
      //   StatusRailAction(
      //     icon: Icons.call_rounded,
      //     label: 'Call',
      //     onTap: () {
      //       widget.onMarkRead?.call();
      //       callJob(context, job);
      //     },
      //   ),
      //   StatusRailAction(
      //     icon: Icons.sms_rounded,
      //     label: 'SMS',
      //     onTap: () {
      //       widget.onMarkRead?.call();
      //       smsJob(context, job);
      //     },
      //   ),
      //   StatusRailAction(
      //     icon: Icons.assignment_outlined,
      //     label: 'Details',
      //     onTap: widget.onTap,
      //   ),
      // ],
      /*
      actions: [
        StatusRailAction(
          key: ValueKey('job_action_navigate_${job.id}'),
          icon: Icons.navigation_rounded,
          label: 'Navigate',
          onTap: isTimingLocked
              ? null
              : () {
                  widget.onMarkRead?.call();
                  navigateToJob(job, context: context);
                },
        ),
        StatusRailAction(
          key: ValueKey('job_action_call_${job.id}'),
          icon: Icons.call_rounded,
          label: 'Call',
          onTap: isTimingLocked
              ? null
              : () {
                  widget.onMarkRead?.call();
                  callJob(context, job);
                },
        ),
        StatusRailAction(
          key: ValueKey('job_action_sms_${job.id}'),
          icon: Icons.sms_rounded,
          label: 'SMS',
          onTap: isTimingLocked
              ? null
              : () {
                  widget.onMarkRead?.call();
                  smsJob(context, job);
                },
        ),
        StatusRailAction(
          key: ValueKey('job_action_details_${job.id}'),
          icon: Icons.assignment_outlined,
          label: 'Details',
          onTap: isTimingLocked ? null : widget.onTap,
        ),
      ],
      */
      actions: [
        StatusRailAction(
          key: ValueKey('job_action_navigate_${job.id}'),
          icon: Icons.navigation_rounded,
          label: 'Navigate',
          onTap: isActionLocked
              ? null
              : () {
                  widget.onMarkRead?.call();
                  navigateToJob(job, context: context);
                },
        ),
        StatusRailAction(
          key: ValueKey('job_action_call_${job.id}'),
          icon: Icons.call_rounded,
          label: 'Call',
          onTap: isActionLocked
              ? null
              : () {
                  widget.onMarkRead?.call();
                  callJob(context, job);
                },
        ),
        StatusRailAction(
          key: ValueKey('job_action_sms_${job.id}'),
          icon: Icons.sms_rounded,
          label: 'SMS',
          onTap: isActionLocked
              ? null
              : () {
                  widget.onMarkRead?.call();
                  smsJob(context, job);
                },
        ),
        StatusRailAction(
          key: ValueKey('job_action_details_${job.id}'),
          icon: Icons.assignment_outlined,
          label: 'Details',
          /*
          onTap: isActionLocked ? null : widget.onTap,
          */
          // Gene - Dec, 13, 2026: allow opening Details once report is saved and work timing is finished
          onTap: (isActionLocked && !job.isReadyToComplete) ? null : widget.onTap,
        ),
      ],
    );
  }
}

/// One detail line on a job card: a muted 18px icon and body text that wraps.
/// Every line uses the same body role so address, plan, phone and email read
/// at one size.
class _DetailLine extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool mono;

/*
  const _DetailLine(
      {required this.icon, required this.text, this.mono = false});
*/
  // Gene - Dec, 12, 2026: accept key on _DetailLine for locked contact row assertions
  const _DetailLine(
      {super.key, required this.icon, required this.text, this.mono = false});

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.secondaryInkOf(context);
    final base = mono ? context.text.bodyLarge! : context.text.bodyMedium!;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 18, color: muted),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: base.copyWith(color: muted),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Phone and email lines with one Copy contact button beside them, so the
/// technician can read a number back to a caller or paste both into a
/// message. Reads "No contact on file" when the order carries neither.
class _ContactLines extends StatelessWidget {
  final String phone;
  final String? email;
  final JobOrderDto job;
  // Gene - Nov, 26, 2026: Gate Copy contact button until Job Order is started.
  final bool enabled;

  const _ContactLines({
    required this.phone,
    required this.email,
    required this.job,
    this.enabled = true,
  });

  /// What the copy button puts on the clipboard: `phone · email`.
  static String copyText(JobOrderDto job) => [
        if (job.contactNumber?.trim().isNotEmpty == true)
          job.contactNumber!.trim(),
        if (job.secondContactNumber != null) job.secondContactNumber!,
        if (job.subscriberEmail != null) job.subscriberEmail!,
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    if (phone.isEmpty && email == null) {
      return const _DetailLine(
          icon: Icons.person_off_outlined, text: 'No contact on file');
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (phone.isNotEmpty)
                _DetailLine(icon: Icons.call_outlined, text: phone),
              if (email != null)
                _DetailLine(icon: Icons.alternate_email_rounded, text: email!),
            ],
          ),
        ),
        const SizedBox(width: 4),
        /*
        IconButton(
          tooltip: 'Copy contact',
          icon: const Icon(Icons.copy_rounded, size: 20),
          onPressed: enabled
              ? () {
                  final text = copyText(job);
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Copied $text'),
                    behavior: SnackBarBehavior.floating,
                  ));
                }
              : null,
        ),
        */
        // Gene - Dec, 8, 2026: add key to Copy contact button for lock assertions
        IconButton(
          key: ValueKey('job_copy_contact_${job.id}'),
          tooltip: 'Copy contact',
          icon: const Icon(Icons.copy_rounded, size: 20),
          onPressed: enabled
              ? () {
                  final text = copyText(job);
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Copied $text'),
                    behavior: SnackBarBehavior.floating,
                  ));
                }
              : null,
        ),
      ],
    );
  }
}

/// The one status word for a scheduled job and its rail and ink colours.
/*
(String, Color, Color) jobStatusWord(BuildContext context, JobOrderDto j) {
  if (!j.isSynced) {
    return ('Pending sync', AppTheme.warning, AppTheme.warningInkOf(context));
  }
  if (j.isRescheduled) {
    return ('Rescheduled', AppTheme.warning, AppTheme.warningInkOf(context));
  }
  switch (j.onsiteStatus?.trim().toLowerCase()) {
    case 'failed':
      return ('Failed', AppTheme.danger, AppTheme.dangerInkOf(context));
    case 'reschedule':
      return ('Reschedule', AppTheme.warning, AppTheme.warningInkOf(context));
    case 'in progress':
    case 'inprogress':
      return ('In progress', AppTheme.info, AppTheme.infoInkOf(context));
    default:
      return ('Scheduled', AppTheme.info, AppTheme.infoInkOf(context));
  }
}
*/
// Gene - Oct 3, 2026: Check j.isInProgress before falling back to onsiteStatus so office status 'In Progress' / 'Inprogress' displays 'In progress' badge rather than falling through to 'Scheduled' when onsiteStatus is null or empty.
(String, Color, Color) jobStatusWord(BuildContext context, JobOrderDto j) {
  if (!j.isSynced) {
    return ('Pending sync', AppTheme.warning, AppTheme.warningInkOf(context));
  }
  if (j.isRescheduled) {
    return ('Rescheduled', AppTheme.warning, AppTheme.warningInkOf(context));
  }
  // Gene - Dec, 14, 2026: style Failed status before checking onsite fallbacks
  if (j.isFailed) {
    return ('Failed', AppTheme.danger, AppTheme.dangerInkOf(context));
  }
  // Gene - Dec, 13, 2026: surface Ready to complete badge after Finish when report is filed
  if (j.isReadyToComplete) {
    return (
      'Ready to complete',
      AppTheme.success,
      AppTheme.successInkOf(context),
    );
  }
  if (j.isInProgress) {
    return ('In progress', AppTheme.info, AppTheme.infoInkOf(context));
  }
  switch (j.onsiteStatus?.trim().toLowerCase()) {
    case 'failed':
      return ('Failed', AppTheme.danger, AppTheme.dangerInkOf(context));
    case 'reschedule':
      return ('Reschedule', AppTheme.warning, AppTheme.warningInkOf(context));
    case 'in progress':
    case 'inprogress':
      return ('In progress', AppTheme.info, AppTheme.infoInkOf(context));
    default:
      return ('Scheduled', AppTheme.info, AppTheme.infoInkOf(context));
  }
}

/// `2 saved on phone · send when online` with a Sync now button. Side by
/// side at ordinary text sizes; stacked above a 1.2 text scale so the button
/// never squeezes the sentence into a tall sliver.
class _PendingSyncLine extends StatelessWidget {
  final int pending;
  final VoidCallback onSync;

  const _PendingSyncLine({required this.pending, required this.onSync});

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final line = Row(
      children: [
        Icon(Icons.cloud_off_rounded,
            size: 20, color: AppTheme.warningInkOf(context)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '$pending saved on phone · '
            '${pending == 1 ? 'sends' : 'send'} when online',
            style: context.text.bodySmall,
          ),
        ),
      ],
    );
    final button = TextButton(onPressed: onSync, child: const Text('Sync now'));

    if (scale > 1.2) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [line, button],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
      child: Row(children: [Expanded(child: line), button]),
    );
  }
}
