// Gene - Nov, 26, 2026: Work Timing History screen & per-order timing sessions card showing Start/Finish/Stop date+time filtered by userId and date.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/database/daos/work_timing_history_dao.dart';
import '../../../core/database/models/work_clock_session.dart';
import '../../../core/database/models/work_timing_entry.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/work_timing_bar.dart';
import '../../jobs/screens/job_order_detail_screen.dart';
import '../../jobs/signals/jobs_signals.dart';
import '../../lcp_nap/signals/lcp_nap_signals.dart';
import '../../service_orders/screens/service_order_detail_screen.dart';
import '../../service_orders/signals/service_orders_signals.dart';
import '../../teams/signals/teams_signals.dart';
import '../../work_clocks/signals/work_clock_signals.dart';

/// Displays recorded technician Start -> Finish/Stop work timing sessions,
/// filtered by technician `userId`, calendar date, and order type.
class WorkTimingHistoryScreen extends StatefulWidget {
  final WorkTimingHistoryDao? dao;
  // Gene - Dec, 13, 2026: support WorkClocks v2 reactive history, remote fetch, and order deep-links
  final WorkClockSignals? workClockSignals;
  final JobsSignals? jobsSignals;
  final ServiceOrdersSignals? serviceOrdersSignals;
  final LcpNapSignals? lcpNapSignals;
  final TeamsSignals? teamsSignals;
  final String? initialUserId;
  final String? initialOrderType;
  final DateTime? initialDate;

  const WorkTimingHistoryScreen({
    super.key,
    required this.dao,
    this.workClockSignals,
    this.jobsSignals,
    this.serviceOrdersSignals,
    this.lcpNapSignals,
    this.teamsSignals,
    this.initialUserId,
    this.initialOrderType,
    this.initialDate,
  });

  @override
  State<WorkTimingHistoryScreen> createState() =>
      _WorkTimingHistoryScreenState();
}

class _WorkTimingHistoryScreenState extends State<WorkTimingHistoryScreen> {
  late DateTime _selectedDate;
  late bool _showAllDates;
  late String _orderTypeFilter; // 'ALL', 'JOB_ORDER', or 'SERVICE_ORDER'
  // Gene - Dec, 13, 2026: v2 clock status filter, date range window, and paginated remote history state
  String _statusFilter = 'ALL'; // ALL | RUNNING | COMPLETED | CANCELLED
  List<WorkClockSession> _remoteItems = const [];
  bool _loadingRemote = false;
  int _remotePage = 1;
  int _remoteTotalPages = 1;

  @override
  void initState() {
    super.initState();
    _selectedDate = widget.initialDate ?? DateTime.now();
    _showAllDates = widget.workClockSignals != null && widget.initialDate == null;
    _orderTypeFilter = widget.initialOrderType ?? 'ALL';
    if (widget.workClockSignals != null) {
      unawaited(_fetchRemotePage(page: 1));
    }
  }

