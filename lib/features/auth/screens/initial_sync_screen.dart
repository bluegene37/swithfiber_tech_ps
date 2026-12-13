// Gene - Dec, 6, 2026: post-login and post-switch sync gate that waits for PowerSync first sync with live progress
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:powersync/powersync.dart' show SyncStatus;
import 'package:signals_flutter/signals_flutter.dart';

import '../../../core/sync/lookups_sync_service.dart';
import '../../../core/sync/powersync_service.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/loading_states.dart';
import '../../jobs/signals/jobs_signals.dart';
import '../../lcp_nap/signals/lcp_nap_signals.dart';
import '../../service_orders/signals/service_orders_signals.dart';
import '../signals/auth_signals.dart';

/// Full-screen download gate shown right after signing in or switching accounts
/// in replicated PowerSync mode until the first checkpoint finishes syncing.
class InitialSyncScreen extends StatefulWidget {
  final AuthSignals authSignals;
  final JobsSignals jobsSignals;
  final LcpNapSignals lcpNapSignals;
  final ServiceOrdersSignals? serviceOrdersSignals;
  final LookupsSyncService? lookupsSyncService;
  final PowerSyncService? powerSync;
  final VoidCallback onSyncComplete;
  final VoidCallback onContinueInBackground;
  final Duration softTimeout;
  final Duration lookupsGraceTimeout;

  const InitialSyncScreen({
    super.key,
    required this.authSignals,
    required this.jobsSignals,
    required this.lcpNapSignals,
    this.serviceOrdersSignals,
    this.lookupsSyncService,
    this.powerSync,
    required this.onSyncComplete,
    required this.onContinueInBackground,
    this.softTimeout = const Duration(seconds: 20),
    this.lookupsGraceTimeout = const Duration(milliseconds: 1500),
  });

  @override
  State<InitialSyncScreen> createState() => _InitialSyncScreenState();
}

class _InitialSyncScreenState extends State<InitialSyncScreen> {
  late final PowerSyncService _powerSync;
  StreamSubscription<SyncStatus>? _statusSub;
  Timer? _softTimeoutTimer;
  void Function()? _disposeUserEffect;
  Future<bool>? _lookupsFuture;

  SyncStatus? _status;
  bool _timedOut = false;
  bool _retrying = false;
  bool _completed = false;
  bool _signingOut = false;

