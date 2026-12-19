// Gene - Dec, 13, 2026: Modal stop/finish bottom sheet and non-destructive cancel confirmation dialog for Work Clocks v2.
import 'package:flutter/material.dart';

import '../../../core/database/models/work_clock_session.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';

class WorkClockStopResult {
  final String? pauseReason;
  final String? stopNotes;

  const WorkClockStopResult({
    this.pauseReason,
    this.stopNotes,
  });
}

Future<WorkClockStopResult?> showWorkClockStopSheet(
  BuildContext context, {
  String? initialPauseReason,
  String? orderLabel,
  int? elapsedSeconds,
}) {
  return showModalBottomSheet<WorkClockStopResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => _WorkClockStopSheetBody(
      initialPauseReason: initialPauseReason,
      orderLabel: orderLabel,
      elapsedSeconds: elapsedSeconds,
    ),
  );
}

class _WorkClockStopSheetBody extends StatefulWidget {
  final String? initialPauseReason;
  final String? orderLabel;
  final int? elapsedSeconds;

  const _WorkClockStopSheetBody({
    this.initialPauseReason,
    this.orderLabel,
    this.elapsedSeconds,
  });

  @override
  State<_WorkClockStopSheetBody> createState() =>
      _WorkClockStopSheetBodyState();
}

class _WorkClockStopSheetBodyState extends State<_WorkClockStopSheetBody> {
  late final TextEditingController _notesController;
  String? _selectedReason;

  @override
  void initState() {
    super.initState();
    _selectedReason = widget.initialPauseReason;
    _notesController = TextEditingController();
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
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
            const SizedBox(height: 14),
            */
            // Gene - Dec, 19, 2026: skip manual handle because the theme shows one already
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Finish / Stop Clock',
                  style: context.text.titleLarge,
                ),
                if (widget.elapsedSeconds != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.fillOf(context),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      formatClockHms(widget.elapsedSeconds!),
                      style: context.text.labelLarge!.copyWith(
                        fontFamily: AppTheme.fontMono,
                      ),
                    ),
                  ),
              ],
            ),
            if (widget.orderLabel != null &&
                widget.orderLabel!.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                widget.orderLabel!,
                style: context.text.bodySmall!.copyWith(
                  color: AppTheme.secondaryInkOf(context),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              'Reason (optional)',
              style: context.text.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final reason in WorkClockPauseReasons.all)
                  ChoiceChip(
                    key: ValueKey('work_clock_reason_chip_$reason'),
                    label: Text(reason),
                    selected: _selectedReason == reason,
                    onSelected: (selected) {
                      setState(() {
                        _selectedReason = selected ? reason : null;
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('work_clock_stop_notes_field'),
              controller: _notesController,
              maxLength: 500,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Stop notes (optional)',
                hintText: 'Add work progress, wait reason, or handover note',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(112, 48),
                  ),
                  child: const Text('Back'),
                ),
                FilledButton.icon(
                  key: const ValueKey('work_clock_confirm_stop_button'),
                  onPressed: () {
                    Navigator.of(context).pop(
                      WorkClockStopResult(
                        pauseReason: _selectedReason,
                        stopNotes: clipWorkClockText(_notesController.text, 500),
                      ),
                    );
                  },
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(168, 48),
                  ),
                  icon: const Icon(Icons.stop_rounded, size: 22),
                  label: const Text('Stop Clock'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<WorkClockStopResult?> showWorkClockCancelDialog(
  BuildContext context, {
  String? orderLabel,
}) {
  return showDialog<WorkClockStopResult>(
    context: context,
    builder: (ctx) => _WorkClockCancelDialog(orderLabel: orderLabel),
  );
}

class _WorkClockCancelDialog extends StatefulWidget {
  final String? orderLabel;

  const _WorkClockCancelDialog({this.orderLabel});

  @override
  State<_WorkClockCancelDialog> createState() => _WorkClockCancelDialogState();
}

class _WorkClockCancelDialogState extends State<_WorkClockCancelDialog> {
  final _notesController = TextEditingController();

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Cancel Accidental Clock?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.orderLabel != null ? '${widget.orderLabel} · ' : ''}'
              'This voids the session with status CANCELLED and 0 duration. '
              'It is excluded from total work time and kept in audit history.',
              style: context.text.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('work_clock_cancel_notes_field'),
              controller: _notesController,
              maxLength: 500,
              maxLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Cancel note (optional)',
                hintText: 'e.g. Started by mistake',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(minimumSize: const Size(108, 48)),
          child: const Text('Keep Running'),
        ),
        FilledButton(
          key: const ValueKey('work_clock_confirm_cancel_button'),
          onPressed: () {
            Navigator.of(context).pop(
              WorkClockStopResult(
                pauseReason: 'Cancelled',
                stopNotes: clipWorkClockText(_notesController.text, 500),
              ),
            );
          },
          style: FilledButton.styleFrom(
            backgroundColor: AppTheme.dangerInkOf(context),
            foregroundColor: Colors.white,
            minimumSize: const Size(124, 48),
          ),
          child: const Text('Cancel Clock'),
        ),
      ],
    );
  }
}
