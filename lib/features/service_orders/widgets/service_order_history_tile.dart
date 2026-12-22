// Gene - Nov, 29, 2026: Dedicated read-only history tile for finished Service Orders matching JobHistoryTile (no WorkTimingBar or Start Again).
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
// Gene - Dec, 2, 2026: import LocationService for deduplicated place strings
import '../../../core/services/location_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/status_rail_row.dart';
// Gene - Dec, 13, 2026: import team assignment badge for SO history rows
import '../../teams/models/team_models.dart';
import '../../teams/widgets/assignment_widgets.dart';
import '../models/service_order_model.dart';

class ServiceOrderHistoryTile extends StatelessWidget {
  final ServiceOrderDto order;
  final VoidCallback? onTap;
  final OrderAssignmentSummary? assignmentSummary;

  const ServiceOrderHistoryTile({
    super.key,
    required this.order,
    this.onTap,
    this.assignmentSummary,
  });

  static final _dateFormat = DateFormat('MMM d, yyyy');
  static final _dayFormat = DateFormat('MMM d');
  static final _yearFormat = DateFormat('yyyy');

  static String? dateLabel(ServiceOrderDto order) {
    final d = order.historyDate?.toLocal();
    return d == null ? null : _dateFormat.format(d);
  }

  static String leadingLabel(ServiceOrderDto order) {
    final d = order.historyDate?.toLocal();
    if (d == null) return 'No\ndate';
    return '${_dayFormat.format(d)}\n${_yearFormat.format(d)}';
  }

  @override
  Widget build(BuildContext context) {
    final (label, rail, ink) = serviceOrderHistoryStatusWord(context, order);
    /*
    final place = [
      order.address.trim(),
      if (order.barangay?.trim().isNotEmpty == true) order.barangay!.trim(),
      if (order.city?.trim().isNotEmpty == true) order.city!.trim(),
    ].where((s) => s.isNotEmpty).join(', ');
    final large = MediaQuery.textScalerOf(context).scale(16) / 16 > 1.2;
    final d = order.historyDate?.toLocal();
    final repairCat = order.repairCategory?.trim();
    final footnote = [
      if (large) dateLabel(order) ?? 'No date recorded',
      if (order.concern.trim().isNotEmpty) order.concern.trim(),
      if (repairCat != null &&
          repairCat.isNotEmpty &&
          repairCat.toLowerCase() != order.concern.trim().toLowerCase())
        repairCat,
    ].join(' · ');
    */
    // Gene - Dec, 2, 2026: deduplicate address segments and hide legacy numeric repairCategory IDs
    /*
    final place = LocationService.formatDisplayPlace(
      order.address,
      barangay: order.barangay,
      city: order.city,
    );
    */
    final place = LocationService.formatDisplayPlace(
      order.address,
      barangay: order.barangay,
      city: order.city,
    );
    final large = MediaQuery.textScalerOf(context).scale(16) / 16 > 1.2;
    final d = order.historyDate?.toLocal();
    final rawRepairCat = order.repairCategory?.trim();
    final repairCat = (rawRepairCat != null &&
            rawRepairCat.isNotEmpty &&
            !RegExp(r'^\d{10,}$').hasMatch(rawRepairCat))
        ? rawRepairCat
        : null;
    final footnote = [
      if (large) dateLabel(order) ?? 'No date recorded',
      if (order.concern.trim().isNotEmpty) order.concern.trim(),
      if (repairCat != null &&
          repairCat.toLowerCase() != order.concern.trim().toLowerCase())
        repairCat,
    ].join(' · ');
    final soCode = 'SO-${order.id.toString().padLeft(4, '0')}';
    final dataLine = order.accountNumber.trim().isNotEmpty
        ? '$soCode (${order.accountNumber.trim()})'
        : soCode;

    return StatusRailRow(
      key: ValueKey('service_order_history_tile_${order.id}'),
      leading: large
          ? (d == null ? 'No\ndate' : _dayFormat.format(d))
          : leadingLabel(order),
      railColor: rail,
      statusInk: ink,
      borderColor: AppTheme.serviceOrderSubtleBorderOf(context),
      headerBadge: (assignmentSummary != null && !assignmentSummary!.isEmpty)
          ? AssignmentBadge(summary: assignmentSummary!)
          : null,
      title: order.fullName,
      subtitle: place.isEmpty ? null : place,
      data: dataLine,
      footnote: footnote.isEmpty ? null : footnote,
      statusLabel: label,
      onTap: onTap,
    );
  }
}

/// The status word, rail, and ink colours for a finished Service Order.
(String, Color, Color) serviceOrderHistoryStatusWord(
  BuildContext context,
  ServiceOrderDto o,
) {
  if (!o.isSynced) {
    return ('Pending sync', AppTheme.warning, AppTheme.warningInkOf(context));
  }
  final visit = (o.visitStatus ?? '').trim();
  final visitLower = visit.toLowerCase();
  final support = o.supportStatus.trim();
  final supportLower = support.toLowerCase();

  if (o.isFailedOrCancelled) {
    final label = (visitLower == 'failed' ||
            visitLower == 'cancelled' ||
            visitLower == 'canceled')
        ? visit
        : (support.isNotEmpty ? support : 'Failed');
    return (label, AppTheme.danger, AppTheme.dangerInkOf(context));
  }

  if (visitLower.contains('reschedul') || supportLower.contains('reschedul')) {
    final label = visitLower.contains('reschedul') ? visit : support;
    return (
      label.isNotEmpty ? label : 'Rescheduled',
      AppTheme.rescheduledOrange,
      AppTheme.rescheduledInkOf(context),
    );
  }

  final label = (visit.isNotEmpty &&
          (visitLower == 'done' ||
              visitLower == 'resolved' ||
              visitLower == 'completed'))
      ? visit
      : (support.isNotEmpty &&
              (supportLower == 'resolved' ||
                  supportLower == 'closed' ||
                  supportLower == 'completed' ||
                  supportLower == 'done')
          ? support
          : 'Done');
  return (label, AppTheme.success, AppTheme.successInkOf(context));
}
