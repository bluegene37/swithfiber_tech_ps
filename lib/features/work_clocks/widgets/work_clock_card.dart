// Gene - Dec, 13, 2026: Shared WorkClockCard for JO & SO details with live UTC ticker, team concurrency chips, and session history.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/database/models/work_clock_session.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/work_timing_bar.dart';
import '../signals/work_clock_signals.dart';
import 'order_clock_history_sheet.dart';
import 'work_clock_stop_sheet.dart';

class WorkClockCard extends StatefulWidget {
  final String entityType;
  final int entityId;
  final String orderLabel;
  final WorkClockSignals workClockSignals;
  final bool canStartClock;
  final bool hasOtherActiveOrder;
  final Color? accentColor;
  final String? defaultStopReason;
  final Future<String?> Function(String? startNotes)? onStartClock;
  final Future<String?> Function(String? stopNotes, String? pauseReason)?
      onStopClock;
  final Future<String?> Function(
    String sessionUid,
    String? stopNotes,
    String? pauseReason,
  )? onCancelClock;
  final DateTime? fallbackStartTime;
  final DateTime? fallbackEndTime;
  final String? fallbackUserLabel;

  const WorkClockCard({
    super.key,
    required this.entityType,
    required this.entityId,
    required this.orderLabel,
    required this.workClockSignals,
    this.canStartClock = true,
    this.hasOtherActiveOrder = false,
    this.accentColor,
    this.defaultStopReason,
    this.onStartClock,
    this.onStopClock,
    this.onCancelClock,
    this.fallbackStartTime,
    this.fallbackEndTime,
    this.fallbackUserLabel,
  });

  @override
  State<WorkClockCard> createState() => _WorkClockCardState();
}

class _WorkClockCardState extends State<WorkClockCard> {
  final _startNotesController = TextEditingController();
  bool _showStartNotes = false;
  bool _showCancelled = false;
  OrderClockSummary? _remoteFallbackSummary;

  @override
  void initState() {
    super.initState();
    _maybeFetchRemoteOrderClocks();
  }

