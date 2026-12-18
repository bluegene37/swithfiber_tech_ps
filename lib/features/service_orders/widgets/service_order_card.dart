import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
// Gene - Nov, 29, 2026: Added services.dart for Copy contact clipboard parity with Job Orders.
import 'package:flutter/services.dart';
// Gene - Nov, 20, 2026: Added signals_flutter import for reactive unread NEW tag display on ServiceOrderCard.
import 'package:signals_flutter/signals_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/services/location_service.dart';
import '../../../core/services/map_navigation_service.dart';
// Gene - Dec, 18, 2026: resolve Application Front of House fallback for expanded SO cards
import '../../../core/services/application_photo_service.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
// Gene - Dec, 14, 2026: import confirm dialog for Failed confirmation on SO card
import '../../../core/widgets/adaptive_dialogs.dart';
import '../../../core/widgets/order_reference_photos_strip.dart';
import '../../../core/widgets/status_rail_row.dart';
// Gene - Nov, 25, 2026: Added WorkTimingBar for Service Order Start/Finish lifecycle buttons on list cards.
import '../../../core/database/models/work_clock_session.dart';
import '../../../core/widgets/work_timing_bar.dart';
import '../../work_clocks/widgets/order_clock_history_sheet.dart';
// Gene - Dec, 15, 2026: import AuthSignals to prefill Who Visited on status sheet
import '../../auth/signals/auth_signals.dart';
import '../../jobs/models/job_order_images_model.dart';
import '../../jobs/models/job_order_model.dart';
import '../../jobs/signals/jobs_signals.dart';
import '../../lcp_nap/signals/lcp_nap_signals.dart';
// Gene - Dec, 13, 2026: import team assignment badge and TeamsSignals for SO card header badges
import '../../teams/models/team_models.dart';
import '../../teams/signals/teams_signals.dart';
import '../../teams/widgets/assignment_widgets.dart';
import '../models/service_order_images_model.dart';
import '../models/service_order_model.dart';
import '../screens/service_order_detail_screen.dart';
import '../signals/service_orders_signals.dart';
// Gene - Dec, 14, 2026: import ServiceOrderStatusChangeSheet for started card buttons
import 'service_order_status_change_sheet.dart';

