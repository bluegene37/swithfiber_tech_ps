import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';

/// Formats [timestamp] as a concise relative sync timestamp such as
/// `"Last synced just now"`, `"Last synced 4m ago"`, or `"Not yet synced"`.
String formatRelativeSyncTime(DateTime? timestamp, {DateTime? now}) {
  if (timestamp == null) return 'Not yet synced';
  final ref = (now ?? DateTime.now()).toUtc();
  final diff = ref.difference(timestamp.toUtc());
  if (diff.isNegative || diff.inSeconds < 60) {
    return 'Last synced just now';
  }
  if (diff.inMinutes < 60) {
    return 'Last synced ${diff.inMinutes}m ago';
  }
  if (diff.inHours < 24) {
    return 'Last synced ${diff.inHours}h ago';
  }
  return 'Last synced ${diff.inDays}d ago';
}

/// Bottom sheet showing queued PowerSync CRUD mutations, pending photo
/// attachments, last sync recency, and a manual "Sync Now" trigger.
class PendingSyncQueueSheet extends StatefulWidget {
  final int crudCount;
  final int attachmentsCount;
  final DateTime? lastSyncedAt;
  final bool isOnline;
  final Future<void> Function()? onSyncNow;

  const PendingSyncQueueSheet({
    super.key,
    required this.crudCount,
    required this.attachmentsCount,
    this.lastSyncedAt,
    this.isOnline = true,
    this.onSyncNow,
  });

  static Future<void> show(
    BuildContext context, {
    required int crudCount,
    required int attachmentsCount,
    DateTime? lastSyncedAt,
    bool isOnline = true,
    Future<void> Function()? onSyncNow,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppTheme.darkCard : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => PendingSyncQueueSheet(
        crudCount: crudCount,
        attachmentsCount: attachmentsCount,
        lastSyncedAt: lastSyncedAt,
        isOnline: isOnline,
        onSyncNow: onSyncNow,
      ),
    );
  }

  @override
  State<PendingSyncQueueSheet> createState() => _PendingSyncQueueSheetState();
}

class _PendingSyncQueueSheetState extends State<PendingSyncQueueSheet> {
  bool _syncing = false;

  Future<void> _handleSyncNow() async {
    if (_syncing || widget.onSyncNow == null) return;
    setState(() => _syncing = true);
    try {
      await widget.onSyncNow!();
      if (mounted) {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.crudCount + widget.attachmentsCount;
    final recency = formatRelativeSyncTime(widget.lastSyncedAt);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    CupertinoIcons.cloud_upload,
                    size: 24,
                    color: AppTheme.infoInkOf(context),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Pending Sync Queue',
                      style: context.text.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      CupertinoIcons.xmark,
                      size: 24,
                      color: AppTheme.inkOf(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                recency,
                key: const ValueKey('pending_sync_last_synced_label'),
                style: context.text.bodySmall!.copyWith(
                  color: AppTheme.secondaryInkOf(context),
                ),
              ),
              const SizedBox(height: 14),
              if (!widget.isOnline) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: AppTheme.warningSubtleBgOf(context),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppTheme.warningSubtleBorderOf(context),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.cloud_off_rounded,
                        size: 20,
                        color: AppTheme.warningInkOf(context),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Offline — changes saved locally and will upload when online.',
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.warningInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.fillOf(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.hairlineOf(context)),
                ),
                child: Column(
                  children: [
                    _QueueCountRow(
                      rowKey: const ValueKey('pending_sync_crud_count'),
                      icon: CupertinoIcons.doc_text,
                      label: 'Queued record changes',
                      count: widget.crudCount,
                    ),
                    const Divider(height: 18),
                    _QueueCountRow(
                      rowKey: const ValueKey('pending_sync_attachments_count'),
                      icon: CupertinoIcons.photo,
                      label: 'Pending photo attachments',
                      count: widget.attachmentsCount,
                    ),
                    const Divider(height: 18),
                    _QueueCountRow(
                      rowKey: const ValueKey('pending_sync_total_count'),
                      icon: CupertinoIcons.layers_alt,
                      label: 'Total queued items',
                      count: total,
                      emphasize: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                key: const ValueKey('pending_sync_now_button'),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                ),
                onPressed: (_syncing || widget.onSyncNow == null)
                    ? null
                    : _handleSyncNow,
                icon: _syncing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.sync_rounded, size: 20),
                label: Text(_syncing ? 'Syncing…' : 'Sync Now'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QueueCountRow extends StatelessWidget {
  final Key rowKey;
  final IconData icon;
  final String label;
  final int count;
  final bool emphasize;

  const _QueueCountRow({
    required this.rowKey,
    required this.icon,
    required this.label,
    required this.count,
    this.emphasize = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      key: rowKey,
      children: [
        Icon(icon, size: 20, color: AppTheme.secondaryInkOf(context)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style:
                emphasize ? context.text.titleSmall : context.text.bodyMedium,
          ),
        ),
        Text(
          '$count',
          style: context.text.titleSmall!.copyWith(
            color: count > 0
                ? AppTheme.infoInkOf(context)
                : AppTheme.secondaryInkOf(context),
          ),
        ),
      ],
    );
  }
}