  @override
  void didUpdateWidget(covariant WorkClockCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entityId != widget.entityId ||
        oldWidget.entityType != widget.entityType) {
      _remoteFallbackSummary = null;
      _maybeFetchRemoteOrderClocks();
    }
  }

  void _maybeFetchRemoteOrderClocks() {
    final local = widget.workClockSignals.orderSummaryFor(
      widget.entityType,
      widget.entityId,
    );
    if (!local.isEmpty) return;
    unawaited(() async {
      final remote = await widget.workClockSignals.fetchOnlineOrderClocks(
        entityType: widget.entityType,
        entityId: widget.entityId,
      );
      if (mounted && remote != null && !remote.isEmpty) {
        setState(() => _remoteFallbackSummary = remote);
      }
    }());
  }

  @override
  void dispose() {
    _startNotesController.dispose();
    super.dispose();
  }

  void _showSnack(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _handleStart(BuildContext context) async {
    final note = clipWorkClockText(_startNotesController.text, 500);
    final String? warning;
    if (widget.onStartClock != null) {
      warning = await widget.onStartClock!(note);
    } else {
      final res = await widget.workClockSignals.startClock(
        entityType: widget.entityType,
        entityId: widget.entityId,
        startNotes: note,
        orderReference: widget.orderLabel,
      );
      warning = res.error;
    }
    if (!context.mounted) return;
    if (warning != null) {
      _showSnack(context, warning);
      return;
    }
    _startNotesController.clear();
    if (_showStartNotes) {
      setState(() => _showStartNotes = false);
    }
  }

  Future<void> _handleStop(
    BuildContext context,
    WorkClockSession myActive,
  ) async {
    final elapsed = myActive.elapsedSecondsAt(DateTime.now().toUtc());
    final picked = await showWorkClockStopSheet(
      context,
      initialPauseReason: widget.defaultStopReason,
      orderLabel: widget.orderLabel,
      elapsedSeconds: elapsed,
    );
    if (picked == null || !context.mounted) return;

    final String? warning;
    if (widget.onStopClock != null) {
      warning = await widget.onStopClock!(picked.stopNotes, picked.pauseReason);
    } else {
      final res = await widget.workClockSignals.stopClock(
        sessionUid: myActive.id,
        entityType: widget.entityType,
        entityId: widget.entityId,
        stopNotes: picked.stopNotes,
        pauseReason: picked.pauseReason,
      );
      warning = res.error;
    }
    if (!context.mounted) return;
    _showSnack(
      context,
      warning ?? 'Work clock stopped.',
    );
  }

  Future<void> _handleCancel(
    BuildContext context,
    WorkClockSession myActive,
  ) async {
    final confirmed = await showWorkClockCancelDialog(
      context,
      orderLabel: widget.orderLabel,
    );
    if (confirmed == null || !context.mounted) return;

    final String? warning;
    if (widget.onCancelClock != null) {
      warning = await widget.onCancelClock!(
        myActive.id,
        confirmed.stopNotes,
        confirmed.pauseReason,
      );
    } else {
      final res = await widget.workClockSignals.cancelClock(
        sessionUid: myActive.id,
        entityType: widget.entityType,
        entityId: widget.entityId,
        stopNotes: confirmed.stopNotes,
        pauseReason: confirmed.pauseReason,
      );
      warning = res.error;
    }
    if (!context.mounted) return;
    _showSnack(context, warning ?? 'Clock session marked CANCELLED.');
  }

  @override
  Widget build(BuildContext context) {
    final isService = WorkClockEntityType.normalize(widget.entityType) ==
        WorkClockEntityType.serviceOrder;
    final accent = widget.accentColor ??
        (isService ? AppTheme.serviceOrderAccent : AppTheme.primary);
    final accentInk = isService
        ? AppTheme.serviceOrderInkOf(context)
        : AppTheme.brandInkOf(context);

    return Watch((context) {
      final localSummary = widget.workClockSignals.orderSummaryFor(
        widget.entityType,
        widget.entityId,
      );
      final summary =
          localSummary.isEmpty ? (_remoteFallbackSummary ?? localSummary) : localSummary;
      final isBusy = widget.workClockSignals.isBusy(
        widget.entityType,
        widget.entityId,
      );
      final uid = widget.workClockSignals.currentUserId;
      final myActive = summary.myActiveSession;
      final otherActive = summary.otherActiveSessions(uid);
      final visibleSessions = _showCancelled
          ? summary.sessions
          : [for (final s in summary.sessions) if (!s.isCancelled) s];
      final startButtonKey =
          ValueKey('work_clock_start_${widget.entityType}_${widget.entityId}');
      final stopButtonKey =
          ValueKey('work_clock_stop_${widget.entityType}_${widget.entityId}');
      final cancelButtonKey =
          ValueKey('work_clock_cancel_${widget.entityType}_${widget.entityId}');

      return Card(
        key: ValueKey('work_clock_card_${widget.entityType}_${widget.entityId}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  /*
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        myActive != null
                            ? Icons.timer_rounded
                            : Icons.timer_outlined,
                        size: 22,
                        color: myActive != null
                            ? accentInk
                            : AppTheme.secondaryInkOf(context),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Work Clock',
                        style: context.text.titleSmall,
                      ),
                    ],
                  ),
                  */
                  // Gene - Dec, 13, 2026: wrap title row so 200% text scaling on narrow viewports never overflows
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(
                        myActive != null
                            ? Icons.timer_rounded
                            : Icons.timer_outlined,
                        size: 22,
                        color: myActive != null
                            ? accentInk
                            : AppTheme.secondaryInkOf(context),
                      ),
                      Text(
                        'Work Clock',
                        style: context.text.titleSmall,
                      ),
                    ],
                  ),
                  // Gene - Dec, 14, 2026: make summary pills tappable to view this order's clock history
                  () {
                    final pills = Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.fillOf(context),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: summary.hasActiveClock
                              ? _LiveTotalElapsedBadge(summary: summary)
                              : Text(
                                  'Total ${formatClockHms(summary.totalCompletedSeconds)}',
                                  key: ValueKey(
                                    'work_clock_total_${widget.entityType}_${widget.entityId}',
                                  ),
                                  style: context.text.labelMedium!.copyWith(
                                    fontFamily: AppTheme.fontMono,
                                    color: AppTheme.inkOf(context),
                                  ),
                                ),
                        ),
                        if (summary.sessionCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.fillOf(context),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${summary.sessionCount} ${summary.sessionCount == 1 ? 'session' : 'sessions'}',
                              style: context.text.labelSmall!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                            ),
                          ),
                        if (summary.sessions.isNotEmpty ||
                            widget.fallbackStartTime != null)
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: AppTheme.secondaryInkOf(context),
                          ),
                      ],
                    );

                    final canOpenHistory = summary.sessions.isNotEmpty ||
                        widget.fallbackStartTime != null;
                    if (!canOpenHistory) return pills;

                    return ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: AppTheme.minTarget,
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: ValueKey(
                            'work_clock_summary_tap_${widget.entityType}_${widget.entityId}',
                          ),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => OrderClockHistorySheet.show(
                            context: context,
                            entityType: widget.entityType,
                            entityId: widget.entityId,
                            orderTitle: widget.orderLabel,
                            workClockSignals: widget.workClockSignals,
                            fallbackStartTime: widget.fallbackStartTime,
                            fallbackEndTime: widget.fallbackEndTime,
                            fallbackTechnicianName: widget.fallbackUserLabel,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 6,
                            ),
                            child: Center(
                              widthFactor: 1,
                              child: pills,
                            ),
                          ),
                        ),
                      ),
                    );
                  }(),
                  /*
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.fillOf(context),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: summary.hasActiveClock
                            ? _LiveTotalElapsedBadge(summary: summary)
                            : Text(
                                'Total ${formatClockHms(summary.totalCompletedSeconds)}',
                                key: ValueKey(
                                  'work_clock_total_${widget.entityType}_${widget.entityId}',
                                ),
                                style: context.text.labelMedium!.copyWith(
                                  fontFamily: AppTheme.fontMono,
                                  color: AppTheme.inkOf(context),
                                ),
                              ),
                      ),
                      if (summary.sessionCount > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.fillOf(context),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${summary.sessionCount} ${summary.sessionCount == 1 ? 'session' : 'sessions'}',
                            style: context.text.labelSmall!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                        ),
                    ],
                  ),
                  */
                ],
              ),
              if (otherActive.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final peer in otherActive)
                      Container(
                        key: ValueKey('work_clock_teammate_chip_${peer.id}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.infoSubtle,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: AppTheme.hairlineOf(context),
                          ),
                        ),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Icon(
                              Icons.groups_rounded,
                              size: 18,
                              color: AppTheme.infoInk,
                            ),
                            Text(
                              '${peer.displayTechnicianName} · Running ',
                              style: context.text.labelMedium!.copyWith(
                                color: AppTheme.infoInk,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            _LiveElapsedText(
                              startedAtUtc: peer.startedAtUtc,
                              style: context.text.labelMedium!.copyWith(
                                fontFamily: AppTheme.fontMono,
                                color: AppTheme.infoInk,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              if (myActive != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.fillOf(context),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: accent.withValues(alpha: 0.45)),
                  ),
                  // Gene - Dec, 14, 2026: accumulate prior completed time in main live counter
                  /*
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text(
                            'ACTIVE SESSION',
                            style: context.text.labelSmall!.copyWith(
                              color: accentInk,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          _LiveElapsedText(
                            key: ValueKey(
                              'work_clock_live_${widget.entityType}_${widget.entityId}',
                            ),
                            startedAtUtc: myActive.startedAtUtc,
                            style: context.text.headlineMedium!.copyWith(
                              fontFamily: AppTheme.fontMono,
                              color: accentInk,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Started ${formatTimingDateTime(myActive.startedAtUtc, includeYear: true)}',
                        style: context.text.bodySmall,
                      ),
                  */
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text(
                            summary.totalCompletedSeconds > 0
                                ? 'TOTAL TIME CONSUMED · SESSION #${summary.sessionCount}'
                                : 'ACTIVE SESSION',
                            style: context.text.labelSmall!.copyWith(
                              color: accentInk,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          _LiveElapsedText(
                            key: ValueKey(
                              'work_clock_live_${widget.entityType}_${widget.entityId}',
                            ),
                            startedAtUtc: myActive.startedAtUtc,
                            priorCompletedSeconds:
                                summary.totalCompletedSeconds,
                            style: context.text.headlineMedium!.copyWith(
                              fontFamily: AppTheme.fontMono,
                              color: accentInk,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Started ${formatTimingDateTime(myActive.startedAtUtc, includeYear: true)}',
                        style: context.text.bodySmall,
                      ),
                      if (summary.totalCompletedSeconds > 0) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 4,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Previous: ${formatClockHms(summary.totalCompletedSeconds)} · This session:',
                              style: context.text.bodySmall!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                            ),
                            _LiveElapsedText(
                              startedAtUtc: myActive.startedAtUtc,
                              style: context.text.bodySmall!.copyWith(
                                fontFamily: AppTheme.fontMono,
                                color: AppTheme.inkOf(context),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (myActive.startNotes != null &&
                          myActive.startNotes!.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Start note: ${myActive.startNotes!}',
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      key: stopButtonKey,
                      onPressed: isBusy
                          ? null
                          : () => _handleStop(context, myActive),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(172, 48),
                      ),
                      icon: isBusy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.stop_rounded, size: 22),
                      label: const Text('Finish / Stop Clock'),
                    ),
                    OutlinedButton.icon(
                      key: cancelButtonKey,
                      onPressed: isBusy
                          ? null
                          : () => _handleCancel(context, myActive),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(140, 48),
                      ),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      label: const Text('Cancel Clock'),
                    ),
                  ],
                ),
              ] else if (widget.canStartClock) ...[
                if (_showStartNotes) ...[
                  TextField(
                    key: ValueKey(
                      'work_clock_start_notes_${widget.entityType}_${widget.entityId}',
                    ),
                    controller: _startNotesController,
                    maxLength: 500,
                    maxLines: 2,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Start note (optional)',
                      hintText: 'Optional note when starting clock',
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      key: startButtonKey,
                      onPressed: (isBusy || widget.hasOtherActiveOrder)
                          ? null
                          : () => _handleStart(context),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(164, 48),
                      ),
                      icon: isBusy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.play_arrow_rounded, size: 22),
                      label: Text(
                        summary.sessionCount > 0
                            ? 'Start New Session'
                            : 'Start Clock',
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _showStartNotes = !_showStartNotes),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(128, 48),
                      ),
                      icon: Icon(
                        _showStartNotes
                            ? Icons.expand_less_rounded
                            : Icons.note_add_outlined,
                        size: 20,
                      ),
                      label: Text(
                        _showStartNotes ? 'Hide note' : 'Add start note',
                      ),
                    ),
                  ],
                ),
                if (widget.hasOtherActiveOrder) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Finish your active clock on the other order before starting this one.',
                    style: context.text.bodySmall!.copyWith(
                      color: AppTheme.warningInkOf(context),
                    ),
                  ),
                ],
              ],
              if (summary.sessions.isNotEmpty ||
                  widget.fallbackStartTime != null) ...[
                const SizedBox(height: 14),
                Divider(height: 1, color: AppTheme.hairlineOf(context)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Session History (${summary.sessions.isNotEmpty ? visibleSessions.length : 1})',
                      style: context.text.labelLarge,
                    ),
                    if (summary.cancelledCount > 0)
                      FilterChip(
                        key: ValueKey(
                          'work_clock_show_cancelled_${widget.entityType}_${widget.entityId}',
                        ),
                        label: Text(
                          'Show cancelled (${summary.cancelledCount})',
                        ),
                        selected: _showCancelled,
                        onSelected: (v) =>
                            setState(() => _showCancelled = v),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (summary.sessions.isEmpty &&
                    widget.fallbackStartTime != null)
                  _LegacyFallbackRow(
                    startTime: widget.fallbackStartTime!,
                    endTime: widget.fallbackEndTime,
                    userLabel: widget.fallbackUserLabel,
                  )
                else if (visibleSessions.isEmpty)
                  Text(
                    'No active or completed clock sessions yet.',
                    style: context.text.bodySmall!.copyWith(
                      color: AppTheme.secondaryInkOf(context),
                    ),
                  )
                else
                  for (var i = 0; i < visibleSessions.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 14,
                        color: AppTheme.hairlineOf(context),
                      ),
                    _WorkClockSessionRow(
                      session: visibleSessions[i],
                      sessionNumber: visibleSessions.length - i,
                    ),
                  ],
              ],
            ],
          ),
        ),
      );
    });
  }
}

