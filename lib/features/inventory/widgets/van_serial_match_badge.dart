import 'package:flutter/material.dart';

import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../models/inventory_models.dart';

({String? text, Color? color}) vanStockBadgeForItem(
  BuildContext context,
  InvItemDto? sku,
  Map<int, double> teamStockByItemId,
) {
  if (sku == null) return (text: null, color: null);
  final qty = teamStockByItemId[sku.id] ?? 0.0;
  final text = 'Van: ${formatQuantityNumber(qty)} ${sku.consumeUnit} left';
  final color = qty < 0
      ? AppTheme.dangerInkOf(context)
      : (qty > 0
          ? AppTheme.successInkOf(context)
          : AppTheme.warningInkOf(context));
  return (text: text, color: color);
}

class VanSerialMatchBadge extends StatelessWidget {
  final TeamSerializedUnitDto unit;

  const VanSerialMatchBadge({super.key, required this.unit});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF142E1D) : AppTheme.successSubtle;
    final ink = AppTheme.successInkOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(Icons.verified_rounded, size: 20, color: ink),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Van Stock Match: ${unit.resolvedModelName}',
                style: context.text.bodySmall!.copyWith(
                  color: ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
