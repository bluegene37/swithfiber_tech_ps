// Gene - Dec, 14, 2026: Per-order clock history sheet showing cumulative time and sessions for a single JO or SO.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/database/models/work_clock_session.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/work_timing_bar.dart';
import '../signals/work_clock_signals.dart';

/// Modal bottom sheet showing clock history and cumulative time consumed
/// for one specific Job Order or Service Order.
class OrderClockHistorySheet extends StatefulWidget {
  final String entityType;
  final int entityId;
  final String orderTitle;
  final WorkClockSignals workClockSignals;
  final DateTime? fallbackStartTime;
  final DateTime? fallbackEndTime;
  final String? fallbackTechnicianName;

  const OrderClockHistorySheet({
    super.key,
    required this.entityType,
    required this.entityId,
    required this.orderTitle,
    required this.workClockSignals,
    this.fallbackStartTime,
    this.fallbackEndTime,
    this.fallbackTechnicianName,
  });

  /// Opens the modal bottom sheet scoped strictly to [entityType] and [entityId].
  static Future<void> show({
    required BuildContext context,
    required String entityType,
    required int entityId,
    required String orderTitle,
    required WorkClockSignals workClockSignals,
    DateTime? fallbackStartTime,
    DateTime? fallbackEndTime,
    String? fallbackTechnicianName,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.cardOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => OrderClockHistorySheet(
        entityType: entityType,
        entityId: entityId,
        orderTitle: orderTitle,
        workClockSignals: workClockSignals,
        fallbackStartTime: fallbackStartTime,
        fallbackEndTime: fallbackEndTime,
        fallbackTechnicianName: fallbackTechnicianName,
      ),
    );
  }

  @override
  State<OrderClockHistorySheet> createState() => _OrderClockHistorySheetState();
}

class _OrderClockHistorySheetState extends State<OrderClockHistorySheet> {
  Timer? _ticker;
  bool _showCancelled = false;
  bool _isSyncing = false;
  OrderClockSummary? _remoteSummary;

  String get _normalizedType => WorkClockEntityType.normalize(widget.entityType);

  @override
  void initState() {
    super.initState();
    _maybeFetchRemoteClocks();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _ticker = null;
    super.dispose();
  }