/// Inset Grouped iOS card displaying a Service Order (repair, pullout, trouble ticket).
/*
class ServiceOrderCard extends StatelessWidget {
  final ServiceOrderDto order;
  final ServiceOrdersSignals signals;
  // Gene - Nov, 23, 2026: Optional plant & jobs signals forwarded to ServiceOrderDetailScreen for NAP pole deep link.
  final LcpNapSignals? lcpNapSignals;
  final JobsSignals? jobsSignals;

  const ServiceOrderCard({
    super.key,
    required this.order,
    required this.signals,
    this.lcpNapSignals,
    this.jobsSignals,
  });

  // @override
  // Widget build(BuildContext context) {
  // Gene - Nov, 26, 2026: Wrap card in Watch so Start/Finish reactively unlocks/re-locks card tap and footer actions.
  @override
  Widget build(BuildContext context) {
    return Watch((context) => _buildCardContent(context));
  }

  Widget _buildCardContent(BuildContext context) {
    final order = signals.allOrders.value
            .where((o) => o.id == this.order.id)
            .firstOrNull ??
        this.order;
    final isTimingLocked = order.isOpen && !order.isTimingInProgress;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isUrgent = order.isUrgent;

    // Calculate distance from technician if coordinates available
    String? distanceStr;
    final myPos = LocationService.instance.lastKnownPosition;
    final orderPos = order.latLng;
    if (myPos != null && orderPos != null) {
      final meters = LocationService.instance.distanceBetween(
        startLat: myPos.latitude,
        startLng: myPos.longitude,
        endLat: orderPos.latitude,
        endLng: orderPos.longitude,
      );
      distanceStr = LocationService.instance.formatDistance(meters);
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkCard : AppTheme.lightCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isUrgent
              ? AppTheme.danger
              : (isDark ? AppTheme.borderDark : AppTheme.borderLight),
          width: isUrgent ? 1.5 : 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Tappable Card Body
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey('service_order_card_tap_${order.id}'),
              onTap: isTimingLocked
                  ? null
                  : () {
                      signals.markOrderAsRead(order.id);
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ServiceOrderDetailScreen(
                            orderId: order.id,
                            signals: signals,
                            lcpNapSignals: lcpNapSignals,
                            jobsSignals: jobsSignals,
                          ),
                        ),
                      );
                    },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Gene - Nov, 20, 2026: Wrap top header row in SignalBuilder to display NEW tag on unread open service orders and clear it immediately when read.
                    SignalBuilder(
                      builder: (context) {
                        final isNew =
                            order.isOpen && !signals.isOrderRead(order.id);
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    'SO-${order.id.toString().padLeft(4, '0')}',
                                    style: context.text.labelMedium!.copyWith(
                                      fontFamily: 'JetBrains Mono',
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.5,
                                      color: AppTheme.brandInkOf(context),
                                    ),
                                  ),
                                  if (!order.isSynced)
                                    const Icon(
                                      CupertinoIcons.cloud_upload,
                                      size: 18,
                                      color: AppTheme.warning,
                                    ),
                                  if (isNew)
                                    Container(
                                      key: ValueKey(
                                          'service_order_new_tag_${order.id}'),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isDark
                                            ? const Color(0xFF33260F)
                                            : AppTheme.warningSubtle,
                                        borderRadius: BorderRadius.circular(
                                            AppTheme.radiusStamp),
                                        border: Border.all(
                                          color: AppTheme.warningInkOf(context)
                                              .withValues(alpha: 0.45),
                                          width: 1,
                                        ),
                                      ),
                                      child: Text(
                                        'NEW',
                                        style:
                                            context.text.labelSmall!.copyWith(
                                          color: AppTheme.warningInkOf(context),
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? AppTheme.primarySubtleBgDark
                                          : AppTheme.primarySubtleBg,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: isDark
                                            ? AppTheme.primarySubtleBorderDark
                                            : AppTheme.primarySubtleBorder,
                                        width: 0.5,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          order.concern
                                                  .toLowerCase()
                                                  .contains('pullout')
                                              ? CupertinoIcons
                                                  .arrow_right_arrow_left
                                              : CupertinoIcons.wrench_fill,
                                          size: 20,
                                          color: AppTheme.primary,
                                        ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            order.concern,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: context.text.labelSmall!
                                                .copyWith(
                                              fontWeight: FontWeight.w600,
                                              color:
                                                  AppTheme.brandInkOf(context),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  // Gene - Nov, 23, 2026: Show distance badge on Urgent repair tickets as well as High/Normal.
                                  if (distanceStr != null)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          CupertinoIcons.location_solid,
                                          size: 20,
                                          color:
                                              AppTheme.secondaryInkOf(context),
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          distanceStr,
                                          style:
                                              context.text.labelSmall!.copyWith(
                                            color: AppTheme.secondaryInkOf(
                                                context),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                            if (isUrgent) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: AppTheme.danger,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  'URGENT',
                                  style: context.text.labelSmall!.copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),

                    // Subscriber Name
                    Text(
                      order.fullName,
                      style: context.text.titleSmall,
                    ),
                    const SizedBox(height: 3),

                    // Account Number & Plan
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: order.accountNumber,
                            style: context.text.bodySmall!.copyWith(
                              fontFamily: 'JetBrains Mono',
                              fontWeight: FontWeight.w600,
                              color: AppTheme.brandInkOf(context),
                            ),
                          ),
                          TextSpan(
                            text:
                                ' • ${order.provider ?? order.plan ?? "Switch Fiber"}',
                            style: context.text.bodySmall!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),

                    // Address, only when the ticket has one: a bare pin
                    // says nothing.
                    if (order.address.trim().isNotEmpty)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            CupertinoIcons.location_solid,
                            size: 20,
                            color: AppTheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              order.address,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall,
                            ),
                          ),
                        ],
                      ),

                    // Plant Specs Info Badge (LCP / NAP / Port)
                    if (order.lcp?.isNotEmpty == true ||
                        order.nap?.isNotEmpty == true ||
                        order.port?.isNotEmpty == true) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF1E293B)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF334155)
                                : const Color(0xFFE2E8F0),
                            width: 0.5,
                          ),
                        ),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (order.lcp?.isNotEmpty == true)
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: 'LCP: ',
                                      style: context.text.labelSmall!.copyWith(
                                        color: AppTheme.secondaryInkOf(context),
                                      ),
                                    ),
                                    TextSpan(
                                      text: order.lcp!,
                                      style: context.text.labelSmall!.copyWith(
                                        fontFamily: 'JetBrains Mono',
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (order.nap?.isNotEmpty == true)
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: 'NAP: ',
                                      style: context.text.labelSmall!.copyWith(
                                        color: AppTheme.secondaryInkOf(context),
                                      ),
                                    ),
                                    TextSpan(
                                      text: order.nap!,
                                      style: context.text.labelSmall!.copyWith(
                                        fontFamily: 'JetBrains Mono',
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (order.port?.isNotEmpty == true)
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: 'PORT: ',
                                      style: context.text.labelSmall!.copyWith(
                                        color: AppTheme.secondaryInkOf(context),
                                      ),
                                    ),
                                    TextSpan(
                                      text: order.port!,
                                      style: context.text.labelSmall!.copyWith(
                                        fontFamily: 'JetBrains Mono',
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),

          // Gene - Nov, 25, 2026: Render Start/Finish work timing bar above Navigate/Call/SMS strip.
          if (order.isOpen || order.isTimingStarted) ...[
            Container(height: 1, color: AppTheme.hairlineOf(context)),
            Watch((context) {
              final isBusy =
                  signals.busyTimingOrderIds.value.contains(order.id);
              // Gene - Nov, 26, 2026: Hide Start when another Job Order or Service Order is already active.
              final activeOrder = signals.activeStartedOrder.value;
              final activeJob = jobsSignals?.activeStartedJob.value;
              final hasOtherActiveOrder =
                  (activeOrder != null && activeOrder.id != order.id) ||
                      activeJob != null;
              return WorkTimingBar(
                status: order.workTimingStatus,
                startTime: order.effectiveTimingStart,
                endTime: order.effectiveTimingEnd,
                sessionCount: order.clockSessionCount,
                isBusy: isBusy,
                hideStart: hasOtherActiveOrder,
                startButtonKey:
                    ValueKey('service_order_start_button_${order.id}'),
                finishButtonKey:
                    ValueKey('service_order_finish_button_${order.id}'),
                finishedButtonKey:
                    ValueKey('service_order_finished_button_${order.id}'),
                onStart: () async {
                  signals.markOrderAsRead(order.id);
                  final warning = await signals.startOrder(
                    order,
                    hasOtherActiveOrder: hasOtherActiveOrder,
                  );
                  if (warning != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(warning),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                onFinish: () async {
                  signals.markOrderAsRead(order.id);
                  final warning = await signals.finishOrder(order);
                  if (warning != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(warning),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              );
            }),
          ],

          // 2. Action strip: the same Navigate | Call the Today cards carry,
          // in ink, 48dp each, under a hairline.
          Container(height: 1, color: AppTheme.hairlineOf(context)),
          Material(
            color: Colors.transparent,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: StatusRailAction(
                      key: ValueKey('so_action_navigate_${order.id}'),
                      icon: Icons.navigation_rounded,
                      label: 'Navigate',
                      // Gene - Nov, 26, 2026: Disable Navigate action until Service Order is started.
                      onTap: isTimingLocked
                          ? null
                          : () async {
                              signals.markOrderAsRead(order.id);
                              final latLng = order.latLng;
                              if (latLng != null) {
                                await MapNavigationService.navigateTo(
                                  latLng,
                                  label: order.fullName,
                                  context: context,
                                );
                              } else {
                                final fullAddr =
                                    '${order.address}${order.barangay != null ? ", ${order.barangay}" : ""}${order.city != null ? ", ${order.city}" : ""}, Philippines';
                                await MapNavigationService.navigateToAddress(
                                  fullAddr,
                                  context: context,
                                );
                              }
                            },
                    ),
                  ),
                  Container(width: 1, color: AppTheme.hairlineOf(context)),
                  Expanded(
                    child: StatusRailAction(
                      key: ValueKey('so_action_call_${order.id}'),
                      icon: Icons.call_rounded,
                      label: 'Call',
                      // Gene - Nov, 26, 2026: Disable Call action until Service Order is started.
                      onTap: (isTimingLocked || order.contactNumber.isEmpty)
                          ? null
                          : () async {
                              signals.markOrderAsRead(order.id);
                              final uri =
                                  Uri.parse('tel:${order.contactNumber}');
                              if (await canLaunchUrl(uri)) {
                                await launchUrl(uri);
                              }
                            },
                    ),
                  ),
                  // Gene - Nov, 23, 2026: Added 3rd SMS action button matching Today job cards.
                  Container(width: 1, color: AppTheme.hairlineOf(context)),
                  Expanded(
                    child: StatusRailAction(
                      key: ValueKey('so_action_sms_${order.id}'),
                      icon: Icons.sms_rounded,
                      label: 'SMS',
                      // Gene - Nov, 26, 2026: Disable SMS action until Service Order is started.
                      onTap:
                          (isTimingLocked || order.contactNumber.trim().isEmpty)
                              ? null
                              : () async {
                                  signals.markOrderAsRead(order.id);
                                  final raw = order.contactNumber.trim();
                                  final clean =
                                      raw.replaceAll(RegExp(r'[^0-9+]'), '');
                                  final body =
                                      'Good day ${order.fullName}, Switch Fiber Technician is arriving shortly for repair ticket SO-${order.id.toString().padLeft(4, '0')}.';
                                  final uri = Uri(
                                    scheme: 'sms',
                                    path: clean.isNotEmpty ? clean : raw,
                                    queryParameters: {'body': body},
                                  );
                                  try {
                                    await launchUrl(uri,
                                        mode: LaunchMode.externalApplication);
                                  } catch (_) {}
                                },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
*/
// Gene - Nov, 26, 2026: Redesigned ServiceOrderCard to share Job Order's expandable StatusRailRow layout with distinct violet colorway, Start/Stop/Start Again bar, and 4-action footer.
/*
class ServiceOrderCard extends StatefulWidget {
  final ServiceOrderDto order;
  final ServiceOrdersSignals signals;
  // Gene - Nov, 23, 2026: Optional plant & jobs signals forwarded to ServiceOrderDetailScreen for NAP pole deep link.
  final LcpNapSignals? lcpNapSignals;
  final JobsSignals? jobsSignals;

  const ServiceOrderCard({
    super.key,
    required this.order,
    required this.signals,
    this.lcpNapSignals,
    this.jobsSignals,
  });

  @override
  State<ServiceOrderCard> createState() => _ServiceOrderCardState();
}
*/
// Gene - Nov, 29, 2026: Added optional readOnly flag to ServiceOrderCard for view-only detail presentation parity.
class ServiceOrderCard extends StatefulWidget {
  final ServiceOrderDto order;
  final ServiceOrdersSignals signals;
  final LcpNapSignals? lcpNapSignals;
  final JobsSignals? jobsSignals;
  final TeamsSignals? teamsSignals;
  final OrderAssignmentSummary? assignmentSummary;
  final bool readOnly;

