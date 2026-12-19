import 'package:flutter/material.dart';

import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../auth/signals/auth_signals.dart';
import '../../reports/widgets/signature_pad.dart';
import '../models/inventory_models.dart';
import '../signals/inventory_signals.dart';

class TransferReceiptSheet extends StatefulWidget {
  final TeamTransferFormDto transfer;
  final InventorySignals? signals;
  final AuthSignals? authSignals;

  const TransferReceiptSheet({
    super.key,
    required this.transfer,
    this.signals,
    this.authSignals,
  });

  static Future<bool?> show(
    BuildContext context, {
    required TeamTransferFormDto transfer,
    InventorySignals? signals,
    AuthSignals? authSignals,
  }) =>
      showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: AppTheme.cardOf(context),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => TransferReceiptSheet(
          transfer: transfer,
          signals: signals,
          authSignals: authSignals,
        ),
      );

  @override
  State<TransferReceiptSheet> createState() => _TransferReceiptSheetState();
}

class _TransferReceiptSheetState extends State<TransferReceiptSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _remarksController = TextEditingController();
  final SignatureController _sigController = SignatureController();
  bool _submitting = false;
  String? _errorText;

  InventorySignals get _signals => widget.signals ?? InventorySignals.instance;
  AuthSignals get _auth => widget.authSignals ?? AuthSignals.instance;

  @override
  void initState() {
    super.initState();
    final user = _auth.currentUser.value;
    final prefill = widget.transfer.receivedByName?.trim().isNotEmpty == true
        ? widget.transfer.receivedByName!.trim()
        : (user?.fullName.trim().isNotEmpty == true
            ? user!.fullName.trim()
            : (user?.email.trim() ?? ''));
    _nameController.text = prefill;
    _sigController.addListener(_onSigChanged);
  }

  void _onSigChanged() {
    if (_errorText != null && !_sigController.isEmpty) {
      setState(() => _errorText = null);
    }
  }

  @override
  void dispose() {
    _sigController.removeListener(_onSigChanged);
    _nameController.dispose();
    _remarksController.dispose();
    _sigController.dispose();
    super.dispose();
  }

  Future<void> _confirmReceipt() async {
    final repo = _signals.repository;
    if (repo == null) return;

    final receiverName = _nameController.text.trim();
    if (receiverName.isEmpty) {
      setState(() => _errorText = 'Enter your name before confirming receipt.');
      return;
    }
    if (_sigController.isEmpty) {
      setState(() => _errorText = 'Please draw your signature above.');
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    try {
      final sigDataUrl = await _sigController.toDataUrl(pixelRatio: 1.5);
      final userId = _auth.currentUser.value?.effectiveNumericUserId;
      await repo.acknowledgeTransferReceipt(
        transferUid: widget.transfer.id,
        receivedByName: receiverName,
        receivedByUserId: userId,
        receivedBySignatureDataUrl: sigDataUrl,
        receiptRemarks: _remarksController.text.trim(),
      );
      await _signals.refresh();
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${widget.transfer.referenceNo} signed & confirmed.'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = 'Failed to save receipt: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.transfer;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottomInset),
      child: SingleChildScrollView(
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
              children: [
                Icon(
                  Icons.assignment_outlined,
                  size: 24,
                  color: t.isPendingReceipt
                      ? AppTheme.warningInkOf(context)
                      : AppTheme.successInkOf(context),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Materials Transfer ${t.referenceNo}',
                        style: context.text.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (t.formattedTransferDate.isNotEmpty)
                            t.formattedTransferDate,
                          t.routeLabel,
                        ].join(' · '),
                        style: context.text.bodySmall,
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: t.isPendingReceipt
                        ? AppTheme.warningSubtleBgOf(context)
                        : AppTheme.successSubtle,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    t.isPendingReceipt ? 'Pending Sign-Off' : 'Received',
                    style: context.text.labelSmall!.copyWith(
                      color: t.isPendingReceipt
                          ? AppTheme.warningInkOf(context)
                          : AppTheme.successInkOf(context),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.cardOf(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.hairlineOf(context),
                  width: 0.5,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Released By: ${t.releasedByName.isNotEmpty ? t.releasedByName : 'Warehouse'}',
                    style: context.text.bodyMedium,
                  ),
                  if (t.remarks != null && t.remarks!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('Notes: ${t.remarks}', style: context.text.bodySmall),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Transferred Materials (${t.items.length})',
              style: context.text.titleSmall,
            ),
            const SizedBox(height: 6),
            for (final line in t.items)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.cardOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppTheme.hairlineOf(context),
                    width: 0.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            '#${line.lineNo} · ${line.itemDisplayName}',
                            style: context.text.titleSmall,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${formatQuantityNumber(line.actualIssuedQty)} ${line.uom}',
                          style: context.text.bodyMedium!.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppTheme.brandInkOf(context),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Requested: ${formatQuantityNumber(line.requestedQty)} ${line.uom}'
                      '${line.itemSkuCode.isNotEmpty ? ' · ${line.itemSkuCode}' : ''}',
                      style: context.text.bodySmall,
                    ),
                    if (line.serialNumbers.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'SN: ${line.serialNumbers.join(', ')}',
                        style: context.text.bodySmall!.copyWith(
                          color: AppTheme.infoInkOf(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (line.remarks != null && line.remarks!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(line.remarks!, style: context.text.bodySmall),
                    ],
                  ],
                ),
              ),
            if (t.isPendingReceipt) ...[
              const SizedBox(height: 8),
              Text('Receiver Name *', style: context.text.labelSmall),
              const SizedBox(height: 4),
              TextField(
                controller: _nameController,
                enabled: !_submitting,
                decoration: InputDecoration(
                  hintText: 'Full Name of Receiving Technician',
                  filled: true,
                  fillColor: AppTheme.cardOf(context),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Receipt Remarks (Optional)',
                style: context.text.labelSmall,
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _remarksController,
                enabled: !_submitting,
                decoration: InputDecoration(
                  hintText: 'Verified physical count on van load',
                  filled: true,
                  fillColor: AppTheme.cardOf(context),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Technician Signature *',
                    style: context.text.titleSmall,
                  ),
                  TextButton.icon(
                    onPressed:
                        _submitting ? null : () => _sigController.clear(),
                    icon: const Icon(Icons.clear_rounded, size: 20),
                    label: const Text('Clear'),
                  ),
                ],
              ),
              SignaturePad(
                controller: _sigController,
                height: 150,
                enabled: !_submitting,
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorText!,
                  style: context.text.bodySmall!.copyWith(
                    color: AppTheme.dangerInkOf(context),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _submitting ? null : _confirmReceipt,
                icon: const Icon(Icons.check_circle_outline_rounded, size: 22),
                label: Text(
                  _submitting ? 'Saving Receipt...' : 'Sign & Confirm Receipt',
                ),
              ),
            ] else ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.successSubtle,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.verified_rounded,
                          size: 20,
                          color: AppTheme.successInkOf(context),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Received by ${t.receivedByName ?? 'Technician'}',
                            style: context.text.titleSmall!.copyWith(
                              color: AppTheme.successInkOf(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (t.receivedAtUtc != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Signed at ${t.receivedAtUtc}',
                        style: context.text.bodySmall,
                      ),
                    ],
                    if (t.receiptRemarks != null &&
                        t.receiptRemarks!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Receipt Notes: ${t.receiptRemarks}',
                        style: context.text.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
