// Gene - Nov, 29, 2026: Bottom sheet for changing open Service Order status (Scheduled, In Progress, Rescheduled with RescheduleReasons) matching Job Order StatusChangeSheet rules.
import 'package:flutter/material.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
// Gene - Dec, 15, 2026: import picker and technician catalogs for SO Who Visited and Onsite Remarks
import '../../../core/widgets/searchable_picker_sheet.dart';
import '../../auth/signals/auth_signals.dart';
import '../../catalogs/services/catalog_service.dart';
/*
import '../../jobs/models/job_order_model.dart' show RescheduleReasons;
*/

/// What the technician chose on [ServiceOrderStatusChangeSheet].
/*
class ServiceOrderStatusChange {
  final String visitStatus;
  final String? visitRemarks;

  const ServiceOrderStatusChange({
    required this.visitStatus,
    this.visitRemarks,
  });
}
*/
// Gene - Dec, 15, 2026: carry visitBy alongside visitRemarks for Rescheduled and Failed SO updates
class ServiceOrderStatusChange {
  final String visitStatus;
  final String? visitBy;
  final String? visitRemarks;

  const ServiceOrderStatusChange({
    required this.visitStatus,
    this.visitBy,
    this.visitRemarks,
  });
}

/// Bottom sheet where the technician moves an open Service Order between
/// Scheduled, In Progress, Rescheduled, and Failed. Choosing Rescheduled or
/// Failed requires picking Who Visited and entering Onsite Remarks.
class ServiceOrderStatusChangeSheet extends StatefulWidget {
  final String currentVisitStatus;
  final String? currentRemarks;
  // Gene - Dec, 14, 2026: allow pre-selecting Rescheduled or Failed from quick buttons
  final String? initialVisitStatus;
  // Gene - Dec, 15, 2026: accept current/default Who Visited and technician choices
  final String? currentVisitBy;
  final String? defaultVisitBy;
  final List<String>? technicians;

  /*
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
      // Gene - Dec, 19, 2026: hide theme handle on transparent sheet so only the inner handle shows
      showDragHandle: false,
      builder: (ctx) => ServiceOrderStatusChangeSheet(
        currentVisitStatus: currentVisitStatus,
        currentRemarks: currentRemarks,
        initialVisitStatus: initialVisitStatus,
      ),
    );
  }
  */
  const ServiceOrderStatusChangeSheet({
    super.key,
    required this.currentVisitStatus,
    this.currentRemarks,
    this.initialVisitStatus,
    this.currentVisitBy,
    this.defaultVisitBy,
    this.technicians,
  });

  static Future<ServiceOrderStatusChange?> show(
    BuildContext context, {
    required String currentVisitStatus,
    String? currentRemarks,
    String? initialVisitStatus,
    String? currentVisitBy,
    String? defaultVisitBy,
    List<String>? technicians,
  }) {
    return showModalBottomSheet<ServiceOrderStatusChange>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // Gene - Dec, 19, 2026: hide theme handle on transparent sheet so only the inner handle shows
      showDragHandle: false,
      builder: (ctx) => ServiceOrderStatusChangeSheet(
        currentVisitStatus: currentVisitStatus,
        currentRemarks: currentRemarks,
        initialVisitStatus: initialVisitStatus,
        currentVisitBy: currentVisitBy,
        defaultVisitBy: defaultVisitBy,
        technicians: technicians,
      ),
    );
  }

  @override
  State<ServiceOrderStatusChangeSheet> createState() =>
      _ServiceOrderStatusChangeSheetState();
}

