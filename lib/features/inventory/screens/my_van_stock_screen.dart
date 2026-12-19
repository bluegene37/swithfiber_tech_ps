import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_search_field.dart';
import '../models/inventory_models.dart';
import '../signals/inventory_signals.dart';
import '../widgets/transfer_receipt_sheet.dart';

class MyVanStockScreen extends StatefulWidget {
  final InventorySignals? signals;
  final int initialSegment;

  const MyVanStockScreen({
    super.key,
    this.signals,
    this.initialSegment = 0,
  });

  @override
  State<MyVanStockScreen> createState() => _MyVanStockScreenState();
}

class _MyVanStockScreenState extends State<MyVanStockScreen> {
  final TextEditingController _searchController = TextEditingController();
  late int _segment = widget.initialSegment.clamp(0, 3);
  String _query = '';

  InventorySignals get _signals => widget.signals ?? InventorySignals.instance;

  @override
  void initState() {
    super.initState();
    _signals.refresh();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final q = _query.trim().toLowerCase();

    return Scaffold(
      appBar: AppBar(
        title: const Text('My Team Van Stock & Tools'),
        actions: [
          IconButton(
            tooltip: 'Refresh inventory',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _signals.refresh(),
          ),
        ],
      ),
      body: SignalBuilder(
        builder: (context) {
          final stockList = _signals.teamStock.value.where((b) {
            if (q.isEmpty) return true;
            return b.resolvedName.toLowerCase().contains(q) ||
                (b.skuCode?.toLowerCase().contains(q) ?? false) ||
                (b.categoryName?.toLowerCase().contains(q) ?? false);
          }).toList();

          final modems = _signals.serializedUnits.value.where((u) {
            if (q.isEmpty) return true;
            return u.serialNumber.toLowerCase().contains(q) ||
                u.resolvedModelName.toLowerCase().contains(q) ||
                (u.accountNo?.toLowerCase().contains(q) ?? false) ||
                u.status.toLowerCase().contains(q);
          }).toList();

          final borrowed = _signals.borrowedLogs.value.where((b) {
            if (q.isEmpty) return true;
            return b.resolvedItemName.toLowerCase().contains(q) ||
                (b.assetTagOrSerial?.toLowerCase().contains(q) ?? false) ||
                b.status.toLowerCase().contains(q);
          }).toList();

          final transfers = _signals.transferForms.value.where((t) {
            if (q.isEmpty) return true;
            return t.referenceNo.toLowerCase().contains(q) ||
                t.routeLabel.toLowerCase().contains(q) ||
                t.releasedByName.toLowerCase().contains(q) ||
                t.status.toLowerCase().contains(q) ||
                t.items.any(
                  (li) => li.itemDisplayName.toLowerCase().contains(q),
                );
          }).toList();

          final pendingMtfCount = _signals.pendingTransferCount.value;
          final firstPendingMtf = _signals.transferForms.value
              .where((t) => t.isPendingReceipt)
              .firstOrNull;

          return RefreshIndicator(
            onRefresh: () => _signals.refresh(),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                if (pendingMtfCount > 0 && firstPendingMtf != null) ...[
                  _PendingMtfBanner(
                    pendingCount: pendingMtfCount,
                    firstRef: firstPendingMtf.referenceNo,
                    onTap: () => TransferReceiptSheet.show(
                      context,
                      transfer: firstPendingMtf,
                      signals: _signals,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                _SummaryRow(
                  stockCount: _signals.teamStock.value.length,
                  lowOrNegCount: _signals.lowOrNegativeCount.value,
                  modemCount: _signals.issuedModemCount.value,
                  borrowedCount: _signals.activeBorrowedCount.value,
                ),
                const SizedBox(height: 12),
                // Gene - Dec, 19, 2026: allow segment tabs to scroll horizontally on 320px screens or 200% text scale
                LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints:
                          BoxConstraints(minWidth: constraints.maxWidth),
                      child: CupertinoSlidingSegmentedControl<int>(
                        groupValue: _segment,
                        backgroundColor:
                            isDark ? AppTheme.darkCard : AppTheme.fillLight,
                        thumbColor:
                            isDark ? AppTheme.darkCardElevated : Colors.white,
                        children: {
                          0: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 8,
                            ),
                            child: Text(
                              'Stock (${stockList.length})',
                              textAlign: TextAlign.center,
                              style: context.text.bodySmall!.copyWith(
                                color: _segment == 0
                                    ? AppTheme.inkOf(context)
                                    : AppTheme.secondaryInkOf(context),
                                fontWeight: _segment == 0
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          1: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 8,
                            ),
                            child: Text(
                              'Modems (${modems.length})',
                              textAlign: TextAlign.center,
                              style: context.text.bodySmall!.copyWith(
                                color: _segment == 1
                                    ? AppTheme.inkOf(context)
                                    : AppTheme.secondaryInkOf(context),
                                fontWeight: _segment == 1
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          2: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 8,
                            ),
                            child: Text(
                              'Tools (${borrowed.length})',
                              textAlign: TextAlign.center,
                              style: context.text.bodySmall!.copyWith(
                                color: _segment == 2
                                    ? AppTheme.inkOf(context)
                                    : AppTheme.secondaryInkOf(context),
                                fontWeight: _segment == 2
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          3: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 8,
                            ),
                            child: Text(
                              'MTF (${transfers.length})',
                              textAlign: TextAlign.center,
                              style: context.text.bodySmall!.copyWith(
                                color: _segment == 3
                                    ? AppTheme.inkOf(context)
                                    : AppTheme.secondaryInkOf(context),
                                fontWeight: _segment == 3
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        },
                        onValueChanged: (v) {
                          if (v != null) setState(() => _segment = v);
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                AppSearchField(
                  controller: _searchController,
                  hintText: _segment == 0
                      ? 'Search consumables or category...'
                      : _segment == 1
                          ? 'Search modem serial, model, or account...'
                          : _segment == 2
                              ? 'Search borrowed tool or asset tag...'
                              : 'Search MTF #, item, route, or status...',
                  onChanged: (v) => setState(() => _query = v),
                ),
                const SizedBox(height: 12),
                if (_segment == 0)
                  ..._buildStockList(context, stockList)
                else if (_segment == 1)
                  ..._buildModemList(context, modems)
                else if (_segment == 2)
                  ..._buildBorrowedList(context, borrowed)
                else
                  ..._buildTransferList(context, transfers),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _buildStockList(
    BuildContext context,
    List<TeamStockBalanceDto> items,
  ) {
    if (items.isEmpty) {
      return [
        _EmptyInventoryCard(
          icon: Icons.inventory_2_outlined,
          title: 'No Van Stock Items',
          subtitle: _query.trim().isEmpty
              ? 'Materials issued from Main Warehouse to your team van appear here.'
              : 'No van stock items match "${_query.trim()}".',
        ),
      ];
    }

    return [
      for (final b in items)
        _InventoryCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(b.resolvedName, style: context.text.titleSmall),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (b.categoryName?.isNotEmpty == true) b.categoryName!,
                        if (b.skuCode?.isNotEmpty == true) b.skuCode!,
                        if (b.reorderLevelBase > 0)
                          'Alert <= ${formatQuantityNumber(b.reorderLevelBase)} ${b.consumeUnit}',
                      ].join(' · '),
                      style: context.text.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      b.formattedOnHand,
                      style: context.text.bodyLarge!.copyWith(
                        fontWeight: FontWeight.w600,
                        color: b.isNegative
                            ? AppTheme.dangerInkOf(context)
                            : (b.isLowStock
                                ? AppTheme.warningInkOf(context)
                                : AppTheme.inkOf(context)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _StatusTag(
                label: b.isNegative
                    ? 'Variance'
                    : (b.isLowStock ? 'Low Stock' : 'In Stock'),
                tone: b.isNegative
                    ? _TagTone.danger
                    : (b.isLowStock ? _TagTone.warning : _TagTone.success),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _buildModemList(
    BuildContext context,
    List<TeamSerializedUnitDto> modems,
  ) {
    if (modems.isEmpty) {
      return [
        _EmptyInventoryCard(
          icon: Icons.router_outlined,
          title: 'No Assigned Modems',
          subtitle: _query.trim().isEmpty
              ? 'Serialized ONT/Modem units issued to your team or pulled out in transit appear here.'
              : 'No modems match "${_query.trim()}".',
        ),
      ];
    }

    return [
      for (final unit in modems)
        _InventoryCard(
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: unit.serialNumber));
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Copied serial ${unit.serialNumber}'),
                behavior: SnackBarBehavior.floating,
                duration: const Duration(seconds: 2),
              ),
            );
          },
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(unit.resolvedModelName,
                        style: context.text.titleSmall),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          unit.serialNumber,
                          style: context.text.bodyLarge!.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          Icons.copy_rounded,
                          size: 20,
                          color: AppTheme.secondaryInkOf(context),
                        ),
                      ],
                    ),
                    if (unit.macAddress != null || unit.accountNo != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (unit.macAddress != null) 'MAC ${unit.macAddress}',
                          if (unit.accountNo != null) 'Acct ${unit.accountNo}',
                        ].join(' · '),
                        style: context.text.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _StatusTag(
                label: unit.isPulledOutInTransit ? 'Pulled Out' : 'Issued',
                tone: unit.isPulledOutInTransit
                    ? _TagTone.warning
                    : _TagTone.info,
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _buildBorrowedList(
    BuildContext context,
    List<TeamBorrowedLogDto> borrowed,
  ) {
    if (borrowed.isEmpty) {
      return [
        _EmptyInventoryCard(
          icon: Icons.build_circle_outlined,
          title: 'No Borrowed Tools',
          subtitle: _query.trim().isEmpty
              ? 'Ladders, fusion splicers, OTDRs, and tools checked out to you or your team appear here.'
              : 'No borrowed tools match "${_query.trim()}".',
        ),
      ];
    }

    return [
      for (final log in borrowed)
        _InventoryCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(log.resolvedItemName, style: context.text.titleSmall),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (log.assetTagOrSerial != null)
                          'Tag: ${log.assetTagOrSerial}',
                        'Remaining: ${log.remainingQuantity}/${log.quantity} ${log.consumeUnit}',
                        if (log.expectedReturnDate != null)
                          'Due: ${log.expectedReturnDate!.split('T').first}',
                      ].join(' · '),
                      style: context.text.bodySmall,
                    ),
                    if (log.remarks != null && log.remarks!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(log.remarks!, style: context.text.bodySmall),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _StatusTag(
                label: log.isOverdue
                    ? 'Overdue'
                    : (log.status == 'PARTIAL_RETURN'
                        ? 'Partial Return'
                        : 'Borrowed'),
                tone: log.isOverdue ? _TagTone.danger : _TagTone.warning,
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _buildTransferList(
    BuildContext context,
    List<TeamTransferFormDto> transfers,
  ) {
    if (transfers.isEmpty) {
      return [
        _EmptyInventoryCard(
          icon: Icons.assignment_outlined,
          title: 'No Transfer Forms (MTF)',
          subtitle: _query.trim().isEmpty
              ? 'Materials Transfer Forms issued from Main Warehouse to your team appear here for receipt sign-off.'
              : 'No MTF records match "${_query.trim()}".',
        ),
      ];
    }

    return [
      for (final form in transfers)
        _InventoryCard(
          onTap: () => TransferReceiptSheet.show(
            context,
            transfer: form,
            signals: _signals,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(form.referenceNo, style: context.text.titleSmall),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (form.formattedTransferDate.isNotEmpty)
                          form.formattedTransferDate,
                        form.routeLabel,
                      ].join(' · '),
                      style: context.text.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${form.items.length} item${form.items.length == 1 ? '' : 's'}'
                      '${form.releasedByName.isNotEmpty ? ' · Released by ${form.releasedByName}' : ''}',
                      style: context.text.bodyMedium,
                    ),
                    if (form.isReceived &&
                        form.receivedByName != null &&
                        form.receivedByName!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Signed by ${form.receivedByName}',
                        style: context.text.bodySmall!.copyWith(
                          color: AppTheme.successInkOf(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _StatusTag(
                label: form.isPendingReceipt ? 'Sign Off' : 'Received',
                tone:
                    form.isPendingReceipt ? _TagTone.warning : _TagTone.success,
              ),
            ],
          ),
        ),
    ];
  }
}

class _PendingMtfBanner extends StatelessWidget {
  final int pendingCount;
  final String firstRef;
  final VoidCallback onTap;

  const _PendingMtfBanner({
    required this.pendingCount,
    required this.firstRef,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.warningSubtleBgOf(context),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.draw_rounded,
                size: 24,
                color: AppTheme.warningInkOf(context),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$pendingCount Pending MTF Receipt Sign-Off',
                      style: context.text.titleSmall!.copyWith(
                        color: AppTheme.warningInkOf(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tap to review & sign $firstRef',
                      style: context.text.bodySmall,
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 24,
                color: AppTheme.warningInkOf(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final int stockCount;
  final int lowOrNegCount;
  final int modemCount;
  final int borrowedCount;

  const _SummaryRow({
    required this.stockCount,
    required this.lowOrNegCount,
    required this.modemCount,
    required this.borrowedCount,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _MetricTile(
            label: 'Van SKUs',
            value: '$stockCount',
            subLabel: lowOrNegCount > 0 ? '$lowOrNegCount alert' : 'Healthy',
            highlightDanger: lowOrNegCount > 0,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MetricTile(
            label: 'Modems',
            value: '$modemCount',
            subLabel: 'Ready in van',
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _MetricTile(
            label: 'Borrowed',
            value: '$borrowedCount',
            subLabel: 'Checked out',
          ),
        ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  final String label;
  final String value;
  final String subLabel;
  final bool highlightDanger;

  const _MetricTile({
    required this.label,
    required this.value,
    required this.subLabel,
    this.highlightDanger = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.cardOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.hairlineOf(context), width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.text.labelSmall),
          const SizedBox(height: 2),
          Text(
            value,
            style: context.text.titleLarge!.copyWith(
              color: highlightDanger
                  ? AppTheme.dangerInkOf(context)
                  : AppTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: 2),
          Text(subLabel, style: context.text.bodySmall),
        ],
      ),
    );
  }
}

class _InventoryCard extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _InventoryCard({required this.child, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppTheme.cardOf(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.hairlineOf(context), width: 0.5),
      ),
      child: onTap == null
          ? Padding(padding: const EdgeInsets.all(14), child: child)
          : Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(14),
                child: Padding(padding: const EdgeInsets.all(14), child: child),
              ),
            ),
    );
  }
}

class _EmptyInventoryCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _EmptyInventoryCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
      decoration: BoxDecoration(
        color: AppTheme.cardOf(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.hairlineOf(context), width: 0.5),
      ),
      child: Column(
        children: [
          Icon(icon, size: 36, color: AppTheme.secondaryInkOf(context)),
          const SizedBox(height: 10),
          Text(title, style: context.text.titleSmall),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: context.text.bodySmall,
          ),
        ],
      ),
    );
  }
}

enum _TagTone { success, warning, danger, info }

class _StatusTag extends StatelessWidget {
  final String label;
  final _TagTone tone;

  const _StatusTag({required this.label, required this.tone});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final (bg, ink) = switch (tone) {
      _TagTone.success => (
          isDark ? const Color(0xFF142E1D) : AppTheme.successSubtle,
          AppTheme.successInkOf(context),
        ),
      _TagTone.warning => (
          AppTheme.warningSubtleBgOf(context),
          AppTheme.warningInkOf(context),
        ),
      _TagTone.danger => (
          AppTheme.primarySubtleBgOf(context),
          AppTheme.dangerInkOf(context),
        ),
      _TagTone.info => (
          isDark ? const Color(0xFF142038) : AppTheme.infoSubtle,
          AppTheme.infoInkOf(context),
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: context.text.labelSmall!.copyWith(
          color: ink,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