class _LiveElapsedText extends StatefulWidget {
  final DateTime startedAtUtc;
  // Gene - Dec, 14, 2026: allow adding prior completed seconds for cumulative counter
  final int priorCompletedSeconds;
  final TextStyle? style;

  /*
  const _LiveElapsedText({
    super.key,
    required this.startedAtUtc,
    this.style,
  });
  */
  const _LiveElapsedText({
    super.key,
    required this.startedAtUtc,
    this.priorCompletedSeconds = 0,
    this.style,
  });

  @override
  State<_LiveElapsedText> createState() => _LiveElapsedTextState();
}

class _LiveElapsedTextState extends State<_LiveElapsedText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    /*
    final secs = DateTime.now().toUtc().difference(widget.startedAtUtc).inSeconds;
    return Text(
      formatClockHms(secs < 0 ? 0 : secs),
      style: widget.style,
    );
    */
    final secs =
        DateTime.now().toUtc().difference(widget.startedAtUtc).inSeconds;
    final currentSecs = secs < 0 ? 0 : secs;
    final priorSecs =
        widget.priorCompletedSeconds < 0 ? 0 : widget.priorCompletedSeconds;
    return Text(
      formatClockHms(priorSecs + currentSecs),
      style: widget.style,
    );
  }
}

class _LiveTotalElapsedBadge extends StatefulWidget {
  final OrderClockSummary summary;