  @override
  void initState() {
    super.initState();
    _powerSync = widget.powerSync ?? PowerSyncService.instance;
    _status = _powerSync.currentStatus;

    // Scope job and repair signals to the new user immediately so initial synced
    // rows never fire phantom dispatch alerts.
    _disposeUserEffect = effect(() {
      final email = widget.authSignals.currentUser.value?.email.trim();
      widget.jobsSignals.setTechnicianEmail(email);
      widget.serviceOrdersSignals?.setTechnicianEmail(email);
    });

    widget.jobsSignals.loadPhase.value = DataLoadPhase.downloading;
    widget.lcpNapSignals.loadPhase.value = DataLoadPhase.downloading;

    /*
    if (_status?.hasSynced == true) {
    */
    // Gene - Dec, 6, 2026: wait until all subscribed assigned JO/SO streams finish their first sync
    if (_powerSync.isStatusSynced(_status)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _finishSync();
      });
      return;
    }

    _statusSub = _powerSync.statusStream?.listen(_onStatus);
    _armSoftTimeout();
    _kickOffInitialSync();
  }

  void _armSoftTimeout() {
    _softTimeoutTimer?.cancel();
    _softTimeoutTimer = Timer(widget.softTimeout, () {
      if (!mounted || _completed) return;
      setState(() => _timedOut = true);
    });
  }

  void _kickOffInitialSync() {
    unawaited(_powerSync.connectIfConfigured());
    final lookups = widget.lookupsSyncService;
    if (lookups != null) {
      _lookupsFuture = lookups.sync().catchError((_) => false);
    }
    /*
    unawaited(widget.authSignals.refreshProfile());
    */
    // Gene - Dec, 6, 2026: only fetch profile before sync if login omitted the technician email
    if (widget.authSignals.currentUser.value?.email.trim().isEmpty ?? true) {
      unawaited(widget.authSignals.refreshProfile());
    }
  }

  void _onStatus(SyncStatus status) {
    if (!mounted || _completed) return;
    setState(() => _status = status);
    /*
    if (status.hasSynced == true) {
    */
    // Gene - Dec, 6, 2026: keep InitialSyncScreen open until both active and rescheduled/history streams finish syncing
    if (_powerSync.isStatusSynced(status)) {
      _softTimeoutTimer?.cancel();
      unawaited(_finishSync());
    }
  }

  Future<void> _finishSync() async {
    if (_completed) return;
    _completed = true;
    _softTimeoutTimer?.cancel();

    final lookups = _lookupsFuture;
    if (lookups != null) {
      try {
        await lookups.timeout(widget.lookupsGraceTimeout);
      } catch (_) {
        // Catalogs stay usable from cache if slow or offline.
      }
    }

    _resetDownloadingPhases();
    if (mounted) {
      widget.onSyncComplete();
    }
  }

  void _resetDownloadingPhases() {
    if (widget.jobsSignals.loadPhase.value == DataLoadPhase.downloading) {
      widget.jobsSignals.loadPhase.value = DataLoadPhase.ready;
    }
    if (widget.lcpNapSignals.loadPhase.value == DataLoadPhase.downloading) {
      widget.lcpNapSignals.loadPhase.value = DataLoadPhase.ready;
    }
  }

  Future<void> _handleRetry() async {
    if (_retrying || _completed) return;
    setState(() {
      _retrying = true;
      _timedOut = false;
    });
    _armSoftTimeout();
    try {
      await _powerSync.reconnect();
      final lookups = widget.lookupsSyncService;
      if (lookups != null) {
        _lookupsFuture = lookups.sync().catchError((_) => false);
      }
      if (_powerSync.hasSynced) {
        await _finishSync();
        return;
      }
    } finally {
      if (mounted && !_completed) {
        setState(() => _retrying = false);
      }
    }
  }

  void _handleContinueInBackground() {
    if (_completed) return;
    _completed = true;
    _softTimeoutTimer?.cancel();
    _resetDownloadingPhases();
    widget.onContinueInBackground();
  }

  Future<void> _handleSignOut() async {
    if (_signingOut) return;
    /*
    // Gene - Dec, 13, 2026: block sign out on InitialSyncScreen if offline queue or attachments are not empty
    final pending =
        _powerSync.isInitialized ? await _powerSync.countPendingUploads() : 0;
    if (pending > 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cannot sign out while $pending offline item(s) are waiting to sync.',
            ),
            backgroundColor: AppTheme.warning,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    */
    // Gene - Dec, 13, 2026: let AuthSignals.logout enforce the single-step pending-upload guard before cancelling sync timers
    setState(() => _signingOut = true);
    try {
      final signedOut = await widget.authSignals.logout();
      if (!signedOut) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                widget.authSignals.authError.value ??
                    'Cannot sign out while offline data is waiting to sync.',
              ),
              backgroundColor: AppTheme.warning,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }
      _softTimeoutTimer?.cancel();
      _resetDownloadingPhases();
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  String _formatSyncError(Object error) {
    final msg = error.toString().toLowerCase();
    if (msg.contains('401') ||
        msg.contains('credentials') ||
        msg.contains('authorization') ||
        msg.contains('unauthorized') ||
        msg.contains('not logged in')) {
      return 'Sign-in session rejected by sync server. Sign out and sign in again.';
    }
    if (msg.contains('timeout') || msg.contains('timed out')) {
      return 'Sync server timed out. Check your signal and retry.';
    }
    // Gene - Dec, 13, 2026: show clear retry message for transient 502/503/504 gateway errors
    if (msg.contains('502') ||
        msg.contains('503') ||
        msg.contains('504') ||
        msg.contains('bad gateway') ||
        msg.contains('service unavailable')) {
      return 'Sync server is temporarily unavailable. Retry in a moment.';
    }
    if (msg.contains('handshake') ||
        msg.contains('tls') ||
        msg.contains('certificate')) {
      return 'Secure connection to sync server failed.';
    }
    if (msg.contains('socketexception') ||
        msg.contains('clientexception') ||
        msg.contains('failed host lookup') ||
        msg.contains('connection refused') ||
        msg.contains('network is unreachable')) {
      return 'Cannot reach sync server. Check your internet connection.';
    }
    return 'Sync hit an error. Retry or continue while it finishes in the background.';
  }

  String _statusSubtitle(SyncStatus? status) {
    /*
    if (status?.hasSynced == true) {
    */
    // Gene - Dec, 6, 2026: show finalizing copy only after all subscribed assigned streams have synced
    if (_powerSync.isStatusSynced(status)) {
      return 'Finalizing offline catalogs...';
    }
    final progress = status?.downloadProgress;
    if (status?.downloading == true &&
        progress != null &&
        progress.totalOperations > 0) {
      if (progress.downloadedFraction >= 0.999) {
        return 'Applying downloaded records...';
      }
      return 'Downloading jobs, repairs and plant records...';
    }
    if (status?.downloading == true) {
      return 'Downloading jobs, repairs and plant records...';
    }
    if (status?.connected == true) {
      return 'Preparing account snapshot...';
    }
    return 'Connecting to sync server...';
  }

  @override
  void dispose() {
    _softTimeoutTimer?.cancel();
    _statusSub?.cancel();
    _disposeUserEffect?.call();
    if (!_completed) {
      _resetDownloadingPhases();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final user = widget.authSignals.currentUser.value;
        final needsReauth = widget.authSignals.reauthRequired.value;
        final status = _status;
        final progress = status?.downloadProgress;
        final hasDeterminate = status?.downloading == true &&
            progress != null &&
            progress.totalOperations > 0;
        final fraction = hasDeterminate
            ? progress.downloadedFraction.clamp(0.0, 1.0)
            : null;
        final percentText =
            fraction != null ? '${(fraction * 100).round()}%' : null;
        final downloadError = status?.downloadError;
        final showRecovery =
            downloadError != null || _timedOut || needsReauth;

        final displayName = user == null
            ? ''
            : '${user.fname} ${user.lname}'.trim().isNotEmpty
                ? '${user.fname} ${user.lname}'.trim()
                : user.username;
        final accountEmail = user?.email.trim() ?? '';

        return Scaffold(
          key: const ValueKey('initial_sync_screen'),
          backgroundColor: AppTheme.pageOf(context),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: AppTheme.cardOf(context),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppTheme.hairlineOf(context),
                            width: 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ACCOUNT SYNC',
                              style: context.text.labelMedium!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Downloading your data',
                              style: context.text.headlineMedium,
                            ),
                            if (displayName.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                displayName,
                                style: context.text.titleSmall,
                              ),
                            ],
                            if (accountEmail.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                accountEmail,
                                style: context.text.bodyLarge!.copyWith(
                                  color: AppTheme.secondaryInkOf(context),
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            Divider(
                              height: 1,
                              color: AppTheme.hairlineOf(context),
                            ),
                            const SizedBox(height: 16),
                            if (percentText != null) ...[
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      percentText,
                                      key: const ValueKey(
                                        'initial_sync_percent',
                                      ),
                                      style: context.text.headlineSmall,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      '${progress!.downloadedOperations} / ${progress.totalOperations} records',
                                      key: const ValueKey(
                                        'initial_sync_ops_count',
                                      ),
                                      style: context.text.bodySmall!.copyWith(
                                        color: AppTheme.secondaryInkOf(context),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                            ],
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                key: const ValueKey('initial_sync_progress'),
                                value: fraction,
                                minHeight: 6,
                                backgroundColor: AppTheme.fillOf(context),
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  AppTheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _statusSubtitle(status),
                              key: const ValueKey('initial_sync_status_text'),
                              style: context.text.bodyMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Jobs · Repairs · Plant records · Offline catalogs',
                              style: context.text.bodySmall!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                            ),
                            if (showRecovery) ...[
                              const SizedBox(height: 16),
                              _buildNoticeBox(
                                context,
                                isError: downloadError != null || needsReauth,
                                message: needsReauth
                                    ? (widget.authSignals.reauthReason.value ??
                                        'Your sync session expired. Sign out and sign in again.')
                                    : downloadError != null
                                        ? _formatSyncError(downloadError)
                                        : 'Taking longer than usual. You can keep waiting, retry, or continue while sync finishes in the background.',
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (showRecovery) ...[
                        const SizedBox(height: 16),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 56),
                          child: FilledButton.icon(
                            key: const ValueKey('initial_sync_retry_button'),
                            onPressed: _retrying ? null : _handleRetry,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.primary,
                              foregroundColor: Colors.white,
                              minimumSize: const Size.fromHeight(56),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: _retrying
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 20),
                            label: Text(
                              _retrying ? 'Retrying...' : 'Retry download',
                              style: context.text.titleSmall!.copyWith(
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: OutlinedButton(
                            key: const ValueKey('initial_sync_continue_button'),
                            onPressed: _handleContinueInBackground,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: Text(
                              'Continue in background',
                              style: context.text.titleSmall,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Center(
                        child: TextButton.icon(
                          key: const ValueKey('initial_sync_sign_out_button'),
                          onPressed: _signingOut ? null : _handleSignOut,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          icon: Icon(
                            CupertinoIcons.square_arrow_left,
                            size: 18,
                            color: AppTheme.secondaryInkOf(context),
                          ),
                          label: Text(
                            _signingOut ? 'Signing out...' : 'Sign out',
                            style: context.text.bodyMedium!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildNoticeBox(
    BuildContext context, {
    required bool isError,
    required String message,
  }) {
    final railColor = isError ? AppTheme.danger : AppTheme.warning;
    final inkColor =
        isError ? AppTheme.dangerInkOf(context) : AppTheme.warningInkOf(context);
    return Container(
      key: const ValueKey('initial_sync_notice_box'),
      decoration: BoxDecoration(
        color: AppTheme.fillOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.hairlineOf(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: railColor),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  message,
                  style: context.text.bodySmall!.copyWith(color: inkColor),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
