// Gene - Nov, 29, 2026: Bottom sheet for changing open Service Order status (Scheduled, In Progress, Rescheduled with RescheduleReasons) matching Job Order StatusChangeSheet rules.
import 'package:flutter/material.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../jobs/models/job_order_model.dart' show RescheduleReasons;

/// What the technician chose on [ServiceOrderStatusChangeSheet].
class ServiceOrderStatusChange {
  final String visitStatus;
  final String? visitRemarks;

  const ServiceOrderStatusChange({
    required this.visitStatus,
    this.visitRemarks,
  });
}

/// Bottom sheet where the technician moves an open Service Order between
/// Scheduled, In Progress, and Rescheduled. Choosing Rescheduled requires
/// picking one reason from [RescheduleReasons.all].
class ServiceOrderStatusChangeSheet extends StatefulWidget {
  final String currentVisitStatus;
  final String? currentRemarks;
  // Gene - Dec, 14, 2026: allow pre-selecting Rescheduled or Failed from quick buttons
  final String? initialVisitStatus;

  /*
  const ServiceOrderStatusChangeSheet({
    super.key,
    required this.currentVisitStatus,
    this.currentRemarks,
  });

  static Future<ServiceOrderStatusChange?> show(
    BuildContext context, {
    required String currentVisitStatus,
    String? currentRemarks,
  }) {
    return showModalBottomSheet<ServiceOrderStatusChange>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ServiceOrderStatusChangeSheet(
        currentVisitStatus: currentVisitStatus,
        currentRemarks: currentRemarks,
      ),
    );
  }
  */
  const ServiceOrderStatusChangeSheet({
    super.key,
    required this.currentVisitStatus,
    this.currentRemarks,
    this.initialVisitStatus,
  });

  static Future<ServiceOrderStatusChange?> show(
    BuildContext context, {
    required String currentVisitStatus,
    String? currentRemarks,
    String? initialVisitStatus,
  }) {
    return showModalBottomSheet<ServiceOrderStatusChange>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ServiceOrderStatusChangeSheet(
        currentVisitStatus: currentVisitStatus,
        currentRemarks: currentRemarks,
        initialVisitStatus: initialVisitStatus,
      ),
    );
  }

  @override
  State<ServiceOrderStatusChangeSheet> createState() =>
      _ServiceOrderStatusChangeSheetState();
}