  const ServiceOrderCard({
    super.key,
    required this.order,
    required this.signals,
    this.lcpNapSignals,
    this.jobsSignals,
    this.teamsSignals,
    this.assignmentSummary,
    this.readOnly = false,
  });

  @override
  State<ServiceOrderCard> createState() => _ServiceOrderCardState();
}

class _ServiceOrderCardState extends State<ServiceOrderCard> {
  bool _isExpanded = false;
  // Gene - Dec, 14, 2026: lazily load SO and matching JO reference photos on dropdown expand
  ServiceOrderImagesDto? _serverImages;
  JobOrderImagesDto? _matchingJobImages;
  // Gene - Dec, 18, 2026: cache Application Front of House fallback separately from editable SO proofs
  ApplicationHouseFrontPhoto? _applicationHouseFront;
  bool _loadingImages = false;
  bool _imagesLoaded = false;

  ServiceOrderDto _currentOrder() =>
      widget.signals.allOrders.value
          .where((o) => o.id == widget.order.id)
          .firstOrNull ??
      widget.order;

  JobOrderDto? _findMatchingJob(ServiceOrderDto order) {
    final jobs = widget.jobsSignals?.allJobs.value;
    if (jobs == null || jobs.isEmpty) return null;

    final radiusUser = order.radiusUsername.trim().toLowerCase();
    if (radiusUser.isNotEmpty) {
      for (final job in jobs) {
        final jobUser = job.username?.trim().toLowerCase() ?? '';
        if (jobUser.isNotEmpty && jobUser == radiusUser) {
          return job;
        }
      }
    }

    final sn = order.routerModemSN?.trim().toLowerCase() ?? '';
    if (sn.isNotEmpty) {
      for (final job in jobs) {
        final jobSn = job.modemRouterSN?.trim().toLowerCase() ?? '';
        if (jobSn.isNotEmpty && jobSn == sn) {
          return job;
        }
      }
    }

    final acct = order.accountNumber.trim().toLowerCase();
    if (acct.isNotEmpty) {
      for (final job in jobs) {
        final ticket = job.ticketNumber.trim().toLowerCase();
        final appId = job.applicationId?.trim().toLowerCase() ?? '';
        if (acct == ticket || (appId.isNotEmpty && acct == appId)) {
          return job;
        }
      }
    }

    final name = order.fullName.trim().toLowerCase();
    final addr = order.address.trim().toLowerCase();
    if (name.isNotEmpty && addr.isNotEmpty) {
      for (final job in jobs) {
        if (job.customerName.trim().toLowerCase() == name &&
            job.address.trim().toLowerCase() == addr) {
          return job;
        }
      }
    }
    return null;
  }

  Future<void> _loadReferenceImages(ServiceOrderDto order) async {
    if (_loadingImages) return;
    final matchingJob = _findMatchingJob(order);
    final rawHouse = order.houseFrontPicture?.trim() ?? '';
    final rawLandmark = order.landmarkImage?.trim() ?? '';
    final needSoFetch = !widget.signals.isOrderNotAssigned(order.id) &&
        (!OrderReferencePhotosStrip.isLocallyRenderableOrHttp(rawHouse) ||
            (rawLandmark.isNotEmpty &&
                !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(
                    rawLandmark)));
    final needJobFetch = matchingJob != null &&
        widget.jobsSignals != null &&
        !widget.jobsSignals!.isJobNotAssigned(matchingJob.id) &&
        (!OrderReferencePhotosStrip.isLocallyRenderableOrHttp(
                matchingJob.houseFront) ||
            (matchingJob.installationLandmarkImage != null &&
                !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(
                    matchingJob.installationLandmarkImage)));
    /*
    if (!needSoFetch && !needJobFetch) {
      if (mounted) {
        setState(() => _imagesLoaded = true);
      }
      return;
    }

    if (mounted) setState(() => _loadingImages = true);
    try {
      ServiceOrderImagesDto? soImages;
      if (needSoFetch) {
        soImages = await widget.signals.getServiceOrderImages(order.id);
      }
      JobOrderImagesDto? joImages;
      final stillMissingLandmark = (soImages?.landmarkImage?.bytes == null) &&
          !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(rawLandmark);
      final stillMissingHouse =
          (soImages?.houseFrontPicture?.bytes == null) &&
              !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(rawHouse);
      if (needJobFetch && (stillMissingLandmark || stillMissingHouse)) {
        joImages =
            await widget.jobsSignals!.getJobOrderImages(matchingJob.id);
      }
      if (mounted) {
        setState(() {
          if (soImages != null) _serverImages = soImages;
          if (joImages != null) _matchingJobImages = joImages;
          _imagesLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _imagesLoaded = true);
      }
    } finally {
      if (mounted) {
        setState(() => _loadingImages = false);
      }
    }
    */
    // Gene - Dec, 18, 2026: also look up the linked Application photo when SO and JO lack a renderable house front
    final hasLocalHouse =
        OrderReferencePhotosStrip.isLocallyRenderableOrHttp(rawHouse) ||
            OrderReferencePhotosStrip.isLocallyRenderableOrHttp(
                matchingJob?.houseFront);
    final rawOrderAppId =
        ApplicationPhotoService.extractApplicationIdFromRawJson(order.rawJson);
    final canFetchApplication = !widget.signals.isOrderNotAssigned(order.id) &&
        !hasLocalHouse &&
        (matchingJob != null ||
            rawOrderAppId != null ||
            order.accountNumber.trim().isNotEmpty ||
            order.radiusUsername.trim().isNotEmpty);

    if (!needSoFetch && !needJobFetch && !canFetchApplication) {
      if (mounted) {
        setState(() => _imagesLoaded = true);
      }
      return;
    }

    if (mounted) setState(() => _loadingImages = true);
    try {
      ServiceOrderImagesDto? soImages;
      if (needSoFetch) {
        try {
          soImages = await widget.signals.getServiceOrderImages(order.id);
        } catch (_) {}
      }
      var hasSoHouseBytes = false;
      try {
        hasSoHouseBytes =
            soImages?.houseFrontPicture?.bytes?.isNotEmpty == true;
      } catch (_) {}
      var hasSoLandmarkBytes = false;
      try {
        hasSoLandmarkBytes = soImages?.landmarkImage?.bytes?.isNotEmpty == true;
      } catch (_) {}

      JobOrderImagesDto? joImages;
      final stillMissingLandmark = !hasSoLandmarkBytes &&
          !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(rawLandmark);
      final stillMissingHouse = !hasSoHouseBytes &&
          !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(rawHouse);
      if (needJobFetch && (stillMissingLandmark || stillMissingHouse)) {
        try {
          joImages =
              await widget.jobsSignals!.getJobOrderImages(matchingJob.id);
        } catch (_) {}
      }
      var hasJoHouseBytes = false;
      try {
        hasJoHouseBytes = joImages?.houseFront?.bytes?.isNotEmpty == true;
      } catch (_) {}

      final stillMissingHouseAfterJo = !hasSoHouseBytes &&
          !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(rawHouse) &&
          !hasJoHouseBytes &&
          !OrderReferencePhotosStrip.isLocallyRenderableOrHttp(
              matchingJob?.houseFront);
      ApplicationHouseFrontPhoto? appHouse;
      if (stillMissingHouseAfterJo && canFetchApplication) {
        appHouse = await ApplicationPhotoService.instance.fetchForServiceOrder(
          applicationId: rawOrderAppId ?? matchingJob?.applicationId,
          matchingJobId: matchingJob?.id,
          accountNumber: order.accountNumber,
          username: order.radiusUsername,
        );
      }
      if (mounted && _currentOrder().id == order.id) {
        setState(() {
          if (soImages != null) _serverImages = soImages;
          if (joImages != null) _matchingJobImages = joImages;
          if (appHouse != null) _applicationHouseFront = appHouse;
          _imagesLoaded = true;
        });
      }
    } catch (_) {
      if (mounted && _currentOrder().id == order.id) {
        setState(() => _imagesLoaded = true);
      }
    } finally {
      if (mounted) {
        setState(() => _loadingImages = false);
      }
    }
  }

