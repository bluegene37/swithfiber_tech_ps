import 'package:flutter/material.dart';

import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_search_field.dart';
import '../models/inventory_models.dart';

Future<InvItemDto?> showSkuMaterialPickerSheet(
  BuildContext context, {
  required List<InvItemDto> items,
  required Map<int, double> teamStockByItemId,
  List<InvCategoryDto> categories = const [],
  int? selectedItemId,
  bool initialIncludeOsp = false,
}) {
  return showModalBottomSheet<InvItemDto>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    // Gene - Dec, 19, 2026: hide theme handle on transparent sheet so only the inner handle shows
    showDragHandle: false,
    builder: (_) => _SkuMaterialPickerSheet(
      items: items,
      teamStockByItemId: teamStockByItemId,
      categories: categories,
      selectedItemId: selectedItemId,
      initialIncludeOsp: initialIncludeOsp,
    ),
  );
}

class _SkuMaterialPickerSheet extends StatefulWidget {
  final List<InvItemDto> items;
  final Map<int, double> teamStockByItemId;
  final List<InvCategoryDto> categories;
  final int? selectedItemId;
  final bool initialIncludeOsp;

  const _SkuMaterialPickerSheet({
    required this.items,
    required this.teamStockByItemId,
    required this.categories,
    this.selectedItemId,
    this.initialIncludeOsp = false,
  });

  @override
  State<_SkuMaterialPickerSheet> createState() =>
      _SkuMaterialPickerSheetState();
}

class _SkuMaterialPickerSheetState extends State<_SkuMaterialPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  late bool _includeOsp = widget.initialIncludeOsp;
  int? _selectedCategoryId;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<InvItemDto> get _scopeItems {
    return widget.items.where((item) {
      if (item.trackingMode != 'CONSUMABLE') return false;
      final scope = item.fieldScope.toUpperCase();
      if (_includeOsp) {
        return scope == 'FTTH' || scope == 'BOTH' || scope == 'OSP';
      }
      return scope == 'FTTH' || scope == 'BOTH';
    }).toList();
  }

  List<InvCategoryDto> get _availableCategories {
    final activeCatIds = {for (final i in _scopeItems) i.categoryId};
    if (widget.categories.isNotEmpty) {
      return widget.categories
          .where((c) => activeCatIds.contains(c.id))
          .toList();
    }
    return const [];
  }

  List<InvItemDto> get _filteredItems {
    final q = _query.trim().toLowerCase();
    return _scopeItems.where((item) {
      if (_selectedCategoryId != null &&
          item.categoryId != _selectedCategoryId) {
        return false;
      }
      if (q.isEmpty) return true;
      return item.displayName.toLowerCase().contains(q) ||
          item.itemName.toLowerCase().contains(q) ||
          item.itemDescription.toLowerCase().contains(q) ||
          item.skuCode.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppTheme.darkCard : Colors.white;
    final items = _filteredItems;
    final availableCats = _availableCategories;

    return Material(
      color: bg,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom + 12,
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
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  const Icon(
                    Icons.inventory_2_outlined,
                    size: 22,
                    color: AppTheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Select Material SKU',
                      style: context.text.titleMedium,
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: AppTheme.minTarget,
                      minHeight: AppTheme.minTarget,
                    ),
                    icon: const Icon(Icons.close_rounded, size: 22),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: AppSearchField(
                controller: _searchController,
                hintText: 'Search material name, size, or SKU...',
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          key: const ValueKey('sku_scope_ftth_chip'),
                          label: const Text('FTTH Materials'),
                          selected: !_includeOsp,
                          onSelected: (_) {
                            setState(() {
                              _includeOsp = false;
                              _selectedCategoryId = null;
                            });
                          },
                        ),
                        ChoiceChip(
                          key: const ValueKey('sku_scope_osp_chip'),
                          label: const Text('Include OSP'),
                          selected: _includeOsp,
                          onSelected: (_) {
                            setState(() {
                              _includeOsp = true;
                              _selectedCategoryId = null;
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (availableCats.isNotEmpty) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: const Text('All'),
                        selected: _selectedCategoryId == null,
                        onSelected: (_) =>
                            setState(() => _selectedCategoryId = null),
                      ),
                    ),
                    for (final cat in availableCats)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          label: Text(cat.name),
                          selected: _selectedCategoryId == cat.id,
                          onSelected: (_) => setState(() {
                            _selectedCategoryId =
                                _selectedCategoryId == cat.id ? null : cat.id;
                          }),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 6),
            const Divider(height: 1),
            if (items.isEmpty)
              Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
                child: Text(
                  _query.trim().isNotEmpty
                      ? 'No materials matching "${_query.trim()}"'
                      : 'No consumable materials synced yet.',
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall,
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, idx) {
                    final item = items[idx];
                    final isSelected = item.id == widget.selectedItemId;
                    final vanQty = widget.teamStockByItemId[item.id] ?? 0.0;
                    final hasStock = vanQty > 0;
                    final isNegative = vanQty < 0;

                    final badgeBg = isNegative
                        ? AppTheme.primarySubtleBgOf(context)
                        : (hasStock
                            ? (isDark
                                ? const Color(0xFF142E1D)
                                : AppTheme.successSubtle)
                            : AppTheme.warningSubtleBgOf(context));
                    final badgeInk = isNegative
                        ? AppTheme.dangerInkOf(context)
                        : (hasStock
                            ? AppTheme.successInkOf(context)
                            : AppTheme.warningInkOf(context));

                    return ListTile(
                      selected: isSelected,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 4,
                      ),
                      title: Text(
                        item.shortDisplayName,
                        style: context.text.titleSmall!.copyWith(
                          color: isSelected
                              ? AppTheme.brandInkOf(context)
                              : AppTheme.inkOf(context),
                        ),
                      ),
                      subtitle: Text(
                        [
                          if (item.categoryName?.isNotEmpty == true)
                            item.categoryName!,
                          'Unit: ${item.consumeUnit}',
                          if (item.hasDualUnit)
                            '1 ${item.stockUnit} = ${formatQuantityNumber(item.conversionSafe)} ${item.consumeUnit}',
                        ].join(' · '),
                        style: context.text.bodySmall,
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Van: ${formatQuantityNumber(vanQty)} ${item.consumeUnit}',
                          style: context.text.labelSmall!.copyWith(
                            color: badgeInk,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      onTap: () => Navigator.of(context).pop(item),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