class _ServiceOrderStatusChangeSheetState
    extends State<ServiceOrderStatusChangeSheet> {
  /*
  static String _normalizeInitial(String raw) {
    final lower = raw.trim().toLowerCase().replaceAll(RegExp(r'[-_\s]+'), '');
    if (lower.startsWith('reschedule')) return 'Rescheduled';
    if (lower == 'inprogress') return 'In Progress';
    return 'Scheduled';
  }

  late String _status = _normalizeInitial(widget.currentVisitStatus);
  late String? _reason =
      RescheduleReasons.all.contains(widget.currentRemarks?.trim())
          ? widget.currentRemarks!.trim()
          : null;

  bool get _isRescheduled => _status == 'Rescheduled';

  bool get _canSave => !_isRescheduled || _reason != null;

  void _save() {
    Navigator.of(context).pop(
      ServiceOrderStatusChange(
        visitStatus: _status,
        visitRemarks: _isRescheduled ? _reason : null,
      ),
    );
  }
  */
  // Gene - Dec, 14, 2026: support Failed option with required reason list
  static String _normalizeInitial(String raw) {
    final lower = raw.trim().toLowerCase().replaceAll(RegExp(r'[-_\s]+'), '');
    if (lower.startsWith('reschedule')) return 'Rescheduled';
    if (lower == 'failed') return 'Failed';
    if (lower == 'inprogress') return 'In Progress';
    return 'Scheduled';
  }

  late String _status =
      _normalizeInitial(widget.initialVisitStatus ?? widget.currentVisitStatus);
  late String? _reason =
      RescheduleReasons.all.contains(widget.currentRemarks?.trim())
          ? widget.currentRemarks!.trim()
          : null;

  bool get _isRescheduled => _status == 'Rescheduled';
  bool get _isFailed => _status == 'Failed';
  bool get _needsReason => _isRescheduled || _isFailed;

  bool get _canSave => !_needsReason || _reason != null;

  void _save() {
    Navigator.of(context).pop(
      ServiceOrderStatusChange(
        visitStatus: _status,
        visitRemarks: _needsReason ? _reason : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCard : Colors.white;
    final muted = AppTheme.secondaryInkOf(context);

    return Material(
      color: bg,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).padding.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Icon(
                    Icons.event_repeat_rounded,
                    size: 22,
                    color: AppTheme.serviceOrderInkOf(context),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Change status',
                      style: context.text.titleMedium!
                          .copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  _ServiceStatusOptionRow(
                    key: const ValueKey('so_status_option_scheduled'),
                    label: 'Scheduled',
                    hint: 'Visit goes ahead as planned',
                    icon: Icons.calendar_today_rounded,
                    selected: _status == 'Scheduled',
                    onTap: () => setState(() => _status = 'Scheduled'),
                  ),
                  _ServiceStatusOptionRow(
                    key: const ValueKey('so_status_option_inprogress'),
                    label: 'In Progress',
                    hint: 'Technician currently working on site',
                    icon: Icons.pending_actions_rounded,
                    selected: _status == 'In Progress',
                    onTap: () => setState(() => _status = 'In Progress'),
                  ),
                  _ServiceStatusOptionRow(
                    key: const ValueKey('so_status_option_rescheduled'),
                    label: 'Rescheduled',
                    hint: 'Visit could not go ahead today',
                    icon: Icons.event_repeat_rounded,
                    selected: _isRescheduled,
                    onTap: () => setState(() => _status = 'Rescheduled'),
                  ),
                  // Gene - Dec, 14, 2026: add Failed option in SO status sheet
                  _ServiceStatusOptionRow(
                    key: const ValueKey('so_status_option_failed'),
                    label: 'Failed',
                    hint: 'Visit could not be completed and moves to history',
                    icon: Icons.cancel_outlined,
                    selected: _isFailed,
                    onTap: () => setState(() => _status = 'Failed'),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    alignment: Alignment.topCenter,
                    /*
                    child: _isRescheduled
                    */
                    // Gene - Dec, 14, 2026: show Status Remarks picker for Failed as well as Rescheduled
                    child: _needsReason
                        ? Column(
                            key: const ValueKey('so_status_remarks_field'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Divider(height: 1),
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(20, 14, 20, 4),
                                child: Text(
                                  'STATUS REMARKS',
                                  style: context.text.labelMedium!
                                      .copyWith(color: muted),
                                ),
                              ),
                              for (final reason in RescheduleReasons.all)
                                _ServiceStatusOptionRow(
                                  key: ValueKey('so_status_reason_$reason'),
                                  label: reason,
                                  icon: Icons.notes_rounded,
                                  selected: _reason == reason,
                                  onTap: () => setState(() => _reason = reason),
                                ),
                            ],
                          )
                        : const SizedBox(width: double.infinity),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  key: const ValueKey('so_status_change_save'),
                  onPressed: _canSave ? _save : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.serviceOrderAccent,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.check_rounded, size: 20),
                  /*
                  label: Text(
                    _isRescheduled && _reason == null
                        ? 'Pick a reason to save'
                        : 'Save status',
                  ),
                  */
                  // Gene - Dec, 14, 2026: prompt for reason whenever Rescheduled or Failed is chosen
                  label: Text(
                    _needsReason && _reason == null
                        ? 'Pick a reason to save'
                        : 'Save status',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServiceStatusOptionRow extends StatelessWidget {
  final String label;
  final String? hint;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ServiceStatusOptionRow({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final accent = AppTheme.serviceOrderAccent;
    final ink = AppTheme.serviceOrderInkOf(context);
    return Semantics(
      selected: selected,
      child: ListTile(
        minTileHeight: AppTheme.minTarget,
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.serviceOrderSubtleBgOf(context)
                : AppTheme.fillOf(context),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 20,
            color: selected ? ink : AppTheme.secondaryInkOf(context),
          ),
        ),
        title: Text(
          label,
          style: context.text.titleSmall!.copyWith(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? ink : null,
          ),
        ),
        subtitle:
            hint == null ? null : Text(hint!, style: context.text.bodySmall),
        trailing: selected
            ? Icon(Icons.check_circle_rounded, color: accent, size: 20)
            : null,
        onTap: onTap,
      ),
    );
  }
}