  const _LiveTotalElapsedBadge({required this.summary});

  @override
  State<_LiveTotalElapsedBadge> createState() => _LiveTotalElapsedBadgeState();
}

class _LiveTotalElapsedBadgeState extends State<_LiveTotalElapsedBadge> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalSecs =
        widget.summary.totalElapsedSecondsAt(DateTime.now().toUtc());
    return Text(
      'Total ${formatClockHms(totalSecs)}',
      style: context.text.labelMedium!.copyWith(
        fontFamily: AppTheme.fontMono,
        color: AppTheme.inkOf(context),
      ),
    );
  }
}

class _WorkClockSessionRow extends StatelessWidget {
  final WorkClockSession session;
  final int sessionNumber;

  const _WorkClockSessionRow({
    required this.session,
    required this.sessionNumber,
  });

  @override
  Widget build(BuildContext context) {
    final (Color statusInk, Color statusBg) = switch (session.status) {
      WorkClockStatus.running => (AppTheme.infoInkOf(context), AppTheme.infoSubtle),
      WorkClockStatus.cancelled => (
          AppTheme.dangerInkOf(context),
          AppTheme.dangerSubtle,
        ),
      _ => (AppTheme.successInkOf(context), AppTheme.successSubtle),
    };
    final durationLabel = session.isRunning
        ? null
        : formatClockHms(session.elapsedSecondsAt(DateTime.now().toUtc()));

    return Column(
      key: ValueKey('work_clock_session_row_${session.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '#$sessionNumber · ${session.displayTechnicianName}',
              style: context.text.labelMedium!.copyWith(
                color: AppTheme.inkOf(context),
                fontWeight: FontWeight.w700,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
            if (durationLabel != null)
              Text(
                durationLabel,
                style: context.text.labelMedium!.copyWith(
                  fontFamily: AppTheme.fontMono,
                  color: session.isCancelled
                      ? AppTheme.secondaryInkOf(context)
                      : AppTheme.successInkOf(context),
                ),
              )
            else
              _LiveElapsedText(
                startedAtUtc: session.startedAtUtc,
                style: context.text.labelMedium!.copyWith(
                  fontFamily: AppTheme.fontMono,
                  color: AppTheme.infoInkOf(context),
                  fontWeight: FontWeight.w700,
                ),
              ),
            Icon(
              session.isSynced
                  ? Icons.cloud_done_rounded
                  : Icons.cloud_off_rounded,
              size: 18,
              color: session.isSynced
                  ? AppTheme.successInkOf(context)
                  : AppTheme.warningInkOf(context),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          session.stoppedAtUtc != null
              ? formatTimingRange(
                  session.startedAtUtc,
                  session.stoppedAtUtc,
                  includeYear: true,
                )
              : 'Started ${formatTimingDateTime(session.startedAtUtc, includeYear: true)} · Running',
          style: context.text.bodySmall,
        ),
        if (session.pauseReason != null &&
            session.pauseReason!.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Builder(
            builder: (context) {
              final pill = AppTheme.outcomePillColors(
                context,
                session.pauseReason!,
              );
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
        if (session.startNotes != null &&
            session.startNotes!.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            'Start: ${session.startNotes!}',
            style: context.text.bodySmall!.copyWith(
              color: AppTheme.secondaryInkOf(context),
            ),
          ),
        ],
        if (session.stopNotes != null &&
            session.stopNotes!.trim().isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            'Stop: ${session.stopNotes!}',
            style: context.text.bodySmall!.copyWith(
              color: AppTheme.secondaryInkOf(context),
            ),
          ),
        ],
      ],
    );
  }
}

class _LegacyFallbackRow extends StatelessWidget {
  final DateTime startTime;
  final DateTime? endTime;
  final String? userLabel;

  const _LegacyFallbackRow({
    required this.startTime,
    this.endTime,
    this.userLabel,
  });

  @override
  Widget build(BuildContext context) {
    final normalizedStart = normalizeTimingTimestamp(startTime);
    final normalizedEnd = normalizeTimingTimestamp(endTime);
    if (normalizedStart == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Synced summary (${userLabel?.trim().isNotEmpty == true ? userLabel!.trim() : 'Technician'})',
          style: context.text.labelMedium!.copyWith(
            color: AppTheme.secondaryInkOf(context),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          normalizedEnd != null && normalizedEnd.isAfter(normalizedStart)
              ? formatTimingRange(
                  normalizedStart,
                  normalizedEnd,
                  includeYear: true,
                )
              : 'Started ${formatTimingDateTime(normalizedStart, includeYear: true)}',
          style: context.text.bodySmall,
        ),
      ],
    );
  }
}