  @override
  void didUpdateWidget(covariant ServiceOrderCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order.id != widget.order.id ||
        oldWidget.order.updatedAt != widget.order.updatedAt) {
      _serverImages = null;
      _matchingJobImages = null;
      // Gene - Dec, 18, 2026: clear cached Application fallback when SO card updates
      _applicationHouseFront = null;
      _imagesLoaded = false;
      if (_isExpanded) {
        unawaited(_loadReferenceImages(_currentOrder()));
      }
    }
  }

  void _toggleExpanded() {
    widget.signals.markOrderAsRead(widget.order.id);
    /*
    setState(() => _isExpanded = !_isExpanded);
    */
    final nextExpanded = !_isExpanded;
    setState(() => _isExpanded = nextExpanded);
    if (nextExpanded && !_imagesLoaded && !_loadingImages) {
      unawaited(_loadReferenceImages(_currentOrder()));
    }
  }

  /*
  void _openDetails(ServiceOrderDto order) {
    widget.signals.markOrderAsRead(order.id);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ServiceOrderDetailScreen(
          orderId: order.id,
          signals: widget.signals,
          lcpNapSignals: widget.lcpNapSignals,
          jobsSignals: widget.jobsSignals,
        ),
      ),
    );
  }
  */
  // Gene - Nov, 29, 2026: Forward readOnly and initialOrder to ServiceOrderDetailScreen so finished/rescheduled tickets always open cleanly in view-only mode.
  void _openDetails(ServiceOrderDto order) {
    // Gene - Dec, 8, 2026: block opening non-history details unless ticket is unlocked
    if (!widget.readOnly && !order.isWorkUnlocked) return;
    widget.signals.markOrderAsRead(order.id);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ServiceOrderDetailScreen(
          orderId: order.id,
          signals: widget.signals,
          lcpNapSignals: widget.lcpNapSignals,
          jobsSignals: widget.jobsSignals,
          teamsSignals: widget.teamsSignals ?? widget.signals.teamsSignals,
          readOnly: widget.readOnly || order.isHistory,
          initialOrder: order,
        ),
      ),
    );
  }

  // Gene - Dec, 14, 2026: open Rescheduled or Failed picker directly from a started SO card
  Future<void> _handleQuickStatusChange(
    BuildContext context,
    ServiceOrderDto order, {
    required String initialVisitStatus,
  }) async {
    if (widget.readOnly || !order.isWorkUnlocked) return;
    final messenger = ScaffoldMessenger.of(context);
    final signals = widget.signals;
    final soCode = 'SO-${order.id.toString().padLeft(4, '0')}';

    /*
    final change = await ServiceOrderStatusChangeSheet.show(
      context,
      currentVisitStatus: order.visitStatus ?? order.supportStatus,
      currentRemarks: order.visitRemarks,
      initialVisitStatus: initialVisitStatus,
    );
    if (change == null || !context.mounted) return;
    */
    // Gene - Dec, 15, 2026: pass default technician for Who Visited on SO card status sheet
    final change = await ServiceOrderStatusChangeSheet.show(
      context,
      currentVisitStatus: order.visitStatus ?? order.supportStatus,
      currentRemarks: order.visitRemarks,
      initialVisitStatus: initialVisitStatus,
      currentVisitBy: order.visitBy,
      defaultVisitBy: AuthSignals.instance.currentUser.value?.fullName ??
          signals.technicianEmail.value,
    );
    if (change == null || !context.mounted) return;

    if (change.visitStatus == 'Failed') {
      final reasonText = change.visitRemarks?.trim();
      final reasonNote = (reasonText != null && reasonText.isNotEmpty)
          ? ' ($reasonText)'
          : '';
      final confirmed = await showConfirmDialog(
        context,
        title: 'Mark as Failed?',
        message:
            '$soCode for ${order.fullName} will be marked Failed$reasonNote and moved to your repair history. This cannot be undone from the app.',
        confirmLabel: 'Mark Failed',
        destructive: true,
      );
      if (confirmed != true || !context.mounted) return;
    }

    /*
    final ok = await signals.changeOrderStatus(
      order,
      visitStatus: change.visitStatus,
      visitRemarks: change.visitRemarks,
    );
    */
    final ok = await signals.changeOrderStatus(
      order,
      visitStatus: change.visitStatus,
      visitBy: change.visitBy,
      visitRemarks: change.visitRemarks,
    );
    if (!context.mounted) return;
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(signals.syncError.value ?? 'Failed to update status'),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final feedback = switch (change.visitStatus) {
      'Rescheduled' => 'Marked Rescheduled · ${change.visitRemarks}',
      'Failed' =>
        '$soCode marked Failed · ${change.visitRemarks}. Moved to History.',
      _ => 'Marked ${change.visitStatus}',
    };
    messenger.showSnackBar(
      SnackBar(
        content: Text(feedback),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /*
  (String, Color, Color) _statusVisuals(
    BuildContext context,
    ServiceOrderDto order,
  ) {
    if (!order.isSynced) {
      return ('Pending sync', AppTheme.warning, AppTheme.warningInkOf(context));
    }
    if (order.isUrgent) {
      return (
        order.visitStatus?.trim().isNotEmpty == true
            ? order.visitStatus!
            : order.supportStatus,
        AppTheme.danger,
        AppTheme.dangerInkOf(context),
      );
    }
    if ((order.priorityLevel ?? '').toLowerCase().contains('high')) {
      return (
        order.visitStatus?.trim().isNotEmpty == true
            ? order.visitStatus!
            : order.supportStatus,
        AppTheme.warning,
        AppTheme.warningInkOf(context),
      );
    }
    return (
      order.visitStatus?.trim().isNotEmpty == true
          ? order.visitStatus!
          : order.supportStatus,
      AppTheme.serviceOrderAccent,
      AppTheme.serviceOrderInkOf(context),
    );
  }
  */
  // Gene - Nov, 29, 2026: Align Service Order rail and status ink visuals with Job Orders (Pending sync -> Finished/Failed -> Rescheduled -> Priority/Scheduled).
  (String, Color, Color) _statusVisuals(
    BuildContext context,
    ServiceOrderDto order,
  ) {
    if (!order.isSynced) {
      return ('Pending sync', AppTheme.warning, AppTheme.warningInkOf(context));
    }
    final rawStatus = order.visitStatus?.trim().isNotEmpty == true
        ? order.visitStatus!.trim()
        : order.supportStatus.trim();
    if (order.isHistory) {
      if (order.isFailedOrCancelled) {
        return (
          rawStatus.isNotEmpty ? rawStatus : 'Failed',
          AppTheme.danger,
          AppTheme.dangerInkOf(context),
        );
      }
      return (
        rawStatus.isNotEmpty ? rawStatus : 'Done',
        AppTheme.success,
        AppTheme.successInkOf(context),
      );
    }
    if (order.isRescheduled) {
      return (
        rawStatus.toLowerCase().startsWith('reschedule')
            ? rawStatus
            : 'Rescheduled',
        AppTheme.warning,
        AppTheme.warningInkOf(context),
      );
    }
    if (order.isUrgent) {
      return (
        rawStatus.isNotEmpty ? rawStatus : 'Open',
        AppTheme.danger,
        AppTheme.dangerInkOf(context),
      );
    }
    if ((order.priorityLevel ?? '').toLowerCase().contains('high')) {
      return (
        rawStatus.isNotEmpty ? rawStatus : 'Open',
        AppTheme.warning,
        AppTheme.warningInkOf(context),
      );
    }
    return (
      rawStatus.isNotEmpty ? rawStatus : 'Scheduled',
      AppTheme.serviceOrderAccent,
      AppTheme.serviceOrderInkOf(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Watch((context) => _buildCardContent(context));
  }

  Widget _buildCardContent(BuildContext context) {
    final signals = widget.signals;
    final order = signals.allOrders.value
            .where((o) => o.id == widget.order.id)
            .firstOrNull ??
        widget.order;
    /*
    final isTimingLocked = order.isOpen && !order.isTimingInProgress;
    */
    /*
    // Gene - Nov, 29, 2026: Lock Navigate/Call/SMS/Details only for workable (open, non-rescheduled) tickets before Start; Rescheduled and Finished tickets stay view-only unlocked like Job Orders.
    final isTimingLocked =
        !widget.readOnly && order.canWork && !order.isTimingInProgress;
    */
    // Gene - Dec, 8, 2026: lock Navigate, Call, SMS, Details, and Copy contact on rescheduled and finished service orders
    final isActionLocked = widget.readOnly || !order.isWorkUnlocked;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isUrgent = order.isUrgent;
    final (statusLabel, railColor, statusInk) = _statusVisuals(context, order);

    String? distanceStr;
    final myPos = LocationService.instance.lastKnownPosition;
    final orderPos = order.latLng;
    if (myPos != null && orderPos != null) {
      final meters = LocationService.instance.distanceBetween(
        startLat: myPos.latitude,
        startLng: myPos.longitude,
        endLat: orderPos.latitude,
        endLng: orderPos.longitude,
      );
      distanceStr = LocationService.instance.formatDistance(meters);
    }

    /*
    final place = [
      if (order.address.trim().isNotEmpty) order.address.trim(),
      if (order.barangay?.trim().isNotEmpty == true) order.barangay!.trim(),
      if (order.city?.trim().isNotEmpty == true) order.city!.trim(),
    ].join(', ');
    */
    // Gene - Dec, 2, 2026: use shared formatDisplayPlace to drop duplicate barangay/city segments
    final place = LocationService.formatDisplayPlace(
      order.address,
      barangay: order.barangay,
      city: order.city,
    );
    final plant = [
      if (order.lcp?.trim().isNotEmpty == true) 'LCP ${order.lcp!.trim()}',
      if (order.nap?.trim().isNotEmpty == true) 'NAP ${order.nap!.trim()}',
      if (order.port?.trim().isNotEmpty == true) 'PORT ${order.port!.trim()}',
    ].join(' · ');
    final planOrProvider = [
      if (order.provider?.trim().isNotEmpty == true) order.provider!.trim(),
      if (order.plan?.trim().isNotEmpty == true) order.plan!.trim(),
    ].join(' · ');

    /*
    final isNew = order.isOpen && !signals.isOrderRead(order.id);
    */
    // Gene - Nov, 29, 2026: Only mark open, non-rescheduled (scheduled) Service Orders as NEW, matching Job Orders.
    final isNew =
        !widget.readOnly && order.isScheduled && !signals.isOrderRead(order.id);
    final soCode = 'SO-${order.id.toString().padLeft(4, '0')}';
    final ts = widget.teamsSignals ?? signals.teamsSignals;
    final resolvedAssignment = widget.assignmentSummary ??
        (ts != null
            ? ts.resolveOrderAssignment(
                entityType: 'SERVICE_ORDER',
                entityId: order.id,
                assignedTeamId: order.assignedTeamId,
                assignedEmail: order.assignedEmail,
              )
            : signals.resolveAssignment(order));

    return StatusRailRow(
      leading: distanceStr,
      railColor: railColor,
      statusInk: statusInk,
      borderColor: (isUrgent && !order.isRescheduled && !order.isHistory)
          ? AppTheme.danger
          : AppTheme.serviceOrderSubtleBorderOf(context),
      borderWidth:
          (isUrgent && !order.isRescheduled && !order.isHistory) ? 1.5 : 1.0,
      headerBadge: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: AppTheme.serviceOrderSubtleBgOf(context),
              borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
              border: Border.all(
                color: AppTheme.serviceOrderSubtleBorderOf(context),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  order.concern.toLowerCase().contains('pullout')
                      ? CupertinoIcons.arrow_right_arrow_left
                      : CupertinoIcons.wrench_fill,
                  size: 20,
                  color: AppTheme.serviceOrderInkOf(context),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    order.concern,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelSmall!.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.serviceOrderInkOf(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!resolvedAssignment.isEmpty)
            AssignmentBadge(summary: resolvedAssignment),
          if (!order.isSynced)
            const Icon(
              CupertinoIcons.cloud_upload,
              size: 20,
              color: AppTheme.warning,
            ),
          if (isUrgent)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppTheme.danger,
                borderRadius: BorderRadius.circular(AppTheme.radiusStamp),
              ),
              child: Text(
                'URGENT',
                style: context.text.labelSmall!.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ),
        ],
      ),
      title: order.fullName,
      data: '$soCode (${order.accountNumber})',
      statusLabel: statusLabel,
      isNew: isNew,
      newTagKey: ValueKey('service_order_new_tag_${order.id}'),
      newTagBgColor: isDark ? const Color(0xFF33260F) : AppTheme.warningSubtle,
      newTagBorderColor: AppTheme.warningInkOf(context).withValues(alpha: 0.45),
      newTagInkColor: AppTheme.warningInkOf(context),
      onTap: _toggleExpanded,
      expandToggle: IconButton(
        key: ValueKey('service_order_expand_toggle_${order.id}'),
        icon: Icon(
          _isExpanded
              ? Icons.keyboard_arrow_up_rounded
              : Icons.keyboard_arrow_down_rounded,
          color: AppTheme.secondaryInkOf(context),
        ),
        tooltip: _isExpanded ? 'Collapse details' : 'Expand details',
        onPressed: _toggleExpanded,
      ),
      /*
      trailing: Tooltip(
        message: isTimingLocked
            ? (order.isTimingFinished
                ? 'Work stopped (tap Start Again to open)'
                : 'Tap Start to open ticket')
            : 'Open repair ticket',
        child: InkWell(
          key: ValueKey('service_order_card_tap_${order.id}'),
          onTap: isTimingLocked ? null : () => _openDetails(order),
          child: SizedBox(
            width: 48,
            child: Center(
              child: Icon(
                Icons.chevron_right_rounded,
                size: 26,
                color: isTimingLocked
                    ? (isDark ? Colors.white24 : Colors.black26)
                    : AppTheme.serviceOrderAccent,
              ),
            ),
          ),
        ),
      ),
      extra: _isExpanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (place.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.location_on_outlined,
                    text: place,
                  ),
                if (plant.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.hub_outlined,
                    text: plant,
                    mono: true,
                  ),
                if (planOrProvider.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.wifi_rounded,
                    text: planOrProvider,
                  ),
                if (order.contactNumber.trim().isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.call_outlined,
                    text: order.contactNumber.trim(),
                  ),
                if (order.emailAddress.trim().isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.alternate_email_rounded,
                    text: order.emailAddress.trim(),
                  ),
              ],
            )
          : null,
      */
      // Gene - Nov, 29, 2026: Lock trailing report shortcut on Rescheduled, unstarted, and finished Service Orders (and add Copy contact in expanded body) matching Job Order _JobRow.
      trailing: () {
        /*
        final isTrailingLocked =
            widget.readOnly || order.isRescheduled || isTimingLocked;
        final trailingTooltip = widget.readOnly
            ? 'View only'
            : order.isRescheduled
                ? 'Rescheduled (report locked)'
                : isTimingLocked
                    ? (order.isTimingFinished
                        ? 'Work finished (tap Start Again to open)'
                        : 'Tap Start to open ticket')
                    : 'Open repair ticket';
        */
        final isTrailingLocked =
            widget.readOnly || order.isRescheduled || isActionLocked;
        final trailingTooltip = widget.readOnly
            ? 'View only'
            : order.isRescheduled
                ? 'Rescheduled (report locked)'
                : isActionLocked
                    ? (order.isTimingFinished
                        ? 'Work finished (tap Start Again to open)'
                        : 'Tap Start to open ticket')
                    : 'Open repair ticket';
        return Tooltip(
          message: trailingTooltip,
          child: InkWell(
            key: ValueKey('service_order_card_tap_${order.id}'),
            onTap: isTrailingLocked ? null : () => _openDetails(order),
            child: SizedBox(
              width: 48,
              child: Center(
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 26,
                  color: isTrailingLocked
                      ? (isDark ? Colors.white24 : Colors.black26)
                      : AppTheme.serviceOrderAccent,
                ),
              ),
            ),
          ),
        );
      }(),
      /*
      extra: _isExpanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (place.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.location_on_outlined,
                    text: place,
                  ),
                if (plant.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.hub_outlined,
                    text: plant,
                    mono: true,
                  ),
                if (planOrProvider.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.wifi_rounded,
                    text: planOrProvider,
                  ),
                if (order.contactNumber.trim().isNotEmpty ||
                    order.emailAddress.trim().isNotEmpty)
                  /*
                  _ServiceContactLines(
                    phone: order.contactNumber.trim(),
                    email: order.emailAddress.trim(),
                    enabled: !isTimingLocked,
                  ),
                  */
                  _ServiceContactLines(
                    phone: order.contactNumber.trim(),
                    email: order.emailAddress.trim(),
                    enabled: !isActionLocked,
                  ),
              ],
            )
          : null,
      */
      // Gene - Dec, 12, 2026: hide address, phone, and email until the ticket is started
      extra: _isExpanded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isActionLocked && place.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.location_on_outlined,
                    text: place,
                  ),
                if (plant.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.hub_outlined,
                    text: plant,
                    mono: true,
                  ),
                if (planOrProvider.isNotEmpty)
                  _ServiceDetailLine(
                    icon: Icons.wifi_rounded,
                    text: planOrProvider,
                  ),
                // Gene - Dec, 14, 2026: show RADIUS username in expanded service order details
                if (order.radiusUsername.isNotEmpty)
                  _ServiceDetailLine(
                    key: ValueKey('service_order_radius_username_${order.id}'),
                    icon: Icons.wifi_lock_rounded,
                    text: 'RADIUS: ${order.radiusUsername}',
                    mono: true,
                  ),
                if (!isActionLocked &&
                    (order.contactNumber.trim().isNotEmpty ||
                        order.emailAddress.trim().isNotEmpty))
                  _ServiceContactLines(
                    phone: order.contactNumber.trim(),
                    email: order.emailAddress.trim(),
                    enabled: true,
                  )
                else if (isActionLocked)
                  _ServiceDetailLine(
                    key: ValueKey('service_order_contact_locked_${order.id}'),
                    icon: Icons.lock_outline_rounded,
                    text: (widget.readOnly ||
                            order.isHistory ||
                            order.isRescheduled)
                        ? 'Address & contact hidden'
                        : order.isTimingFinished
                            ? 'Tap Start Again to view address & contact'
                            : 'Start record to view address & contact',
                  ),
                // Gene - Dec, 14, 2026: show Front of House and Land Mark photos whenever SO dropdown is expanded
                () {
                  final matchingJob = _findMatchingJob(order);
                  final landmarkValue =
                      order.landmarkImage ?? matchingJob?.installationLandmarkImage;
                  final landmarkBytes = _serverImages?.landmarkImage?.bytes ??
                      _matchingJobImages?.installationLandmark?.bytes;
                  /*
                  final houseFrontValue =
                      (order.houseFrontPicture?.trim().isNotEmpty == true)
                          ? order.houseFrontPicture
                          : matchingJob?.houseFront;
                  final houseFrontBytes =
                      _serverImages?.houseFrontPicture?.bytes ??
                          _matchingJobImages?.houseFront?.bytes;
                  */
                  // Gene - Dec, 18, 2026: prefer own or matched JO photo, then fall back to Application house front
                  final rawOwnOrJobHouse =
                      (order.houseFrontPicture?.trim().isNotEmpty == true)
                          ? order.houseFrontPicture
                          : matchingJob?.houseFront;
                  final houseFrontValue =
                      OrderReferencePhotosStrip.isLocallyRenderableOrHttp(
                              order.houseFrontPicture)
                          ? order.houseFrontPicture
                          : OrderReferencePhotosStrip.isLocallyRenderableOrHttp(
                                  matchingJob?.houseFront)
                              ? matchingJob?.houseFront
                              : (_applicationHouseFront?.url ??
                                  rawOwnOrJobHouse);
                  final houseFrontBytes =
                      _serverImages?.houseFrontPicture?.bytes ??
                          _matchingJobImages?.houseFront?.bytes ??
                          _applicationHouseFront?.bytes;
                  return OrderReferencePhotosStrip(
                    key: ValueKey('service_order_reference_photos_${order.id}'),
                    landmarkCardKey:
                        ValueKey('service_order_landmark_photo_${order.id}'),
                    houseFrontCardKey:
                        ValueKey('service_order_house_front_photo_${order.id}'),
                    landmarkValue: landmarkValue,
                    landmarkBytes: landmarkBytes,
                    houseFrontValue: houseFrontValue,
                    houseFrontBytes: houseFrontBytes,
                    isLoading: _loadingImages,
                    allowExternalNavigation: !isActionLocked,
                  );
                }(),
              ],
            )
          : null,
      /*
      timingBar: (order.isOpen || order.isTimingStarted)
          ? Watch((context) {
              final isBusy =
                  signals.busyTimingOrderIds.value.contains(order.id);
              final activeOrder = signals.activeStartedOrder.value;
              final activeJob = widget.jobsSignals?.activeStartedJob.value;
              final hasOtherActiveOrder =
                  (activeOrder != null && activeOrder.id != order.id) ||
                      activeJob != null;
              return WorkTimingBar(
                status: order.workTimingStatus,
                startTime: order.effectiveTimingStart,
                endTime: order.effectiveTimingEnd,
                sessionCount: order.clockSessionCount,
                isBusy: isBusy,
                hideStart: hasOtherActiveOrder,
                finishLabel: 'Stop',
                restartLabel: 'Start Again',
                accentColor: AppTheme.serviceOrderAccent,
      */
      /*
      // Gene - Nov, 28, 2026: Also check concurrent in-flight busyTiming IDs and display which active order is locking Start.
      timingBar: ((!order.isRescheduled || order.isTimingInProgress) &&
              (order.isOpen || order.isTimingStarted))
          ? Watch((context) {
              final isBusy =
                  signals.busyTimingOrderIds.value.contains(order.id);
              final activeOrder = signals.activeStartedOrder.value;
              final activeJob = widget.jobsSignals?.activeStartedJob.value;
              final hasOtherBusyJob =
                  widget.jobsSignals?.busyTimingJobIds.value.isNotEmpty ??
                      false;
              final hasOtherBusyOrder =
                  signals.busyTimingOrderIds.value.any((id) => id != order.id);
              final hasOtherActiveOrder =
                  (activeOrder != null && activeOrder.id != order.id) ||
                      activeJob != null ||
                      hasOtherBusyJob ||
                      hasOtherBusyOrder;
              final lockedHint = activeJob != null
                  ? 'Finish JO #${activeJob.id} first'
                  : (activeOrder != null && activeOrder.id != order.id)
                      ? 'Finish ${activeOrder.accountNumber} first'
                      : 'Finish active order first';
      */
      // Gene - Nov, 29, 2026: Only show timingBar for open Service Orders (never finished/history cards) and use safe SO code fallback in lockedHint.
      timingBar: (!widget.readOnly &&
              order.isOpen &&
              (!order.isRescheduled || order.isTimingInProgress))
          ? Watch((context) {
              final isBusy =
                  signals.busyTimingOrderIds.value.contains(order.id);
              final activeOrder = signals.activeStartedOrder.value;
              final activeJob = widget.jobsSignals?.activeStartedJob.value;
              final hasOtherBusyJob =
                  widget.jobsSignals?.busyTimingJobIds.value.isNotEmpty ??
                      false;
              final hasOtherBusyOrder =
                  signals.busyTimingOrderIds.value.any((id) => id != order.id);
              final hasOtherActiveOrder =
                  (activeOrder != null && activeOrder.id != order.id) ||
                      activeJob != null ||
                      hasOtherBusyJob ||
                      hasOtherBusyOrder;
              final activeOrderCode = activeOrder != null
                  ? (activeOrder.accountNumber.trim().isNotEmpty
                      ? activeOrder.accountNumber.trim()
                      : 'SO-${activeOrder.id.toString().padLeft(4, '0')}')
                  : '';
              final lockedHint = activeJob != null
                  ? 'Finish JO #${activeJob.id} first'
                  : (activeOrder != null && activeOrder.id != order.id)
                      ? 'Finish $activeOrderCode first'
                      : 'Finish active order first';
              // Gene - Dec, 14, 2026: include total clock time and tap-to-history sheet on SO card
              final clockSummary = signals.workClocks.orderSummaryFor(
                WorkClockEntityType.serviceOrder,
                order.id,
              );
              final soCode = 'SO-${order.id.toString().padLeft(4, '0')}';
              final acct = order.accountNumber.trim();
              final orderTitle = acct.isNotEmpty
                  ? '$soCode ($acct) · ${order.fullName}'
                  : '$soCode · ${order.fullName}';
              /*
              return WorkTimingBar(
                status: order.workTimingStatus,
                startTime: order.effectiveTimingStart,
                endTime: order.effectiveTimingEnd,
                sessionCount: order.clockSessionCount,
                isBusy: isBusy,
                hideStart: hasOtherActiveOrder,
                lockedHint: lockedHint,
              */
              return WorkTimingBar(
                status: order.workTimingStatus,
                startTime: order.effectiveTimingStart,
                endTime: order.effectiveTimingEnd,
                sessionCount: clockSummary.sessionCount > 0
                    ? clockSummary.sessionCount
                    : order.clockSessionCount,
                totalCompletedSeconds: clockSummary.totalCompletedSeconds,
                clockRecordKey:
                    ValueKey('service_order_clock_record_${order.id}'),
                onTapClockRecord: () {
                  signals.markOrderAsRead(order.id);
                  OrderClockHistorySheet.show(
                    context: context,
                    entityType: WorkClockEntityType.serviceOrder,
                    entityId: order.id,
                    orderTitle: orderTitle,
                    workClockSignals: signals.workClocks,
                    fallbackStartTime: order.effectiveTimingStart,
                    fallbackEndTime: order.effectiveTimingEnd,
                    fallbackTechnicianName: order.visitBy ?? order.assignedEmail,
                  );
                },
                isBusy: isBusy,
                hideStart: hasOtherActiveOrder,
                lockedHint: lockedHint,
                // Gene - Nov, 28, 2026: Use 'Finish' consistently on Service Order cards to match Job Orders.
                // finishLabel: 'Stop',
                finishLabel: 'Finish',
                restartLabel: 'Start Again',
                accentColor: AppTheme.serviceOrderAccent,
                startButtonKey:
                    ValueKey('service_order_start_button_${order.id}'),
                finishButtonKey:
                    ValueKey('service_order_finish_button_${order.id}'),
                finishedButtonKey:
                    ValueKey('service_order_finished_button_${order.id}'),
                onStart: () async {
                  signals.markOrderAsRead(order.id);
                  final warning = await signals.startOrder(
                    order,
                    hasOtherActiveOrder: hasOtherActiveOrder,
                  );
                  if (warning != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(warning),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                onFinish: () async {
                  signals.markOrderAsRead(order.id);
                  final warning = await signals.finishOrder(order);
                  if (warning != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(warning),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                // Gene - Dec, 14, 2026: show Rescheduled and Failed buttons beside Finish after Start
                trailingActions: (order.workTimingStatus ==
                            WorkTimingStatus.inProgress &&
                        order.isWorkUnlocked)
                    ? [
                        WorkStatusQuickActionButton(
                          key: ValueKey(
                              'service_order_reschedule_button_${order.id}'),
                          label: 'Rescheduled',
                          icon: Icons.event_repeat_rounded,
                          inkColor: AppTheme.warningInkOf(context),
                          borderColor:
                              AppTheme.warning.withValues(alpha: 0.5),
                          onPressed: isBusy
                              ? null
                              : () {
                                  signals.markOrderAsRead(order.id);
                                  _handleQuickStatusChange(
                                    context,
                                    order,
                                    initialVisitStatus: 'Rescheduled',
                                  );
                                },
                        ),
                        WorkStatusQuickActionButton(
                          key: ValueKey(
                              'service_order_failed_button_${order.id}'),
                          label: 'Failed',
                          icon: Icons.cancel_outlined,
                          inkColor: AppTheme.dangerInkOf(context),
                          borderColor:
                              AppTheme.danger.withValues(alpha: 0.5),
                          onPressed: isBusy
                              ? null
                              : () {
                                  signals.markOrderAsRead(order.id);
                                  _handleQuickStatusChange(
                                    context,
                                    order,
                                    initialVisitStatus: 'Failed',
                                  );
                                },
                        ),
                      ]
                    : const [],
              );
            })
          : null,
      /*
      actions: [
        StatusRailAction(
          key: ValueKey('so_action_navigate_${order.id}'),
          icon: Icons.navigation_rounded,
          label: 'Navigate',
          onTap: isTimingLocked
              ? null
              : () async {
                  signals.markOrderAsRead(order.id);
                  final latLng = order.latLng;
                  if (latLng != null) {
                    await MapNavigationService.navigateTo(
                      latLng,
                      label: order.fullName,
                      context: context,
                    );
                  } else {
                    final fullAddr =
                        '${order.address}${order.barangay != null ? ", ${order.barangay}" : ""}${order.city != null ? ", ${order.city}" : ""}, Philippines';
                    await MapNavigationService.navigateToAddress(
                      fullAddr,
                      context: context,
                    );
                  }
                },
        ),
        StatusRailAction(
          key: ValueKey('so_action_call_${order.id}'),
          icon: Icons.call_rounded,
          label: 'Call',
          onTap: (isTimingLocked || order.contactNumber.isEmpty)
              ? null
              : () async {
                  signals.markOrderAsRead(order.id);
                  final uri = Uri.parse('tel:${order.contactNumber}');
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri);
                  }
                },
        ),
        StatusRailAction(
          key: ValueKey('so_action_sms_${order.id}'),
          icon: Icons.sms_rounded,
          label: 'SMS',
          onTap: (isTimingLocked || order.contactNumber.trim().isEmpty)
              ? null
              : () async {
                  signals.markOrderAsRead(order.id);
                  final raw = order.contactNumber.trim();
                  final clean = raw.replaceAll(RegExp(r'[^0-9+]'), '');
                  final body =
                      'Good day ${order.fullName}, Switch Fiber Technician is arriving shortly for repair ticket $soCode.';
                  final uri = Uri(
                    scheme: 'sms',
                    path: clean.isNotEmpty ? clean : raw,
                    queryParameters: {'body': body},
                  );
                  try {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  } catch (_) {}
                },
        ),
        StatusRailAction(
          key: ValueKey('so_action_details_${order.id}'),
          icon: Icons.assignment_outlined,
          label: 'Details',
          onTap: isTimingLocked ? null : () => _openDetails(order),
        ),
      ],
      */
      actions: [
        StatusRailAction(
          key: ValueKey('so_action_navigate_${order.id}'),
          icon: Icons.navigation_rounded,
          label: 'Navigate',
          onTap: isActionLocked
              ? null
              : () async {
                  signals.markOrderAsRead(order.id);
                  final latLng = order.latLng;
                  if (latLng != null) {
                    await MapNavigationService.navigateTo(
                      latLng,
                      label: order.fullName,
                      context: context,
                    );
                  } else {
                    final fullAddr =
                        '${order.address}${order.barangay != null ? ", ${order.barangay}" : ""}${order.city != null ? ", ${order.city}" : ""}, Philippines';
                    await MapNavigationService.navigateToAddress(
                      fullAddr,
                      context: context,
                    );
                  }
                },
        ),
        StatusRailAction(
          key: ValueKey('so_action_call_${order.id}'),
          icon: Icons.call_rounded,
          label: 'Call',
          onTap: (isActionLocked || order.contactNumber.isEmpty)
              ? null
              : () async {
                  signals.markOrderAsRead(order.id);
                  final uri = Uri.parse('tel:${order.contactNumber}');
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri);
                  }
                },
        ),
        StatusRailAction(
          key: ValueKey('so_action_sms_${order.id}'),
          icon: Icons.sms_rounded,
          label: 'SMS',
          onTap: (isActionLocked || order.contactNumber.trim().isEmpty)
              ? null
              : () async {
                  signals.markOrderAsRead(order.id);
                  final raw = order.contactNumber.trim();
                  final clean = raw.replaceAll(RegExp(r'[^0-9+]'), '');
                  final body =
                      'Good day ${order.fullName}, Switch Fiber Technician is arriving shortly for repair ticket $soCode.';
                  final uri = Uri(
                    scheme: 'sms',
                    path: clean.isNotEmpty ? clean : raw,
                    queryParameters: {'body': body},
                  );
                  try {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  } catch (_) {}
                },
        ),
        StatusRailAction(
          key: ValueKey('so_action_details_${order.id}'),
          icon: Icons.assignment_outlined,
          label: 'Details',
          onTap: isActionLocked ? null : () => _openDetails(order),
        ),
      ],
    );
  }
}