  Future<void> _fetchRemotePage({required int page}) async {
    final wc = widget.workClockSignals;
    if (wc == null || _loadingRemote) return;
    if (mounted) setState(() => _loadingRemote = true);
    try {
      final result = await wc.fetchOnlineHistory(
        entityType: _orderTypeFilter == 'ALL' ? null : _orderTypeFilter,
        status: _statusFilter == 'ALL' ? null : _statusFilter,
        pageNumber: page,
        pageSize: 50,
      );
      if (!mounted || result == null) return;
      setState(() {
        _remotePage = result.pageNumber;
        _remoteTotalPages = result.totalPages;
        if (page <= 1) {
          _remoteItems = result.items;
        } else {
          final merged = <String, WorkClockSession>{
            for (final item in _remoteItems) item.id: item,
            for (final item in result.items) item.id: item,
          };
          _remoteItems = merged.values.toList();
        }
      });
    } finally {
      if (mounted) setState(() => _loadingRemote = false);
    }
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(now.year - 3),
      lastDate: DateTime(now.year + 1),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedDate = picked;
        _showAllDates = false;
      });
    }
  }

  void _openOrderFromSession(WorkClockSession session) {
    if (session.isJobOrder) {
      final js = widget.jobsSignals;
      final job = js?.allJobs.value
          .where((j) => j.id == session.entityId)
          .firstOrNull;
      if (js != null && job != null) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => JobOrderDetailScreen(
              jobId: job.id,
              jobsSignals: js,
              lcpNapSignals: widget.lcpNapSignals,
              teamsSignals: widget.teamsSignals,
              workClockSignals: widget.workClockSignals,
              readOnly: job.isHistory,
            ),
          ),
        );
        return;
      }
    } else {
      final sos = widget.serviceOrdersSignals;
      final order = sos?.allOrders.value
          .where((o) => o.id == session.entityId)
          .firstOrNull;
      if (sos != null && order != null) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ServiceOrderDetailScreen(
              orderId: order.id,
              signals: sos,
              lcpNapSignals: widget.lcpNapSignals,
              jobsSignals: widget.jobsSignals,
              teamsSignals: widget.teamsSignals,
              workClockSignals: widget.workClockSignals,
              readOnly: order.isHistory,
            ),
          ),
        );
        return;
      }
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${session.displayOrderReference} is not currently cached on this phone.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wc = widget.workClockSignals;
    if (wc != null) {
      return _buildV2ClockHistoryScaffold(context, wc);
    }
    return _buildLegacyScaffold(context);
  }

  Widget _buildV2ClockHistoryScaffold(
    BuildContext context,
    WorkClockSignals wc,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final userName = resolveTimingUserName();

    return Scaffold(
      appBar: AppBar(
        title: const Text('My Clock History'),
        actions: [
          IconButton(
            key: const ValueKey('clock_history_refresh_button'),
            tooltip: 'Refresh history',
            onPressed:
                _loadingRemote ? null : () => _fetchRemotePage(page: 1),
            icon: _loadingRemote
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(CupertinoIcons.arrow_2_circlepath),
          ),
        ],
      ),
      body: Watch((context) {
        final uid = wc.currentUserId;
        final byUid = <String, WorkClockSession>{};
        for (final r in _remoteItems) {
          if (uid <= 0 || r.userId == uid || r.userId == 0) {
            byUid[r.id] = r;
          }
        }
        // Local rows win so offline updates/notes show immediately before sync.
        for (final local in wc.allSessions.value) {
          if (uid <= 0 ? local.userId == 0 : (local.userId == uid || local.userId == 0)) {
            byUid[local.id] = local;
          }
        }
        final merged = byUid.values.toList()
          ..sort((a, b) => b.startedAtUtc.compareTo(a.startedAtUtc));

        final selectedKey = formatTimingDateKey(_selectedDate);
        final filtered = merged.where((s) {
          if (!_showAllDates && formatTimingDateKey(s.startedAtUtc) != selectedKey) {
            return false;
          }
          if (_orderTypeFilter != 'ALL' &&
              WorkClockEntityType.normalize(s.entityType) != _orderTypeFilter) {
            return false;
          }
          if (_statusFilter != 'ALL' &&
              WorkClockStatus.normalize(s.status) != _statusFilter) {
            return false;
          }
          return true;
        }).toList();

        final nowUtc = DateTime.now().toUtc();
        var totalCompletedSecs = 0;
        var countedSessions = 0;
        for (final s in filtered) {
          if (s.isCancelled) continue;
          countedSessions++;
          totalCompletedSecs += s.elapsedSecondsAt(nowUtc);
        }

        /*
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.hairlineOf(context)),
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Icon(
                          Icons.badge_outlined,
                          size: 20,
                          color: AppTheme.infoInkOf(context),
                        ),
                        Text(
                          userName != null && userName.isNotEmpty
                              ? (uid > 0 ? '$userName · ID $uid' : userName)
                              : (uid > 0 ? 'Technician ID $uid' : 'Technician'),
                          style: context.text.labelLarge,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      IconButton(
                        key: const ValueKey('timing_history_prev_day'),
                        tooltip: 'Previous day',
                        constraints: const BoxConstraints(
                          minWidth: AppTheme.minTarget,
                          minHeight: AppTheme.minTarget,
                        ),
                        onPressed: () {
                          setState(() {
                            _selectedDate =
                                _selectedDate.subtract(const Duration(days: 1));
                            _showAllDates = false;
                          });
                        },
                        icon: const Icon(Icons.chevron_left_rounded, size: 24),
                      ),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('timing_history_date_picker'),
                          onPressed: _pickDate,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, AppTheme.minTarget),
                          ),
                          icon: const Icon(
                            Icons.calendar_today_rounded,
                            size: 20,
                          ),
                          label: Text(
                            _showAllDates
                                ? 'All Dates'
                                : (_isSameDay(_selectedDate, DateTime.now())
                                    ? 'Today · ${formatTimingDateFull(_selectedDate)}'
                                    : formatTimingDateFull(_selectedDate)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('timing_history_next_day'),
                        tooltip: 'Next day',
                        constraints: const BoxConstraints(
                          minWidth: AppTheme.minTarget,
                          minHeight: AppTheme.minTarget,
                        ),
                        onPressed: () {
                          setState(() {
                            _selectedDate =
                                _selectedDate.add(const Duration(days: 1));
                            _showAllDates = false;
                          });
                        },
                        icon: const Icon(Icons.chevron_right_rounded, size: 24),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('timing_history_filter_all_dates'),
                        label: const Text('All Dates'),
                        selected: _showAllDates,
                        onSelected: (_) =>
                            setState(() => _showAllDates = true),
                      ),
                      ChoiceChip(
                        key: const ValueKey('timing_history_filter_today'),
                        label: const Text('Today'),
                        selected: !_showAllDates &&
                            _isSameDay(_selectedDate, DateTime.now()),
                        onSelected: (_) {
                          setState(() {
                            _selectedDate = DateTime.now();
                            _showAllDates = false;
                          });
                        },
                      ),
                      ChoiceChip(
                        key: const ValueKey('timing_history_type_all'),
                        label: const Text('All Orders'),
                        selected: _orderTypeFilter == 'ALL',
                        onSelected: (_) {
                          setState(() => _orderTypeFilter = 'ALL');
                        },
                      ),
                      ChoiceChip(
                        key: const ValueKey('timing_history_type_job'),
                        label: const Text('Job Orders'),
                        selected:
                            _orderTypeFilter == WorkClockEntityType.jobOrder,
                        onSelected: (_) {
                          setState(() =>
                              _orderTypeFilter = WorkClockEntityType.jobOrder);
                        },
                      ),
                      ChoiceChip(
                        key: const ValueKey('timing_history_type_service'),
                        label: const Text('Service Orders'),
                        selected: _orderTypeFilter ==
                            WorkClockEntityType.serviceOrder,
                        onSelected: (_) {
                          setState(() => _orderTypeFilter =
                              WorkClockEntityType.serviceOrder);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final st in const [
                        ('ALL', 'All Status'),
                        (WorkClockStatus.completed, 'Completed'),
                        (WorkClockStatus.running, 'Running'),
                        (WorkClockStatus.cancelled, 'Cancelled'),
                      ])
                        ChoiceChip(
                          key: ValueKey('clock_history_status_${st.$1}'),
                          label: Text(st.$2),
                          selected: _statusFilter == st.$1,
                          onSelected: (_) {
                            setState(() => _statusFilter = st.$1);
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '$countedSessions ${countedSessions == 1 ? 'session' : 'sessions'} · Total ${formatClockHms(totalCompletedSecs)}',
                  style: context.text.labelMedium!.copyWith(
                    color: AppTheme.secondaryInkOf(context),
                  ),
                ),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.history_toggle_off_rounded,
                              size: 40,
                              color: AppTheme.secondaryInkOf(context),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No clock sessions recorded',
                              style: context.text.titleSmall,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Tap Start Clock on a Job Order or Service Order to record your work sessions.',
                              style: context.text.bodySmall,
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => _fetchRemotePage(page: 1),
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: filtered.length +
                            (_remotePage < _remoteTotalPages ? 1 : 0),
                        separatorBuilder: (_, __) =>
                            const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          if (index >= filtered.length) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: OutlinedButton(
                                onPressed: _loadingRemote
                                    ? null
                                    : () => _fetchRemotePage(
                                          page: _remotePage + 1,
                                        ),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, AppTheme.minTarget),
                                ),
                                child: const Text('Load Older Sessions'),
                              ),
                            );
                          }
                          final session = filtered[index];
                          return _WorkClockHistoryCard(
                            session: session,
                            onTap: () => _openOrderFromSession(session),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
        */
        // Gene - Dec, 13, 2026: scroll filter header with list so 200% text scale on 360dp viewports never overflows
        return RefreshIndicator(
          onRefresh: () => _fetchRemotePage(page: 1),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.hairlineOf(context)),
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Icon(
                              Icons.badge_outlined,
                              size: 20,
                              color: AppTheme.infoInkOf(context),
                            ),
                            Text(
                              userName != null && userName.isNotEmpty
                                  ? (uid > 0 ? '$userName · ID $uid' : userName)
                                  : (uid > 0
                                      ? 'Technician ID $uid'
                                      : 'Technician'),
                              style: context.text.labelLarge,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          IconButton(
                            key: const ValueKey('timing_history_prev_day'),
                            tooltip: 'Previous day',
                            constraints: const BoxConstraints(
                              minWidth: AppTheme.minTarget,
                              minHeight: AppTheme.minTarget,
                            ),
                            onPressed: () {
                              setState(() {
                                _selectedDate = _selectedDate
                                    .subtract(const Duration(days: 1));
                                _showAllDates = false;
                              });
                            },
                            icon: const Icon(
                              Icons.chevron_left_rounded,
                              size: 24,
                            ),
                          ),
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const ValueKey('timing_history_date_picker'),
                              onPressed: _pickDate,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, AppTheme.minTarget),
                              ),
                              icon: const Icon(
                                Icons.calendar_today_rounded,
                                size: 20,
                              ),
                              label: Text(
                                _showAllDates
                                    ? 'All Dates'
                                    : (_isSameDay(_selectedDate, DateTime.now())
                                        ? 'Today · ${formatTimingDateFull(_selectedDate)}'
                                        : formatTimingDateFull(_selectedDate)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('timing_history_next_day'),
                            tooltip: 'Next day',
                            constraints: const BoxConstraints(
                              minWidth: AppTheme.minTarget,
                              minHeight: AppTheme.minTarget,
                            ),
                            onPressed: () {
                              setState(() {
                                _selectedDate =
                                    _selectedDate.add(const Duration(days: 1));
                                _showAllDates = false;
                              });
                            },
                            icon: const Icon(
                              Icons.chevron_right_rounded,
                              size: 24,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            key: const ValueKey(
                              'timing_history_filter_all_dates',
                            ),
                            label: const Text('All Dates'),
                            selected: _showAllDates,
                            onSelected: (_) =>
                                setState(() => _showAllDates = true),
                          ),
                          ChoiceChip(
                            key: const ValueKey('timing_history_filter_today'),
                            label: const Text('Today'),
                            selected: !_showAllDates &&
                                _isSameDay(_selectedDate, DateTime.now()),
                            onSelected: (_) {
                              setState(() {
                                _selectedDate = DateTime.now();
                                _showAllDates = false;
                              });
                            },
                          ),
                          ChoiceChip(
                            key: const ValueKey('timing_history_type_all'),
                            label: const Text('All Orders'),
                            selected: _orderTypeFilter == 'ALL',
                            onSelected: (_) {
                              setState(() => _orderTypeFilter = 'ALL');
                            },
                          ),
                          ChoiceChip(
                            key: const ValueKey('timing_history_type_job'),
                            label: const Text('Job Orders'),
                            selected: _orderTypeFilter ==
                                WorkClockEntityType.jobOrder,
                            onSelected: (_) {
                              setState(() => _orderTypeFilter =
                                  WorkClockEntityType.jobOrder);
                            },
                          ),
                          ChoiceChip(
                            key: const ValueKey('timing_history_type_service'),
                            label: const Text('Service Orders'),
                            selected: _orderTypeFilter ==
                                WorkClockEntityType.serviceOrder,
                            onSelected: (_) {
                              setState(() => _orderTypeFilter =
                                  WorkClockEntityType.serviceOrder);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final st in const [
                            ('ALL', 'All Status'),
                            (WorkClockStatus.completed, 'Completed'),
                            (WorkClockStatus.running, 'Running'),
                            (WorkClockStatus.cancelled, 'Cancelled'),
                          ])
                            ChoiceChip(
                              key: ValueKey('clock_history_status_${st.$1}'),
                              label: Text(st.$2),
                              selected: _statusFilter == st.$1,
                              onSelected: (_) {
                                setState(() => _statusFilter = st.$1);
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '$countedSessions ${countedSessions == 1 ? 'session' : 'sessions'} · Total ${formatClockHms(totalCompletedSecs)}',
                          style: context.text.labelMedium!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (filtered.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.history_toggle_off_rounded,
                            size: 40,
                            color: AppTheme.secondaryInkOf(context),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No clock sessions recorded',
                            style: context.text.titleSmall,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Tap Start Clock on a Job Order or Service Order to record your work sessions.',
                            style: context.text.bodySmall,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  sliver: SliverList.separated(
                    itemCount: filtered.length +
                        (_remotePage < _remoteTotalPages ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      if (index >= filtered.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: OutlinedButton(
                            onPressed: _loadingRemote
                                ? null
                                : () => _fetchRemotePage(
                                      page: _remotePage + 1,
                                    ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, AppTheme.minTarget),
                            ),
                            child: const Text('Load Older Sessions'),
                          ),
                        );
                      }
                      final session = filtered[index];
                      return _WorkClockHistoryCard(
                        session: session,
                        onTap: () => _openOrderFromSession(session),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildLegacyScaffold(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final userId = resolveTimingUserId(override: widget.initialUserId);
    final userName = resolveTimingUserName();
    final dao = widget.dao;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Work Timing History'),
      ),
      body: dao == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Local timing history storage is not available in this session.',
                  style: context.text.bodyMedium!.copyWith(
                    color: AppTheme.secondaryInkOf(context),
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // User ID identity banner
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color:
                              isDark ? AppTheme.darkCard : AppTheme.lightCard,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppTheme.hairlineOf(context),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.badge_outlined,
                              size: 20,
                              color: AppTheme.infoInkOf(context),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                userName != null && userName.isNotEmpty
                                    ? 'User ID: $userId · $userName'
                                    : 'User ID: $userId',
                                style: context.text.labelLarge,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Date navigation row
                      Row(
                        children: [
                          IconButton(
                            key: const ValueKey('timing_history_prev_day'),
                            tooltip: 'Previous day',
                            constraints: const BoxConstraints(
                              minWidth: AppTheme.minTarget,
                              minHeight: AppTheme.minTarget,
                            ),
                            onPressed: () {
                              setState(() {
                                _selectedDate = _selectedDate
                                    .subtract(const Duration(days: 1));
                                _showAllDates = false;
                              });
                            },
                            icon: const Icon(Icons.chevron_left_rounded,
                                size: 24),
                          ),
                          Expanded(
                            child: OutlinedButton.icon(
                              key: const ValueKey('timing_history_date_picker'),
                              onPressed: _pickDate,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, AppTheme.minTarget),
                              ),
                              icon: const Icon(
                                Icons.calendar_today_rounded,
                                size: 20,
                              ),
                              label: Text(
                                _showAllDates
                                    ? 'All Dates'
                                    : (_isSameDay(_selectedDate, DateTime.now())
                                        ? 'Today · ${formatTimingDateFull(_selectedDate)}'
                                        : formatTimingDateFull(_selectedDate)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('timing_history_next_day'),
                            tooltip: 'Next day',
                            constraints: const BoxConstraints(
                              minWidth: AppTheme.minTarget,
                              minHeight: AppTheme.minTarget,
                            ),
                            onPressed: () {
                              setState(() {
                                _selectedDate =
                                    _selectedDate.add(const Duration(days: 1));
                                _showAllDates = false;
                              });
                            },
                            icon: const Icon(Icons.chevron_right_rounded,
                                size: 24),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Date quick-filters & Order type filters
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            key: const ValueKey('timing_history_filter_today'),
                            label: const Text('Today'),
                            selected: !_showAllDates &&
                                _isSameDay(_selectedDate, DateTime.now()),
                            onSelected: (_) {
                              setState(() {
                                _selectedDate = DateTime.now();
                                _showAllDates = false;
                              });
                            },
                          ),
                          ChoiceChip(
                            key: const ValueKey(
                                'timing_history_filter_all_dates'),
                            label: const Text('All Dates'),
                            selected: _showAllDates,
                            onSelected: (_) {
                              setState(() => _showAllDates = true);
                            },
                          ),
                          ChoiceChip(
                            key: const ValueKey('timing_history_type_all'),
                            label: const Text('All Orders'),
                            selected: _orderTypeFilter == 'ALL',
                            onSelected: (_) {
                              setState(() => _orderTypeFilter = 'ALL');
                            },
                          ),
                          ChoiceChip(
                            key: const ValueKey('timing_history_type_job'),
                            label: const Text('Job Orders'),
                            selected: _orderTypeFilter ==
                                WorkTimingEntry.orderTypeJobOrder,
                            onSelected: (_) {
                              setState(() => _orderTypeFilter =
                                  WorkTimingEntry.orderTypeJobOrder);
                            },
                          ),
                          ChoiceChip(
                            key: const ValueKey('timing_history_type_service'),
                            label: const Text('Service Orders'),
                            selected: _orderTypeFilter ==
                                WorkTimingEntry.orderTypeServiceOrder,
                            onSelected: (_) {
                              setState(() => _orderTypeFilter =
                                  WorkTimingEntry.orderTypeServiceOrder);
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: StreamBuilder<List<WorkTimingEntry>>(
                    // Gene - Nov, 26, 2026: Stream all sessions for active userId once and apply date/orderType filters synchronously for instant zero-flicker switching.
                    key: ValueKey('wth_stream_$userId'),
                    stream: dao.watchByUserAndDate(userId: userId),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting &&
                          !snapshot.hasData) {
                        return const Center(
                          child: CircularProgressIndicator(),
                        );
                      }
                      final selectedKey = formatTimingDateKey(_selectedDate);
                      final entries =
                          (snapshot.data ?? const <WorkTimingEntry>[])
                              .where((e) {
                        if (!_showAllDates && e.workDate != selectedKey) {
                          return false;
                        }
                        if (_orderTypeFilter != 'ALL' &&
                            e.orderType != _orderTypeFilter) {
                          return false;
                        }
                        return true;
                      }).toList();
                      if (entries.isEmpty) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.history_toggle_off_rounded,
                                  size: 40,
                                  color: AppTheme.secondaryInkOf(context),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No timing sessions recorded',
                                  style: context.text.titleSmall,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _showAllDates
                                      ? 'Tap Start on a Job Order or Service Order to begin recording your work sessions.'
                                      : 'No sessions recorded for User ID $userId on ${formatTimingDateFull(_selectedDate)}.',
                                  style: context.text.bodySmall,
                                  textAlign: TextAlign.center,
                                ),
                                if (!_showAllDates) ...[
                                  const SizedBox(height: 14),
                                  OutlinedButton(
                                    onPressed: () {
                                      setState(() => _showAllDates = true);
                                    },
                                    child: const Text('Show All Dates'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }

                      final totalMinutes = entries.fold<int>(0, (acc, e) {
                        if (e.durationMinutes != null) {
                          return acc + e.durationMinutes!;
                        }
                        final d = e.elapsed;
                        return d == null ? acc : acc + d.inMinutes;
                      });

                      return Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '${entries.length} ${entries.length == 1 ? 'session' : 'sessions'}'
                                '${totalMinutes > 0 ? ' · ${totalMinutes}m total' : ''}',
                                style: context.text.labelMedium!.copyWith(
                                  color: AppTheme.secondaryInkOf(context),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                              itemCount: entries.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) =>
                                  _WorkTimingHistoryCard(entry: entries[index]),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

class _WorkClockHistoryCard extends StatelessWidget {
  final WorkClockSession session;
  final VoidCallback onTap;

  const _WorkClockHistoryCard({
    required this.session,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isService = session.isServiceOrder;
    final railColor = isService ? AppTheme.serviceOrderAccent : AppTheme.info;
    final typeInk = isService
        ? AppTheme.serviceOrderInkOf(context)
        : AppTheme.infoInkOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final typeBg = isService
        ? AppTheme.serviceOrderSubtleBgOf(context)
        : (isDark ? AppTheme.darkCardElevated : AppTheme.infoSubtle);
    final typeBorder = isService
        ? AppTheme.serviceOrderSubtleBorderOf(context)
        : AppTheme.hairlineOf(context);
    final (Color statusInk, Color statusBg) = switch (session.status) {
      WorkClockStatus.running => (
          AppTheme.infoInkOf(context),
          AppTheme.infoSubtle,
        ),
      WorkClockStatus.cancelled => (
          AppTheme.dangerInkOf(context),
          AppTheme.dangerSubtle,
        ),
      _ => (AppTheme.successInkOf(context), AppTheme.successSubtle),
    };
    final secs = session.elapsedSecondsAt(DateTime.now().toUtc());

    return Material(
      key: ValueKey('clock_history_card_${session.id}'),
      color: AppTheme.cardOf(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusButton),
        side: BorderSide(
          color: isService
              ? AppTheme.serviceOrderSubtleBorderOf(context)
              : AppTheme.hairlineOf(context),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 4,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: railColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: typeBg,
                              borderRadius: BorderRadius.circular(
                                AppTheme.radiusStamp,
                              ),
                              border: Border.all(color: typeBorder),
                            ),
                            /*
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isService
                                      ? CupertinoIcons.wrench_fill
                                      : Icons.work_outline_rounded,
                                  size: 20,
                                  color: typeInk,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  isService ? 'SERVICE ORDER' : 'JOB ORDER',
                                  style: context.text.labelSmall!.copyWith(
                                    color: typeInk,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            */
                            // Gene - Dec, 13, 2026: wrap type badge children so 200% text scale on 360dp viewports never overflows
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Icon(
                                  isService
                                      ? CupertinoIcons.wrench_fill
                                      : Icons.work_outline_rounded,
                                  size: 20,
                                  color: typeInk,
                                ),
                                Text(
                                  isService ? 'SERVICE ORDER' : 'JOB ORDER',
                                  style: context.text.labelSmall!.copyWith(
                                    color: typeInk,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            session.displayOrderReference,
                            style: context.text.bodyLarge!.copyWith(
                              fontWeight: FontWeight.w600,
                              color: typeInk,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: statusBg,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              session.status,
                              style: context.text.labelSmall!.copyWith(
                                color: statusInk,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Icon(
                            session.isSynced
                                ? Icons.cloud_done_rounded
                                : Icons.cloud_off_rounded,
                            size: 20,
                            color: session.isSynced
                                ? AppTheme.successInkOf(context)
                                : AppTheme.warningInkOf(context),
                          ),
                        ],
                      ),
                      if (session.customerName != null &&
                          session.customerName!.trim().isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          session.customerName!,
                          style: context.text.titleMedium,
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        session.stoppedAtUtc != null
                            ? formatTimingRange(
                                session.startedAtUtc,
                                session.stoppedAtUtc,
                                includeYear: true,
                              )
                            : 'Started ${formatTimingDateTime(session.startedAtUtc, includeYear: true)} · In progress',
                        style: context.text.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Duration: ${formatClockHms(secs)}',
                            style: context.text.labelMedium!.copyWith(
                              fontFamily: AppTheme.fontMono,
                              color: session.isCancelled
                                  ? AppTheme.secondaryInkOf(context)
                                  : AppTheme.successInkOf(context),
                            ),
                          ),
                          if (session.pauseReason != null &&
                              session.pauseReason!.trim().isNotEmpty)
                            Builder(
                              builder: (context) {
                                final pill = AppTheme.outcomePillColors(
                                  context,
                                  session.pauseReason!,
                                );
                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: pill.background,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: pill.border),
                                  ),
                                  child: Text(
                                    session.pauseReason!,
                                    style: context.text.labelSmall!.copyWith(
                                      color: pill.foreground,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                      if (session.startNotes != null &&
                          session.startNotes!.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Start: ${session.startNotes!}',
                          style: context.text.bodySmall,
                        ),
                      ],
                      if (session.stopNotes != null &&
                          session.stopNotes!.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Stop: ${session.stopNotes!}',
                          style: context.text.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 22,
                  color: AppTheme.secondaryInkOf(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkTimingHistoryCard extends StatelessWidget {
  final WorkTimingEntry entry;

  const _WorkTimingHistoryCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final isService = entry.isServiceOrder;
    final railColor = isService ? AppTheme.serviceOrderAccent : AppTheme.info;
    final typeInk = isService
        ? AppTheme.serviceOrderInkOf(context)
        : AppTheme.infoInkOf(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final typeBg = isService
        ? AppTheme.serviceOrderSubtleBgOf(context)
        : (isDark ? AppTheme.darkCardElevated : AppTheme.infoSubtle);
    final typeBorder = isService
        ? AppTheme.serviceOrderSubtleBorderOf(context)
        : AppTheme.hairlineOf(context);
    // Gene - Nov, 28, 2026: Use 'Finish' for both Job Orders and Service Orders in Work Timing History.
    // final endLabel = isService ? 'Stop' : 'Finish';
    const endLabel = 'Finish';

    return Material(
      color: AppTheme.cardOf(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusButton),
        side: BorderSide(
          color: isService
              ? AppTheme.serviceOrderSubtleBorderOf(context)
              : AppTheme.hairlineOf(context),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 4,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: railColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: typeBg,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusStamp),
                            border: Border.all(color: typeBorder),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isService
                                    ? CupertinoIcons.wrench_fill
                                    : Icons.work_outline_rounded,
                                size: 20,
                                color: typeInk,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                isService ? 'SERVICE ORDER' : 'JOB ORDER',
                                style: context.text.labelSmall!.copyWith(
                                  color: typeInk,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          entry.orderReference,
                          style: context.text.bodyLarge!.copyWith(
                            fontWeight: FontWeight.w600,
                            color: typeInk,
                          ),
                        ),
                        Icon(
                          entry.isSynced
                              ? Icons.cloud_done_rounded
                              : Icons.cloud_off_rounded,
                          size: 20,
                          color: entry.isSynced
                              ? AppTheme.successInkOf(context)
                              : AppTheme.warningInkOf(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      entry.customerName,
                      style: context.text.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Start: ${formatTimingDateTime(entry.startTime, includeYear: true)}',
                      style: context.text.bodySmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.isInProgress
                          ? '$endLabel: In progress'
                          : '$endLabel: ${formatTimingDateTime(entry.endTime!, includeYear: true)}',
                      style: context.text.bodySmall!.copyWith(
                        color: entry.isInProgress
                            ? AppTheme.infoInkOf(context)
                            : AppTheme.successInkOf(context),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'User ID: ${entry.userId}',
                          style: context.text.labelSmall,
                        ),
                        if (!entry.isInProgress)
                          Text(
                            'Duration: ${formatTimingDurationHuman(entry.startTime, entry.endTime!)}',
                            style: context.text.labelMedium!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact card rendered inside Job Order / Service Order details showing every
/// recorded Start -> Finish/Stop session for that specific order.
class OrderTimingHistoryCard extends StatelessWidget {
  final WorkTimingHistoryDao? dao;
  final String orderType;
  final int orderId;
  final String finishLabel;
  // Gene - Nov, 28, 2026: Optional server-synced fallback timestamps when local work_timing_history is empty (e.g. fresh install or session started on another device).
  final String? orderReference;
  final String? customerName;
  final DateTime? fallbackStartTime;
  final DateTime? fallbackEndTime;
  final String? fallbackUserId;

  /*
  const OrderTimingHistoryCard({
    super.key,
    required this.dao,
    required this.orderType,
    required this.orderId,
    this.finishLabel = 'Finish',
  });
  */
  const OrderTimingHistoryCard({
    super.key,
    required this.dao,
    required this.orderType,
    required this.orderId,
    this.finishLabel = 'Finish',
    this.orderReference,
    this.customerName,
    this.fallbackStartTime,
    this.fallbackEndTime,
    this.fallbackUserId,
  });

  WorkTimingEntry? _buildFallbackEntry() {
    final start = fallbackStartTime;
    if (start == null) return null;
    final normalizedStart = normalizeTimingTimestamp(start) ?? start;
    final normalizedEnd = normalizeTimingTimestamp(fallbackEndTime);
    final userId = (fallbackUserId?.trim().isNotEmpty ?? false)
        ? fallbackUserId!.trim()
        : 'Server record';
    final durationMinutes =
        normalizedEnd?.difference(normalizedStart).inMinutes.clamp(0, 1440);
    return WorkTimingEntry(
      id: 'server_fallback_${orderType}_$orderId',
      orderType: orderType,
      orderId: orderId,
      orderReference: orderReference ?? '$orderId',
      customerName: customerName ?? '',
      userId: userId,
      workDate: formatTimingDateKey(normalizedStart),
      startTime: normalizedStart,
      endTime: normalizedEnd,
      durationMinutes: durationMinutes,
      isSynced: true,
      createdAt: normalizedStart,
    );
  }

  Widget _buildCard(
    BuildContext context,
    List<WorkTimingEntry> entries, {
    bool isServerFallback = false,
  }) {
    if (entries.isEmpty) return const SizedBox.shrink();

    return Card(
      key: ValueKey('order_timing_history_card_${orderType}_$orderId'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.history_rounded,
                  size: 20,
                  color: orderType == WorkTimingEntry.orderTypeServiceOrder
                      ? AppTheme.serviceOrderInkOf(context)
                      : AppTheme.infoInkOf(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Work Timing Sessions (${entries.length})',
                    style: context.text.titleSmall,
                  ),
                ),
              ],
            ),
            if (isServerFallback) ...[
              const SizedBox(height: 4),
              Text(
                'Latest synced session from server (prior multi-session logs stay on the device where they were started).',
                style: context.text.bodySmall,
              ),
            ],
            const SizedBox(height: 10),
            for (var i = 0; i < entries.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 14,
                  color: AppTheme.hairlineOf(context),
                ),
              _OrderSessionRow(
                entry: entries[i],
                sessionNumber: entries.length - i,
                finishLabel: finishLabel,
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    /*
    if (dao == null) return const SizedBox.shrink();
    return StreamBuilder<List<WorkTimingEntry>>(
      stream: dao!.watchByOrder(orderType: orderType, orderId: orderId),
      builder: (context, snapshot) {
        final entries = snapshot.data ?? const <WorkTimingEntry>[];
        if (entries.isEmpty) return const SizedBox.shrink();

        return Card(
          key: ValueKey('order_timing_history_card_${orderType}_$orderId'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 20,
                      color: orderType == WorkTimingEntry.orderTypeServiceOrder
                          ? AppTheme.serviceOrderInkOf(context)
                          : AppTheme.infoInkOf(context),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Work Timing Sessions (${entries.length})',
                        style: context.text.titleSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 14,
                      color: AppTheme.hairlineOf(context),
                    ),
                  _OrderSessionRow(
                    entry: entries[i],
                    sessionNumber: entries.length - i,
                    finishLabel: finishLabel,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    */
    final fallback = _buildFallbackEntry();
    if (dao == null) {
      if (fallback == null) return const SizedBox.shrink();
      return _buildCard(context, [fallback], isServerFallback: true);
    }
    return StreamBuilder<List<WorkTimingEntry>>(
      stream: dao!.watchByOrder(orderType: orderType, orderId: orderId),
      builder: (context, snapshot) {
        final entries = snapshot.data ?? const <WorkTimingEntry>[];
        if (entries.isNotEmpty) {
          return _buildCard(context, entries);
        }
        if (fallback != null) {
          return _buildCard(context, [fallback], isServerFallback: true);
        }
        return const SizedBox.shrink();
      },
    );
  }
}

class _OrderSessionRow extends StatelessWidget {
  final WorkTimingEntry entry;
  final int sessionNumber;
  final String finishLabel;

  const _OrderSessionRow({
    required this.entry,
    required this.sessionNumber,
    required this.finishLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Session #$sessionNumber',
              style: context.text.labelMedium!.copyWith(
                color: AppTheme.inkOf(context),
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              'User ID: ${entry.userId}',
              style: context.text.labelSmall,
            ),
            if (!entry.isInProgress)
              Text(
                formatTimingDurationHuman(entry.startTime, entry.endTime!),
                style: context.text.labelMedium!.copyWith(
                  color: AppTheme.successInkOf(context),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          'Start: ${formatTimingDateTime(entry.startTime, includeYear: true)}',
          style: context.text.bodySmall,
        ),
        Text(
          entry.isInProgress
              ? '$finishLabel: In progress'
              : '$finishLabel: ${formatTimingDateTime(entry.endTime!, includeYear: true)}',
          style: context.text.bodySmall!.copyWith(
            color: entry.isInProgress
                ? AppTheme.infoInkOf(context)
                : AppTheme.secondaryInkOf(context),
          ),
        ),
      ],
    );
  }
}