  void _syncTicker(bool shouldRun) {
    if (shouldRun && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!shouldRun && _ticker != null) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  Future<void> _maybeFetchRemoteClocks() async {
    final local = widget.workClockSignals.orderSummaryFor(
      _normalizedType,
      widget.entityId,
    );
    if (!local.isEmpty) return;

    _isSyncing = true;
    try {
      final fetched = await widget.workClockSignals.fetchOnlineOrderClocks(
        entityType: _normalizedType,
        entityId: widget.entityId,
      );
      if (!mounted) return;
      setState(() {
        _isSyncing = false;
        if (fetched != null) {
          _remoteSummary = fetched;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSyncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isServiceOrder = _normalizedType == WorkClockEntityType.serviceOrder;
    final accentInk = isServiceOrder
        ? AppTheme.serviceOrderInkOf(context)
        : AppTheme.infoInkOf(context);
    final subtleBg = isServiceOrder
        ? AppTheme.serviceOrderSubtleBgOf(context)
        : (isDark ? AppTheme.darkCardElevated : AppTheme.infoSubtle);
    final subtleBorder = isServiceOrder
        ? AppTheme.serviceOrderSubtleBorderOf(context)
        : (isDark
            ? AppTheme.borderDark
            : AppTheme.info.withValues(alpha: 0.35));

    return SafeArea(
      key: ValueKey('order_clock_history_sheet_${_normalizedType}_${widget.entityId}'),
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: Watch((context) {
          final localSummary = widget.workClockSignals.orderSummaryFor(
            _normalizedType,
            widget.entityId,
          );
          final remote = _remoteSummary;
          final summary =
              localSummary.isEmpty && remote != null && !remote.isEmpty
                  ? remote
                  : localSummary;

          final nowUtc = DateTime.now().toUtc();
          final fallbackStart =
              normalizeTimingTimestamp(widget.fallbackStartTime);
          final fallbackEnd = normalizeTimingTimestamp(widget.fallbackEndTime);
          final hasFallbackRecord = summary.isEmpty && fallbackStart != null;
          final fallbackRunning = hasFallbackRecord && fallbackEnd == null;
          final fallbackElapsedSecs = hasFallbackRecord
              ? () {
                  final secs =
                      (fallbackEnd ?? nowUtc).difference(fallbackStart).inSeconds;
                  return secs < 0 ? 0 : secs;
                }()
              : 0;

          final isLive = summary.hasActiveClock || fallbackRunning;
          _syncTicker(isLive);

          final totalSecs = hasFallbackRecord
              ? fallbackElapsedSecs
              : summary.totalElapsedSecondsAt(nowUtc);
          final readableTotal = formatClockReadable(totalSecs);

          final String continuityNote;
          if (hasFallbackRecord) {
            continuityNote = fallbackRunning
                ? 'Live timer running from saved start record'
                : 'Synced start and end timing record';
          } else if (summary.hasActiveClock && summary.totalCompletedSeconds > 0) {
            continuityNote =
                'Previous sessions: ${formatClockHms(summary.totalCompletedSeconds)} + current session';
          } else if (summary.hasActiveClock) {
            continuityNote = 'Live timer running (resumes automatically if paused)';
          } else if (summary.sessionCount > 0) {
            final sessionWord = summary.sessionCount == 1 ? 'session' : 'sessions';
            final cancelledText = summary.cancelledCount > 0
                ? ' · ${summary.cancelledCount} cancelled excluded'
                : '';
            continuityNote =
                'Across ${summary.sessionCount} $sessionWord$cancelledText';
          } else if (summary.cancelledCount > 0) {
            continuityNote =
                '0 active sessions (${summary.cancelledCount} cancelled excluded)';
          } else {
            continuityNote = 'No clock sessions recorded yet for this order';
          }

          // Gene - Dec, 14, 2026: include completed sessions alongside running ones in order history
          /*
          // Number non-cancelled sessions chronologically (#1 oldest -> #N latest)
          // while displaying newest first so active work is easy to see.
          final chronoActive = List<WorkClockSession>.from(summary.activeSessions)
            ..sort((a, b) => a.startedAtUtc.compareTo(b.startedAtUtc));
          final indexById = <String, int>{
            for (var i = 0; i < chronoActive.length; i++)
              chronoActive[i].id: i + 1,
          };

          final visibleSessions = List<WorkClockSession>.from(
            _showCancelled ? summary.sessions : summary.activeSessions,
          )..sort((a, b) => b.startedAtUtc.compareTo(a.startedAtUtc));
          */
          final nonCancelledSessions = summary.sessions
              .where((s) => !s.isCancelled)
              .toList(growable: false);
          final chronoActive = List<WorkClockSession>.from(nonCancelledSessions)
            ..sort((a, b) => a.startedAtUtc.compareTo(b.startedAtUtc));
          final indexById = <String, int>{
            for (var i = 0; i < chronoActive.length; i++)
              chronoActive[i].id: i + 1,
          };

          final visibleSessions = List<WorkClockSession>.from(
            _showCancelled ? summary.sessions : nonCancelledSessions,
          )..sort((a, b) => b.startedAtUtc.compareTo(a.startedAtUtc));

          final activeCount = summary.sessionCount;

          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                /*
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.hairlineOf(context),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                */
                // Gene - Dec, 19, 2026: skip manual handle because the theme shows one already
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.history_rounded, size: 22, color: accentInk),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.orderTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.titleLarge?.copyWith(
                              color: AppTheme.inkOf(context),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isServiceOrder
                                ? 'Service Order Clock History'
                                : 'Job Order Clock History',
                            style: context.text.bodySmall?.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                      constraints: const BoxConstraints(
                        minWidth: AppTheme.minTarget,
                        minHeight: AppTheme.minTarget,
                      ),
                    ),
                  ],
                ),
                if (_isSyncing) ...[
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(minHeight: 2),
                ],
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: subtleBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: subtleBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                alignment: WrapAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'TOTAL TIME CONSUMED',
                                    style: context.text.labelSmall?.copyWith(
                                      color: accentInk,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  if (isLive)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: accentInk.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'RUNNING',
                                        style: context.text.labelSmall?.copyWith(
                                          color: accentInk,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 10,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    formatClockHms(totalSecs),
                                    key: ValueKey(
                                      'order_clock_history_total_${_normalizedType}_${widget.entityId}',
                                    ),
                                    style: context.text.headlineMedium?.copyWith(
                                      fontFamily: AppTheme.fontMono,
                                      color: accentInk,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (totalSecs > 0)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.cardOf(context),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: subtleBorder),
                                      ),
                                      child: Text(
                                        readableTotal,
                                        style: context.text.labelMedium?.copyWith(
                                          color: AppTheme.inkOf(context),
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                continuityNote,
                                style: context.text.bodySmall?.copyWith(
                                  color: AppTheme.secondaryInkOf(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Text(
                              hasFallbackRecord
                                  ? 'Clock History (1)'
                                  : 'Clock History ($activeCount)',
                              style: context.text.titleSmall?.copyWith(
                                color: AppTheme.inkOf(context),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (summary.cancelledCount > 0)
                              OutlinedButton.icon(
                                key: ValueKey(
                                  'order_clock_history_show_cancelled_${_normalizedType}_${widget.entityId}',
                                ),
                                onPressed: () => setState(
                                  () => _showCancelled = !_showCancelled,
                                ),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, AppTheme.minTarget),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                ),
                                icon: Icon(
                                  _showCancelled
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  _showCancelled
                                      ? 'Hide cancelled (${summary.cancelledCount})'
                                      : 'Show cancelled (${summary.cancelledCount})',
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (hasFallbackRecord)
                          _FallbackHistoryTile(
                            startUtc: fallbackStart,
                            endUtc: fallbackEnd,
                            elapsedSecs: fallbackElapsedSecs,
                            technicianName: widget.fallbackTechnicianName,
                            accentInk: accentInk,
                          )
                        else if (visibleSessions.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppTheme.fillOf(context),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppTheme.hairlineOf(context),
                              ),
                            ),
                            child: Text(
                              summary.cancelledCount > 0
                                  ? 'All recorded sessions for this order were cancelled. Tap "Show cancelled" above to view them.'
                                  : 'No clock sessions recorded yet for this order.',
                              style: context.text.bodySmall?.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                            ),
                          )
                        else
                          ...visibleSessions.map(
                            (session) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _SessionHistoryTile(
                                key: ValueKey('order_clock_history_row_${session.id}'),
                                session: session,
                                sessionNumber: indexById[session.id],
                                nowUtc: nowUtc,
                                accentInk: accentInk,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, AppTheme.minTarget),
                  ),
                  child: const Text('Close'),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class _SessionHistoryTile extends StatelessWidget {
  final WorkClockSession session;
  final int? sessionNumber;
  final DateTime nowUtc;
  final Color accentInk;

  const _SessionHistoryTile({
    super.key,
    required this.session,
    required this.sessionNumber,
    required this.nowUtc,
    required this.accentInk,
  });

  @override
  Widget build(BuildContext context) {
    final elapsedSecs = session.elapsedSecondsAt(nowUtc);
    final startLocal = normalizeTimingTimestamp(session.startedAtUtc)!;
    final stopLocal = normalizeTimingTimestamp(session.stoppedAtUtc);

    final (String statusLabel, Color statusColor, IconData statusIcon) =
        switch (session.status) {
      WorkClockStatus.running => (
          'Running',
          accentInk,
          Icons.timer_outlined,
        ),
      WorkClockStatus.completed => (
          'Completed',
          AppTheme.successInkOf(context),
          Icons.check_circle_outline_rounded,
        ),
      WorkClockStatus.cancelled => (
          'Cancelled',
          AppTheme.warningInkOf(context),
          Icons.cancel_outlined,
        ),
      _ => (
          session.status,
          AppTheme.secondaryInkOf(context),
          Icons.schedule_outlined,
        ),
    };

    final rawPause = session.pauseReason?.trim();
    final pauseLabel = (rawPause != null && rawPause.isNotEmpty)
        ? rawPause
        : null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.fillOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: session.isRunning
              ? accentInk.withValues(alpha: 0.45)
              : AppTheme.hairlineOf(context),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(statusIcon, size: 18, color: statusColor),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      sessionNumber != null
                          ? 'Session #$sessionNumber · ${session.displayTechnicianName}'
                          : session.displayTechnicianName,
                      style: context.text.titleSmall?.copyWith(
                        color: session.isCancelled
                            ? AppTheme.secondaryInkOf(context)
                            : AppTheme.inkOf(context),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                session.isCancelled ? 'Excluded' : formatClockHms(elapsedSecs),
                style: context.text.bodyLarge?.copyWith(
                  fontFamily: AppTheme.fontMono,
                  fontWeight: FontWeight.w700,
                  color: session.isRunning
                      ? accentInk
                      : (session.isCancelled
                          ? AppTheme.secondaryInkOf(context)
                          : AppTheme.inkOf(context)),
                  decoration:
                      session.isCancelled ? TextDecoration.lineThrough : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            stopLocal != null
                ? formatTimingRange(startLocal, stopLocal, includeYear: true)
                : 'Started ${formatTimingDateTime(startLocal, includeYear: true)} (in progress)',
            style: context.text.bodySmall?.copyWith(
              color: AppTheme.secondaryInkOf(context),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _StatusTag(label: statusLabel, color: statusColor),
              if (!session.isCancelled)
                _StatusTag(
                  label: formatClockReadable(elapsedSecs),
                  color: AppTheme.secondaryInkOf(context),
                ),
              if (pauseLabel != null)
                Builder(
                  builder: (context) {
                    final pill = AppTheme.outcomePillColors(context, pauseLabel);
                    return _StatusTag(
                      label: pauseLabel,
                      color: pill.foreground,
                      backgroundColor: pill.background,
                      borderColor: pill.border,
                    );
                  },
                ),
              if (!session.isSynced)
                _StatusTag(
                  label: 'Pending sync',
                  color: AppTheme.warningInkOf(context),
                ),
            ],
          ),
          if (session.startNotes != null &&
              session.startNotes!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Start note: ${session.startNotes!.trim()}',
              style: context.text.bodySmall?.copyWith(
                color: AppTheme.secondaryInkOf(context),
              ),
            ),
          ],
          if (session.stopNotes != null &&
              session.stopNotes!.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'End note: ${session.stopNotes!.trim()}',
              style: context.text.bodySmall?.copyWith(
                color: AppTheme.secondaryInkOf(context),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FallbackHistoryTile extends StatelessWidget {
  final DateTime startUtc;
  final DateTime? endUtc;
  final int elapsedSecs;
  final String? technicianName;
  final Color accentInk;

  const _FallbackHistoryTile({
    required this.startUtc,
    required this.endUtc,
    required this.elapsedSecs,
    required this.technicianName,
    required this.accentInk,
  });

  @override
  Widget build(BuildContext context) {
    final startLocal = normalizeTimingTimestamp(startUtc)!;
    final stopLocal = normalizeTimingTimestamp(endUtc);
    final isRunning = stopLocal == null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.fillOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isRunning
              ? accentInk.withValues(alpha: 0.45)
              : AppTheme.hairlineOf(context),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isRunning
                        ? Icons.timer_outlined
                        : Icons.check_circle_outline_rounded,
                    size: 18,
                    color: isRunning ? accentInk : AppTheme.successInkOf(context),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      technicianName?.trim().isNotEmpty == true
                          ? 'Saved Timing Record · ${technicianName!.trim()}'
                          : 'Saved Timing Record',
                      style: context.text.titleSmall?.copyWith(
                        color: AppTheme.inkOf(context),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                formatClockHms(elapsedSecs),
                style: context.text.bodyLarge?.copyWith(
                  fontFamily: AppTheme.fontMono,
                  fontWeight: FontWeight.w700,
                  color: isRunning ? accentInk : AppTheme.inkOf(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            stopLocal != null
                ? formatTimingRange(startLocal, stopLocal, includeYear: true)
                : 'Started ${formatTimingDateTime(startLocal, includeYear: true)} (in progress)',
            style: context.text.bodySmall?.copyWith(
              color: AppTheme.secondaryInkOf(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusTag extends StatelessWidget {
  final String label;
  final Color color;
  final Color? backgroundColor;
  final Color? borderColor;

  const _StatusTag({
    required this.label,
    required this.color,
    this.backgroundColor,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor ?? AppTheme.cardOf(context),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor ?? AppTheme.hairlineOf(context)),
      ),
      child: Text(
        label,
        style: context.text.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