class _ServiceDetailLine extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool mono;

/*
  const _ServiceDetailLine({
    required this.icon,
    required this.text,
    this.mono = false,
  });
*/
  // Gene - Dec, 12, 2026: accept key on _ServiceDetailLine for locked contact row assertions
  const _ServiceDetailLine({
    super.key,
    required this.icon,
    required this.text,
    this.mono = false,
  });

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.secondaryInkOf(context);
    final base = mono ? context.text.bodyLarge! : context.text.bodyMedium!;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 20, color: muted),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: base.copyWith(color: muted),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

// Gene - Nov, 29, 2026: Contact lines with Copy contact button matching Job Orders _ContactLines.
class _ServiceContactLines extends StatelessWidget {
  final String phone;
  final String email;
  final bool enabled;

  const _ServiceContactLines({
    required this.phone,
    required this.email,
    this.enabled = true,
  });

  /*
  @override
  Widget build(BuildContext context) {
    final copyText = [
      if (phone.isNotEmpty) phone,
      if (email.isNotEmpty) email,
    ].join(' · ');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (phone.isNotEmpty)
                _ServiceDetailLine(icon: Icons.call_outlined, text: phone),
              if (email.isNotEmpty)
                _ServiceDetailLine(
                    icon: Icons.alternate_email_rounded, text: email),
            ],
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Copy contact',
          icon: const Icon(Icons.copy_rounded, size: 20),
          onPressed: (!enabled || copyText.isEmpty)
              ? null
              : () {
                  Clipboard.setData(ClipboardData(text: copyText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Copied $copyText'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
        ),
      ],
    );
  }
  */
  /*
  // Gene - Nov, 29, 2026: Keep email full-width above 1.3x text scale so expanded ServiceOrderCard stays compact on 402dp viewports.
  @override
  Widget build(BuildContext context) {
    final copyText = [
      if (phone.isNotEmpty) phone,
      if (email.isNotEmpty) email,
    ].join(' · ');
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;

    Widget copyButton({bool compact = false}) => IconButton(
          tooltip: 'Copy contact',
          icon: const Icon(Icons.copy_rounded, size: 20),
          padding: compact ? EdgeInsets.zero : null,
          visualDensity: compact ? VisualDensity.compact : null,
          constraints: compact
              ? const BoxConstraints(minWidth: 28, minHeight: 28)
              : null,
          onPressed: (!enabled || copyText.isEmpty)
              ? null
              : () {
                  Clipboard.setData(ClipboardData(text: copyText));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Copied $copyText'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
        );

    if (scale > 1.3) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (phone.isNotEmpty)
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: _ServiceDetailLine(
                    icon: Icons.call_outlined,
                    text: phone,
                  ),
                ),
                copyButton(compact: true),
              ],
            ),
          if (email.isNotEmpty)
            phone.isEmpty
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: _ServiceDetailLine(
                          icon: Icons.alternate_email_rounded,
                          text: email,
                        ),
                      ),
                      copyButton(compact: true),
                    ],
                  )
                : _ServiceDetailLine(
                    icon: Icons.alternate_email_rounded,
                    text: email,
                  ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (phone.isNotEmpty)
                _ServiceDetailLine(icon: Icons.call_outlined, text: phone),
              if (email.isNotEmpty)
                _ServiceDetailLine(
                    icon: Icons.alternate_email_rounded, text: email),
            ],
          ),
        ),
        const SizedBox(width: 4),
        copyButton(),
      ],
    );
  }
  */
  // Gene - Nov, 29, 2026: Above 1.3x text scale use full-width tap-to-copy contact lines so 200% text never wraps onto extra lines and steals viewport space.
  @override
  Widget build(BuildContext context) {
    final copyText = [
      if (phone.isNotEmpty) phone,
      if (email.isNotEmpty) email,
    ].join(' · ');
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;

    final VoidCallback? onCopy = (!enabled || copyText.isEmpty)
        ? null
        : () {
            Clipboard.setData(ClipboardData(text: copyText));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Copied $copyText'),
                behavior: SnackBarBehavior.floating,
              ),
            );
          };

    final lines = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (phone.isNotEmpty)
          _ServiceDetailLine(icon: Icons.call_outlined, text: phone),
        if (email.isNotEmpty)
          _ServiceDetailLine(icon: Icons.alternate_email_rounded, text: email),
      ],
    );

    if (scale > 1.3) {
      return Tooltip(
        message: 'Copy contact',
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onCopy,
          child: lines,
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: lines),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Copy contact',
          icon: const Icon(Icons.copy_rounded, size: 20),
          onPressed: onCopy,
        ),
      ],
    );
  }
}