class _ServiceOrderStatusChangeSheetState
    extends State<ServiceOrderStatusChangeSheet> {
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
  /*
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
  */
  // Gene - Dec, 15, 2026: replace Status Remarks list with Who Visited and free-text Onsite Remarks
  String? _visitBy;
  late List<String> _technicians;
  late final TextEditingController _onsiteRemarksController;

  bool get _isRescheduled => _status == 'Rescheduled';
  bool get _isFailed => _status == 'Failed';
  bool get _needsReason => _isRescheduled || _isFailed;
  bool get _hasVisitBy => (_visitBy?.trim().isNotEmpty ?? false);
  bool get _hasOnsiteRemarks => _onsiteRemarksController.text.trim().isNotEmpty;

  bool get _canSave => !_needsReason || (_hasVisitBy && _hasOnsiteRemarks);

  @override
  void initState() {
    super.initState();
    _visitBy = _resolveInitialVisitBy();
    _technicians = _mergeTechnicians(
      widget.technicians ?? CatalogService.fallbackTechnicians,
      _visitBy,
    );
    final currentStatus = _normalizeInitial(widget.currentVisitStatus);
    final existingRemarks =
        (currentStatus == 'Rescheduled' || currentStatus == 'Failed')
            ? (widget.currentRemarks?.trim() ?? '')
            : '';
    _onsiteRemarksController = TextEditingController(text: existingRemarks)
      ..addListener(_onRemarksChanged);
    if (widget.technicians == null) {
      CatalogService.instance.getTechnicians().then((list) {
        if (!mounted || list.isEmpty) return;
        setState(() {
          _technicians = _mergeTechnicians(list, _visitBy);
        });
      });
    }
  }

  String? _resolveInitialVisitBy() {
    final candidates = [
      widget.currentVisitBy,
      AuthSignals.instance.currentUser.value?.fullName,
      AuthSignals.instance.currentUser.value?.email,
      widget.defaultVisitBy,
    ];
    for (final raw in candidates) {
      final clean = raw?.trim();
      if (clean != null && clean.isNotEmpty) return clean;
    }
    return null;
  }

  static List<String> _mergeTechnicians(List<String> source, String? current) {
    final items = <String>[
      for (final t in source)
        if (t.trim().isNotEmpty) t.trim(),
    ];
    final cleanCurrent = current?.trim();
    if (cleanCurrent != null &&
        cleanCurrent.isNotEmpty &&
        !items.any((t) => t.toLowerCase() == cleanCurrent.toLowerCase())) {
      items.insert(0, cleanCurrent);
    }
    return items;
  }

  void _onRemarksChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _onsiteRemarksController.removeListener(_onRemarksChanged);
    _onsiteRemarksController.dispose();
    super.dispose();
  }

  Future<void> _pickVisitBy() async {
    final picked = await SearchablePickerSheet.show<String>(
      context,
      title: 'Who Visited',
      icon: Icons.person_outline_rounded,
      searchHint: 'Search technician...',
      items: _technicians,
      titleOf: (t) => t,
      matches: (t, q) => t.toLowerCase().contains(q),
      isSelected: (t) =>
          t.toLowerCase() == (_visitBy ?? '').trim().toLowerCase(),
      emptyMessage: (q) => 'No technician matching "$q"',
    );
    if (picked != null && mounted) {
      setState(() => _visitBy = picked);
    }
  }

  void _save() {
    Navigator.of(context).pop(
      ServiceOrderStatusChange(
        visitStatus: _status,
        visitBy: _needsReason ? _visitBy!.trim() : null,
        visitRemarks:
            _needsReason ? _onsiteRemarksController.text.trim() : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCard : Colors.white;
    /*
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
    */
    // Gene - Dec, 15, 2026: keep sheet above keyboard and avoid overflow on small screens
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxSheetHeight = ((screenHeight - viewInsetsBottom) * 0.85)
        .clamp(280.0, screenHeight);

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      child: Material(
        color: bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: Container(
          constraints: BoxConstraints(maxHeight: maxSheetHeight),
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 16,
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
                    */
                    // Gene - Dec, 15, 2026: show only Who Visited and Onsite Remarks on Rescheduled or Failed SO
                    child: _needsReason
                        ? Column(
                            key: const ValueKey(
                                'so_status_visit_and_remarks_section'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Divider(height: 1),
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 12, 16, 12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    PickerField(
                                      key: const ValueKey(
                                          'so_status_visit_by_field'),
                                      label: 'Who Visited',
                                      value: _visitBy?.trim(),
                                      placeholder: 'Select technician...',
                                      icon: Icons.person_outline_rounded,
                                      onTap: _pickVisitBy,
                                    ),
                                    const SizedBox(height: 12),
                                    TextFormField(
                                      key: const ValueKey(
                                          'so_status_onsite_remarks_field'),
                                      controller: _onsiteRemarksController,
                                      maxLines: 3,
                                      decoration: const InputDecoration(
                                        labelText: 'Onsite Remarks',
                                        hintText: 'Enter onsite remarks...',
                                        alignLabelWithHint: true,
                                      ),
                                    ),
                                  ],
                                ),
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
                  // Gene - Dec, 14, 2026: prompt for reason whenever Rescheduled or Failed is chosen
                  label: Text(
                    _needsReason && _reason == null
                        ? 'Pick a reason to save'
                        : 'Save status',
                  ),
                  */
                  // Gene - Dec, 15, 2026: prompt for Who Visited or Onsite Remarks before saving
                  label: Text(
                    _needsReason && !_hasVisitBy
                        ? 'Pick who visited to save'
                        : (_needsReason && !_hasOnsiteRemarks
                            ? 'Enter onsite remarks to save'
                            : 'Save status'),
                  ),
                ),
              ),
            ),
          ],
        ),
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
