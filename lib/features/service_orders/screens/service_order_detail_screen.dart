import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
// Gene - Nov, 25, 2026: Added services.dart, image_picker, AppConstants, SecureStorageService, StatusStamp, AuthSignals, and ServiceOrderImages/SitePhotosCard for full Repair Report & image sync.
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/draft_storage_service.dart';
import '../../../core/services/image_capture_service.dart';
import '../../../core/services/location_service.dart';
import '../../../core/services/map_navigation_service.dart';
import '../../../core/services/photo_storage_service.dart';
// Gene - Dec, 13, 2026: import online/offline port availability service for SO relocation port picker
import '../../../core/services/port_availability_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/utils/data_url.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/action_pair.dart';
import '../../../core/widgets/adaptive_dialogs.dart';
import '../../../core/widgets/status_stamp.dart';
import '../../../core/widgets/sticky_action_bar.dart';
// Gene - Nov, 25, 2026: Added WorkTimingLockBanner to communicate Start/Finish lock state on Service Order details.
import '../../../core/widgets/work_timing_bar.dart';
/*
// Gene - Nov, 26, 2026: Added WorkTimingEntry and OrderTimingHistoryCard for Service Order session history.
import '../../../core/database/models/work_timing_entry.dart';
import '../../diagnostics/screens/work_timing_history_screen.dart';
*/
// Gene - Dec, 13, 2026: import v15 WorkClock models, signals, and shared card
import '../../../core/database/models/work_clock_session.dart';
import '../../work_clocks/signals/work_clock_signals.dart';
import '../../work_clocks/widgets/work_clock_card.dart';
import '../../auth/signals/auth_signals.dart';
import '../../catalogs/models/catalog_model.dart';
import '../../catalogs/services/catalog_service.dart';
import '../../catalogs/widgets/router_model_picker.dart';
// Gene - Dec, 14, 2026: stop showing RADIUS PPPoE connection card on service orders
// import '../../diagnostics/widgets/radius_connection_card.dart';
import '../../jobs/signals/jobs_signals.dart';
import '../../lcp_nap/screens/lcp_nap_detail_screen.dart';
import '../../lcp_nap/services/nap_port_occupancy.dart';
import '../../lcp_nap/signals/lcp_nap_signals.dart';
import '../../reports/widgets/photo_capture_tile.dart';
import '../../reports/widgets/signature_pad.dart';
import '../../toolkit/services/bom_handoff_service.dart';
import '../../../core/widgets/material_counter_row.dart';
import '../../../core/widgets/searchable_picker_sheet.dart';
import '../../../core/widgets/serial_scanner_sheet.dart';
import '../../inventory/models/inventory_models.dart';
import '../../inventory/repositories/inventory_repository.dart';
import '../../inventory/widgets/sku_material_picker_sheet.dart';
import '../../inventory/widgets/van_serial_match_badge.dart';
import '../models/service_order_images_model.dart';
import '../models/service_order_model.dart';
import '../signals/service_orders_signals.dart';
import '../widgets/service_order_site_photos_card.dart';
// Gene - Nov, 29, 2026: Added ServiceOrderStatusChangeSheet for Job Order Rescheduled/Status parity.
import '../widgets/service_order_status_change_sheet.dart';
// Gene - Dec, 13, 2026: import TeamsSignals and AssignedToSection for v14 SO detail assignees card
import '../../teams/signals/teams_signals.dart';
import '../../teams/widgets/assignment_widgets.dart';

/// Detailed view and completion form for a Service Order (repair, swap, pullout).
/*
class ServiceOrderDetailScreen extends StatefulWidget {
  final int orderId;
  final ServiceOrdersSignals signals;
  final Future<String?> Function(BuildContext context)? scanBarcode;
  // Gene - Nov, 25, 2026: Optional injectable image picker for deterministic widget testing.
  final Future<String?> Function(ImageSource source)? pickImage;
  // Gene - Nov, 23, 2026: Optional LcpNapSignals and JobsSignals to allow deep linking from repair ticket to assigned NAP pole.
  final LcpNapSignals? lcpNapSignals;
  final JobsSignals? jobsSignals;

  const ServiceOrderDetailScreen({
    super.key,
    required this.orderId,
    required this.signals,
    this.scanBarcode,
    this.pickImage,
    this.lcpNapSignals,
    this.jobsSignals,
  });
*/
// Gene - Nov, 29, 2026: Added readOnly, automaticallyImplyLeading, and initialOrder parameters matching JobOrderDetailScreen.
class ServiceOrderDetailScreen extends StatefulWidget {
  final int orderId;
  final ServiceOrdersSignals signals;
  final Future<String?> Function(BuildContext context)? scanBarcode;
  final Future<String?> Function(ImageSource source)? pickImage;
  final LcpNapSignals? lcpNapSignals;
  final JobsSignals? jobsSignals;
  final TeamsSignals? teamsSignals;
  final WorkClockSignals? workClockSignals;
  final bool readOnly;
  final bool automaticallyImplyLeading;
  final ServiceOrderDto? initialOrder;
  // Gene - Dec, 13, 2026: optional injectable PortAvailabilityService for tests
  final PortAvailabilityService? portAvailabilityService;

  const ServiceOrderDetailScreen({
    super.key,
    required this.orderId,
    required this.signals,
    this.scanBarcode,
    this.pickImage,
    this.lcpNapSignals,
    this.jobsSignals,
    this.teamsSignals,
    this.workClockSignals,
    this.readOnly = false,
    this.automaticallyImplyLeading = true,
    this.initialOrder,
    this.portAvailabilityService,
  });

  @override
  State<ServiceOrderDetailScreen> createState() =>
      _ServiceOrderDetailScreenState();
}

class _ServiceOrderDetailScreenState extends State<ServiceOrderDetailScreen> {
  final _formKey = GlobalKey<FormState>();
  final _signatureController = SignaturePadController();
  // Gene - Nov, 29, 2026: Key to ensure the signature card stays scrolled into view when unlocked.
  final _signatureCardKey = GlobalKey();
  // Gene - Dec, 14, 2026: scroll keys for incomplete required sections before Complete
  final _hardwareSwapCardKey = GlobalKey();
  final _repairReportCardKey = GlobalKey();
  final _photosCardKey = GlobalKey();

  late final TextEditingController _remarksController;
  late final TextEditingController _newSnController;
  late final TextEditingController _pulloutSnController;
  late final TextEditingController _pulloutRemarksController;
  // Gene - Nov, 25, 2026: Added structured Repair Report controllers & state (crew, repair category, service charge, pullout model/CPE, plant reassignment, and separate 4th photo slot).
  late final TextEditingController _visitWithOthersController;
  late final TextEditingController _serviceChargeController;
  late final TextEditingController _pulloutCpeSnController;
  late final TextEditingController _connectionRemarksController;
  late final TextEditingController _newVlanController;

  String? _selectedRouterModel;
  String? _pulloutRouterModel;
  String _visitStatus = 'Done';
  String? _repairCategory;
  String? _visitBy;
  String? _visitWith;
  String? _newLcp;
  String? _newNap;
  String? _newPort;
  String? _newPlan;
  bool _plantReassignmentExpanded = false;
  /*
  late final DateTime _reportStartedAt;
  */
  // Gene - Dec, 13, 2026: cached port occupancy and initial relocation values so unrelated edits never block
  BoxPortAvailability? _newBoxAvailability;
  bool _loadingNewPortAvailability = false;
  int _newAvailabilityEpoch = 0;
  String? _initialNewLcp;
  String? _initialNewNap;
  String? _initialNewPort;

  PortAvailabilityService get _portService =>
      widget.portAvailabilityService ?? PortAvailabilityService.instance;

  String _effectiveNewLcp(ServiceOrderDto? order) =>
      _newLcp?.trim().isNotEmpty == true
          ? _newLcp!.trim()
          : (order?.lcp?.trim() ?? '');

  String _effectiveNewNap(ServiceOrderDto? order) =>
      _newNap?.trim().isNotEmpty == true
          ? _newNap!.trim()
          : (order?.nap?.trim() ?? '');

  Future<void> _refreshNewBoxAvailability(
    ServiceOrderDto? order, {
    bool resetIfInvalid = false,
  }) async {
    final targetLcp = _effectiveNewLcp(order);
    final targetNap = _effectiveNewNap(order);
    if (targetLcp.isEmpty || targetNap.isEmpty) {
      if (mounted) {
        setState(() {
          _newBoxAvailability = null;
          _loadingNewPortAvailability = false;
        });
      }
      return;
    }
    final epoch = ++_newAvailabilityEpoch;
    if (mounted) {
      setState(() => _loadingNewPortAvailability = true);
    }
    try {
      /*
      final result = await _portService.getPortsForBox(
        lcp: targetLcp,
        nap: targetNap,
      );
      */
      // Gene - Dec, 13, 2026: exclude this SO from local order port checks while keeping used_ports active
      final result = await _portService.getPortsForBox(
        lcp: targetLcp,
        nap: targetNap,
        excludeServiceOrderId: order?.id,
      );
      if (!mounted || epoch != _newAvailabilityEpoch) return;
      var clearedPort = false;
      if (resetIfInvalid &&
          result != null &&
          _newPort?.trim().isNotEmpty == true) {
        final matched = result.findPort(_newPort);
        if (matched == null || matched.disabled) {
          clearedPort = true;
        }
      }
      setState(() {
        if (clearedPort) _newPort = null;
        _newBoxAvailability = result;
        _loadingNewPortAvailability = false;
      });
      if (clearedPort) _markDirtyAndSave();
    } catch (_) {
      if (!mounted || epoch != _newAvailabilityEpoch) return;
      setState(() => _loadingNewPortAvailability = false);
    }
  }

  List<RouterDto> _availableRouters = CatalogService.fallbackRouters;
  List<String> _availableTechnicians = CatalogService.fallbackTechnicians;
  List<LcpOptionDto> _availableLcps = CatalogService.fallbackLcps;
  List<NapDto> _availableNaps = CatalogService.fallbackNaps;
  List<PortDto> _availablePorts = CatalogService.fallbackPorts;
  List<PlanDto> _availablePlans = CatalogService.fallbackPlans;

  /*
  // Materials Counters
  int _dropCableMeters = 0;
  int _fastConnectors = 0;
  int _sClamps = 0;
  */
  // Gene - Nov, 23, 2026: Dynamic catalog materials map, lockable signature pad toggle, and quick-remark helpers for Repairs parity.
  Map<String, int> _materialsUsed = <String, int>{};
  List<String> _availableMaterials =
      List<String>.from(CatalogService.fallbackMaterials);
  bool _isSignaturePadActive = false;

  // Gene - Dec, 17, 2026: v16 inventory catalog, team van balances, SKU bindings, and replacement SN van match
  List<InvCategoryDto> _invCategories = const [];
  List<InvItemDto> _invConsumableItems = const [];
  Map<int, double> _teamStockByItemId = const {};
  final Map<String, InvItemDto> _selectedSkusByLabel = {};
  TeamSerializedUnitDto? _matchedNewSerialUnit;
  int _newSerialMatchEpoch = 0;

  // Photos (Data URLs or local file paths; '' indicates explicit removal)
  String? _photo1;
  String? _photo2;
  String? _photo3;
  // Gene - Dec, 14, 2026: add _photo4 state for SO Speed Test upload
  String? _photo4;
  String? _houseFrontPhoto;
  ServiceOrderImagesDto? _serverImages;

  bool _isSubmitting = false;

  // Gene - Nov, 23, 2026: Added draft auto-save, signature restoration, and PopScope unsaved-changes guard.
  bool _hasUnsavedChanges = false;
  bool _draftRestored = false;
  bool _isApplyingProgrammaticText = false;
  Timer? _draftDebounce;
  String? _draftSignature;
  bool _signatureCleared = false;

  /*
  static const List<String> _visitStatusOptions = [
    'In Progress',
    'Done',
    'Pending',
    'Reschedule',
  ];
  */
  // Gene - Dec, 14, 2026: add Failed option to Service Order Visit Status chips
  static const List<String> _visitStatusOptions = [
    'In Progress',
    'Done',
    'Pending',
    'Reschedule',
    'Failed',
  ];

  /*
  static const List<String> _repairCategoryOptions = [
    'Resplice',
    'Replace Patch Cord',
    'Fiber Relaying',
    'Replace Router',
    'Transfer LCP / NAP / PORT',
    'Relocate Router',
    'Update VLAN',
    'Reboot/Reconfig Router',
    'Migrate',
    'Pullout',
    'Retain',
    'Reconfig',
    'Others',
  ];
  */
  // Gene - Dec, 14, 2026: use Change Modem in repair category picker
  static const List<String> _repairCategoryOptions = [
    'Resplice',
    'Replace Patch Cord',
    'Fiber Relaying',
    'Change Modem',
    'Transfer LCP / NAP / PORT',
    'Relocate Router',
    'Update VLAN',
    'Reboot/Reconfig Router',
    'Migrate',
    'Pullout',
    'Retain',
    'Reconfig',
    'Others',
  ];

  // Gene - Dec, 14, 2026: show Plant / Plan Reassignment only for Transfer LCP / NAP categories
  static bool _isTransferLcpNapCategory(String? category) {
    final clean = (category ?? '').trim().toLowerCase();
    if (clean.isEmpty) return false;
    return clean.contains('transfer') &&
        (clean.contains('lcp') || clean.contains('nap'));
  }

  // Gene - Dec, 14, 2026: show Hardware Swap card only for Change Modem / Replace Router categories
  static bool _isChangeModemCategory(String? category) {
    final clean = (category ?? '').trim().toLowerCase();
    if (clean.isEmpty) return false;
    return clean.contains('change modem') ||
        clean.contains('replace modem') ||
        clean.contains('replace router');
  }

  // Gene - Dec, 14, 2026: show retrieve modem and pullout fields only for Pullout repair category
  static bool _isPulloutCategory(String? category) {
    final clean = (category ?? '').trim().toLowerCase();
    if (clean.isEmpty) return false;
    return clean.contains('pullout') || clean.contains('pull out');
  }

  // Gene - Dec, 15, 2026: show New LCP/NAP/Port and New Modem Serial for Retain repair category
  static bool _isRetainCategory(String? category) {
    final clean = (category ?? '').trim().toLowerCase();
    if (clean.isEmpty) return false;
    return clean == 'retain' || clean.startsWith('retain ');
  }

  static bool _showsPlantReassignment(String? category) =>
      _isTransferLcpNapCategory(category) || _isRetainCategory(category);

  static bool _showsNewModemFields(String? category) =>
      _isChangeModemCategory(category) || _isRetainCategory(category);

  static String _todayIsoDate() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  /*
  static String _normalizeVisitStatus(String? raw) {
    final clean = raw?.trim() ?? '';
    if (clean.isEmpty) return 'Done';
    for (final opt in _visitStatusOptions) {
      if (opt.toLowerCase() == clean.toLowerCase()) return opt;
    }
    if (clean.toLowerCase() == 'inprogress') return 'In Progress';
    return 'Done';
  }
  */
  // Gene - Nov, 29, 2026: Preserve Reschedule/Rescheduled when normalizing Service Order visitStatus.
  /*
  static String _normalizeVisitStatus(String? raw) {
    final clean = raw?.trim() ?? '';
    if (clean.isEmpty) return 'Done';
    if (clean.toLowerCase().startsWith('reschedule')) return 'Reschedule';
    for (final opt in _visitStatusOptions) {
      if (opt.toLowerCase() == clean.toLowerCase()) return opt;
    }
    if (clean.toLowerCase() == 'inprogress') return 'In Progress';
    return 'Done';
  }
  */
  // Gene - Dec, 14, 2026: preserve Failed when normalizing SO visitStatus
  static String _normalizeVisitStatus(String? raw) {
    final clean = raw?.trim() ?? '';
    if (clean.isEmpty) return 'Done';
    if (clean.toLowerCase().startsWith('reschedule')) return 'Reschedule';
    if (clean.toLowerCase() == 'failed') return 'Failed';
    for (final opt in _visitStatusOptions) {
      if (opt.toLowerCase() == clean.toLowerCase()) return opt;
    }
    if (clean.toLowerCase() == 'inprogress') return 'In Progress';
    return 'Done';
  }

  /*
  static String? _initialRepairCategory(ServiceOrderDto? order) {
    if (order == null) return null;
    final existing = order.repairCategory?.trim();
    if (existing != null && existing.isNotEmpty) return existing;
    final concern = order.concern.trim();
    if (concern.isNotEmpty) return concern;
    return null;
  }
  */
  // Gene - Dec, 2, 2026: ignore backend-generated 14-digit repairCategory IDs so UI falls back to concern
  /*
  static String? _initialRepairCategory(ServiceOrderDto? order) {
    if (order == null) return null;
    final existing = order.repairCategory?.trim();
    if (existing != null &&
        existing.isNotEmpty &&
        !RegExp(r'^\d{10,}$').hasMatch(existing)) {
      return existing;
    }
    final concern = order.concern.trim();
    if (concern.isNotEmpty) return concern;
    return null;
  }
  */
  // Gene - Dec, 18, 2026: keep Repair Category empty when unset, except auto-selecting Pullout when Concern indicates Pullout
  static String? _initialRepairCategory(ServiceOrderDto? order) {
    if (order == null) return null;
    final existing = order.repairCategory?.trim();
    if (existing != null &&
        existing.isNotEmpty &&
        !RegExp(r'^\d{10,}$').hasMatch(existing)) {
      return existing;
    }
    if (_isPulloutCategory(order.concern)) {
      return 'Pullout';
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final order = _findOrder();
    /*
    _reportStartedAt = order?.startTimestamp ?? DateTime.now();
    */
    // Gene - Dec, 18, 2026: fall back to pulloutRemarks on Pullout orders when visitRemarks is blank
    /*
    _remarksController = TextEditingController(text: order?.visitRemarks ?? '');
    */
    final initialCategory = _initialRepairCategory(order);
    final initialVisitRemarks = order?.visitRemarks ?? '';
    final seededRemarks = initialVisitRemarks.trim().isEmpty &&
            _isPulloutCategory(initialCategory) &&
            (order?.pulloutRemarks?.trim().isNotEmpty == true)
        ? order!.pulloutRemarks!
        : initialVisitRemarks;
    _remarksController = TextEditingController(text: seededRemarks);
    _newSnController =
        TextEditingController(text: order?.newRouterModemSN ?? '');
    _pulloutSnController = TextEditingController(
        text: order?.pulloutRouterModelSN ?? order?.routerModemSN ?? '');
    _pulloutRemarksController =
        TextEditingController(text: order?.pulloutRemarks ?? '');
    _visitWithOthersController =
        TextEditingController(text: order?.visitWithOthers ?? '');
    _serviceChargeController = TextEditingController(
      text: (order != null && order.serviceCharge > 0)
          ? (order.serviceCharge == order.serviceCharge.roundToDouble()
              ? order.serviceCharge.toInt().toString()
              : order.serviceCharge.toStringAsFixed(2))
          : '',
    );
    _pulloutCpeSnController =
        TextEditingController(text: order?.pulloutCPESN ?? '');
    _connectionRemarksController =
        TextEditingController(text: order?.connectionRemarks ?? '');
    _newVlanController = TextEditingController(text: order?.newVLAN ?? '');

    // Materials & report prefill
    if (order != null) {
      /*
      _dropCableMeters = order.materialsUsed['Drop Cable (m)'] ?? 0;
      _fastConnectors = order.materialsUsed['SC/APC Fast Connector'] ?? 0;
      _sClamps = order.materialsUsed['S-Clamp'] ?? 0;
      */
      _materialsUsed = {
        for (final entry in order.materialsUsed.entries)
          if (entry.value > 0) entry.key: entry.value,
      };
      /*
      _photo1 = order.image1;
      _photo2 = order.image2;
      _photo3 = order.houseFrontPicture ?? order.image3;
      */
      // Gene - Nov, 25, 2026: Keep image3 and houseFrontPicture as independent photo slots.
      _photo1 = order.image1;
      _photo2 = order.image2;
      _photo3 = order.image3;
      _photo4 = order.image4;
      _houseFrontPhoto = order.houseFrontPicture;

      _visitStatus = _normalizeVisitStatus(order.visitStatus);
      _repairCategory = _initialRepairCategory(order);
      _visitBy = order.visitBy?.trim().isNotEmpty == true
          ? order.visitBy!.trim()
          : (AuthSignals.instance.currentUser.value?.fullName ??
              widget.signals.technicianEmail.value);
      _visitWith = order.visitWith?.trim().isNotEmpty == true &&
              order.visitWith!.trim().toLowerCase() != 'none'
          ? order.visitWith!.trim()
          : null;
      _pulloutRouterModel = order.pulloutRouterModel?.trim().isNotEmpty == true
          ? order.pulloutRouterModel!.trim()
          : null;
      _newLcp = order.newLCP?.trim().isNotEmpty == true ? order.newLCP : null;
      _newNap = order.newNAP?.trim().isNotEmpty == true ? order.newNAP : null;
      _newPort =
          order.newPORT?.trim().isNotEmpty == true ? order.newPORT : null;
      _newPlan =
          order.newPLAN?.trim().isNotEmpty == true ? order.newPLAN : null;
      _initialNewLcp = _newLcp;
      _initialNewNap = _newNap;
      _initialNewPort = _newPort;

      /*
      final catLower = (_repairCategory ?? order.concern).toLowerCase();
      _plantReassignmentExpanded = _newLcp != null ||
          _newNap != null ||
          _newPort != null ||
          _newVlanController.text.trim().isNotEmpty ||
          _newPlan != null ||
          catLower.contains('transfer') ||
          catLower.contains('relocat') ||
          catLower.contains('vlan') ||
          catLower.contains('migrat');
      */
      /*
      // Gene - Dec, 14, 2026: expand Plant / Plan Reassignment only when repair category is Transfer LCP / NAP
      _plantReassignmentExpanded = _isTransferLcpNapCategory(_repairCategory);
      */
      // Gene - Dec, 15, 2026: auto-expand Plant / Plan Reassignment for Transfer LCP/NAP and Retain
      _plantReassignmentExpanded = _showsPlantReassignment(_repairCategory);
    }

    // Show what is on file straight away; the catalog request that follows
    // can take seconds on a poor link and must not leave the model blank
    // or overwrite a choice made while it was in flight.
    _selectedRouterModel = _initialRouterModel(_availableRouters);
    _loadCatalog();
    unawaited(_loadServerImages());
    /*
    unawaited(_restoreVisitWithForToday());

    _remarksController.addListener(_onDraftControllerEdited);
    _newSnController.addListener(_onDraftControllerEdited);
    _pulloutSnController.addListener(_onDraftControllerEdited);
    _pulloutRemarksController.addListener(_onDraftControllerEdited);
    _visitWithOthersController.addListener(_onDraftControllerEdited);
    _serviceChargeController.addListener(_onDraftControllerEdited);
    _pulloutCpeSnController.addListener(_onDraftControllerEdited);
    _connectionRemarksController.addListener(_onDraftControllerEdited);
    _newVlanController.addListener(_onDraftControllerEdited);
    _signatureController.addListener(_onDraftControllerEdited);
    unawaited(_restoreDraftIfAny());

    // Gene - Nov, 20, 2026: Ensure opening ServiceOrderDetailScreen directly marks the order as read safely after the current frame.
    if (!widget.signals.isOrderReadPeek(widget.orderId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.signals.markOrderAsRead(widget.orderId);
      });
    }
  }

  ServiceOrderDto? _findOrder() {
    return widget.signals.allOrders.value
        .where((o) => o.id == widget.orderId)
        .firstOrNull;
  }
  */
    // Gene - Nov, 29, 2026: Skip draft restore & read-marking when opened in readOnly/Rescheduled/Finished view-only mode, and fall back to initialOrder when opened from SQLite history.
    final initialViewOnly = widget.readOnly ||
        (order != null && (order.isHistory || order.isRescheduled));
    if (!initialViewOnly) {
      unawaited(_restoreVisitWithForToday());
    }
    if (!widget.readOnly &&
        order != null &&
        _effectiveNewLcp(order).isNotEmpty &&
        _effectiveNewNap(order).isNotEmpty) {
      unawaited(_portService.refreshUsedPorts());
      unawaited(_refreshNewBoxAvailability(order, resetIfInvalid: false));
    }

    _remarksController.addListener(_onDraftControllerEdited);
    _newSnController.addListener(_onDraftControllerEdited);
    _pulloutSnController.addListener(_onDraftControllerEdited);
    _pulloutRemarksController.addListener(_onDraftControllerEdited);
    _visitWithOthersController.addListener(_onDraftControllerEdited);
    _serviceChargeController.addListener(_onDraftControllerEdited);
    _pulloutCpeSnController.addListener(_onDraftControllerEdited);
    _connectionRemarksController.addListener(_onDraftControllerEdited);
    _newVlanController.addListener(_onDraftControllerEdited);
    _signatureController.addListener(_onDraftControllerEdited);
    if (!initialViewOnly) {
      unawaited(_restoreDraftIfAny());
    }

    if (!widget.readOnly && !widget.signals.isOrderReadPeek(widget.orderId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.signals.markOrderAsRead(widget.orderId);
      });
    }
  }

  ServiceOrderDto? _findOrder() {
    return widget.signals.allOrders.value
            .where((o) => o.id == widget.orderId)
            .firstOrNull ??
        widget.initialOrder;
  }

  /*
  Future<void> _loadCatalog() async {
    final routers = await CatalogService.instance.getRouters();
    if (!mounted) return;
    setState(() {
      _availableRouters = routers;
      if (_selectedRouterModel?.trim().isNotEmpty != true) {
        _selectedRouterModel = _initialRouterModel(routers);
      }
    });
  }
  */
  /*
  // Gene - Nov, 23, 2026: Load both routers and dynamic inventory materials from CatalogService.
  Future<void> _loadCatalog() async {
    final results = await Future.wait([
      CatalogService.instance.getRouters(),
      CatalogService.instance.getMaterials(),
    ]);
    if (!mounted) return;
    final routers = results[0] as List<RouterDto>;
    final materials = results[1] as List<String>;
    setState(() {
      _availableRouters = routers;
      _availableMaterials = materials;
      if (_selectedRouterModel?.trim().isNotEmpty != true) {
        _selectedRouterModel = _initialRouterModel(routers);
      }
    });
  }
  */
  // Gene - Nov, 25, 2026: Load routers, materials, technicians, LCPs, NAPs, ports, and plans concurrently for the Repair Report form.
  Future<void> _loadCatalog() async {
    final results = await Future.wait([
      CatalogService.instance.getRouters(),
      CatalogService.instance.getMaterials(),
      CatalogService.instance.getTechnicians(),
      CatalogService.instance.getLcps(),
      CatalogService.instance.getNaps(),
      CatalogService.instance.getPorts(),
      CatalogService.instance.getPlans(),
    ]);
    if (!mounted) return;
    final routers = results[0] as List<RouterDto>;
    final materials = results[1] as List<String>;
    final techs = results[2] as List<String>;
    final lcps = results[3] as List<LcpOptionDto>;
    final naps = results[4] as List<NapDto>;
    final ports = results[5] as List<PortDto>;
    final plans = results[6] as List<PlanDto>;
    setState(() {
      _availableRouters = routers;
      _availableMaterials = materials;
      _availableTechnicians = techs;
      _availableLcps = lcps;
      _availableNaps = naps;
      _availablePorts = ports;
      _availablePlans = plans;
      if (_selectedRouterModel?.trim().isNotEmpty != true) {
        _selectedRouterModel = _initialRouterModel(routers);
      }
    });
    await _loadInventoryV2();
  }

  InventoryRepository? _safeInventoryRepo() {
    try {
      return widget.signals.dao?.database.inventoryRepository;
    } catch (_) {
      return null;
    }
  }

  Set<int> _resolveTeamIds(ServiceOrderDto? order) {
    final ids = <int>{};
    final user = AuthSignals.instance.currentUser.value;
    if (user != null) {
      for (final t in user.teams) {
        if (t.id > 0) ids.add(t.id);
      }
    }
    if (order?.assignedTeamId != null && order!.assignedTeamId! > 0) {
      ids.add(order.assignedTeamId!);
    }
    return ids;
  }

  Future<void> _loadInventoryV2() async {
    final repo = _safeInventoryRepo();
    if (repo == null) return;
    final order = _findOrder();
    try {
      final teamIds = _resolveTeamIds(order);
      final results = await Future.wait([
        repo.getCategories(),
        repo.getFieldItems(includeOsp: true),
        repo.getTeamStockMap(teamIds: teamIds),
      ]);
      if (!mounted) return;
      final cats = results[0] as List<InvCategoryDto>;
      final items = results[1] as List<InvItemDto>;
      final stockMap = results[2] as Map<int, double>;

      if (order != null && items.isNotEmpty) {
        final byId = {for (final i in items) i.id: i};
        final existingLines =
            await repo.getOrderMaterials('SERVICE_ORDER', order.id);
        if (!mounted) return;
        for (final line in existingLines) {
          if (line.actionType != 'CONSUMED') continue;
          final matched = byId[line.itemId];
          if (matched != null) {
            _selectedSkusByLabel[matched.shortDisplayName] = matched;
            if (_materialsUsed.isEmpty &&
                !_hasUnsavedChanges &&
                !_draftRestored &&
                line.quantityInput > 0) {
              _materialsUsed[matched.shortDisplayName] =
                  line.quantityInput.round();
            }
          }
        }
      }

      setState(() {
        _invCategories = cats;
        _invConsumableItems = items;
        _teamStockByItemId = stockMap;
      });
      await _checkNewSerialVanMatch(
        _newSnController.text,
        allowAutoSelectModel: false,
      );
    } catch (_) {}
  }

  Future<void> _checkNewSerialVanMatch(
    String rawSerial, {
    bool allowAutoSelectModel = true,
  }) async {
    final repo = _safeInventoryRepo();
    final clean = rawSerial.trim();
    final epoch = ++_newSerialMatchEpoch;
    if (repo == null || clean.isEmpty) {
      if (mounted && _matchedNewSerialUnit != null) {
        setState(() => _matchedNewSerialUnit = null);
      }
      return;
    }
    try {
      final matched = await repo.matchSerializedUnit(clean);
      if (!mounted || epoch != _newSerialMatchEpoch) return;
      setState(() => _matchedNewSerialUnit = matched);
      if (matched != null && allowAutoSelectModel && matched.routerId != null) {
        for (final router in _availableRouters) {
          if (router.id == matched.routerId) {
            setState(() => _selectedRouterModel = router.compactName);
            break;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _persistServiceOrderMaterials(
    ServiceOrderDto order,
    Map<String, int> materials,
  ) async {
    final repo = _safeInventoryRepo();
    if (repo == null) return;
    try {
      final isPullout = _isPulloutCategory(_repairCategory);
      final existing = await repo.getOrderMaterials('SERVICE_ORDER', order.id);
      final drafts = isPullout
          ? <OrderMaterialDraft>[]
          : await repo.buildConsumableDrafts(
              materialsUsed: materials,
              selectedSkusByLabel: _selectedSkusByLabel,
              fallbackItems: _invConsumableItems,
            );
      final allSerialized = await repo.getSerializedItems();

      Future<InvItemDto?> resolveSerialItem(
        String serial, {
        String? modelHint,
      }) async {
        final matchedSerial = await repo.matchSerializedUnit(serial);
        if (matchedSerial != null) {
          final found = allSerialized
              .where((i) => i.id == matchedSerial.itemId)
              .firstOrNull;
          if (found != null) return found;
        }
        final resolved =
            await repo.resolveSerializedItemForRouterModel(modelHint);
        if (resolved != null) return resolved;
        return null;
      }

      if (!isPullout) {
        final newSn = _newSnController.text.trim();
        if (newSn.isNotEmpty) {
          final newItem = await resolveSerialItem(
            newSn,
            modelHint: _selectedRouterModel,
          );
          if (newItem != null) {
            drafts.add(
              OrderMaterialDraft(
                itemId: newItem.id,
                displayName: newItem.shortDisplayName,
                quantityInput: 1,
                inputUnit: 'PCS',
                serialNumber: newSn,
                actionType: 'INSTALLED',
              ),
            );
          }
        }
      }

      if (isPullout || _isChangeModemCategory(_repairCategory)) {
        final pulloutRemarks = isPullout
            ? _remarksController.text.trim()
            : _pulloutRemarksController.text.trim();
        final seenPulloutSns = <String>{};
        for (final rawSn in [
          _pulloutSnController.text.trim(),
          _pulloutCpeSnController.text.trim(),
        ]) {
          if (rawSn.isEmpty) continue;
          final upper = rawSn.toUpperCase();
          if (!seenPulloutSns.add(upper)) continue;
          var pullItem = await resolveSerialItem(
            rawSn,
            modelHint: _pulloutRouterModel ??
                order.pulloutRouterModel ??
                order.routerModel,
          );
          pullItem ??= allSerialized.firstOrNull;
          if (pullItem != null) {
            drafts.add(
              OrderMaterialDraft(
                itemId: pullItem.id,
                displayName: pullItem.shortDisplayName,
                quantityInput: 1,
                inputUnit: 'PCS',
                serialNumber: rawSn,
                actionType: 'PULLED_OUT',
                remarks: pulloutRemarks.isNotEmpty ? pulloutRemarks : null,
              ),
            );
          }
        }
      }

      if (drafts.isEmpty && existing.isEmpty) return;

      final user = AuthSignals.instance.currentUser.value;
      await repo.saveOrderMaterials(
        entityType: 'SERVICE_ORDER',
        entityId: order.id,
        drafts: drafts,
        teamId: order.assignedTeamId,
        recordedByUserId: user?.effectiveNumericUserId,
        recordedByEmail: widget.signals.technicianEmail.value,
      );
    } catch (_) {}
  }

  Future<void> _loadServerImages() async {
    try {
      final imgs = await widget.signals.getServiceOrderImages(widget.orderId);
      if (mounted && imgs != null) {
        setState(() => _serverImages = imgs);
      }
    } catch (_) {}
  }

  Future<void> _restoreVisitWithForToday() async {
    if (_visitWith != null && _visitWith!.trim().isNotEmpty) return;
    try {
      final storedDate = await SecureStorageService.instance
          .read(AppConstants.keyLastVisitWithDate);
      final storedPartner = await SecureStorageService.instance
          .read(AppConstants.keyLastVisitWith);
      if (!mounted || _draftRestored) return;
      if (_visitWith == null &&
          storedDate == _todayIsoDate() &&
          storedPartner != null &&
          storedPartner.trim().isNotEmpty) {
        setState(() => _visitWith = storedPartner.trim());
      }
    } catch (_) {}
  }

  Future<void> _persistVisitWithForToday(String? val) async {
    try {
      await SecureStorageService.instance.write(
        AppConstants.keyLastVisitWith,
        val?.trim() ?? '',
      );
      await SecureStorageService.instance.write(
        AppConstants.keyLastVisitWithDate,
        _todayIsoDate(),
      );
    } catch (_) {}
  }

  /// The stored model when the order has one, else the first approved model.
  ///
  /// The server sends `''` rather than null for "no model yet"; taken as-is
  /// that blank became the dropdown's value, matched none of its items, and
  /// the whole detail screen failed to build (the red screen on every tap).
  String? _initialRouterModel(List<RouterDto> routers) {
    final stored = _findOrder()?.routerModel?.trim();
    if (stored != null && stored.isNotEmpty) return stored;
    return routers.isNotEmpty ? routers.first.compactName : null;
  }

  /*
  @override
  void dispose() {
    _signatureController.dispose();
    _remarksController.dispose();
    _newSnController.dispose();
    _pulloutSnController.dispose();
    _pulloutRemarksController.dispose();
    super.dispose();
  }
  */
  // Gene - Nov, 23, 2026: Cancel draft debounce, remove listeners, and add draft save/restore/discard helpers.
  @override
  void dispose() {
    _draftDebounce?.cancel();
    _remarksController.removeListener(_onDraftControllerEdited);
    _newSnController.removeListener(_onDraftControllerEdited);
    _pulloutSnController.removeListener(_onDraftControllerEdited);
    _pulloutRemarksController.removeListener(_onDraftControllerEdited);
    _visitWithOthersController.removeListener(_onDraftControllerEdited);
    _serviceChargeController.removeListener(_onDraftControllerEdited);
    _pulloutCpeSnController.removeListener(_onDraftControllerEdited);
    _connectionRemarksController.removeListener(_onDraftControllerEdited);
    _newVlanController.removeListener(_onDraftControllerEdited);
    _signatureController.removeListener(_onDraftControllerEdited);
    _signatureController.dispose();
    _remarksController.dispose();
    _newSnController.dispose();
    _pulloutSnController.dispose();
    _pulloutRemarksController.dispose();
    _visitWithOthersController.dispose();
    _serviceChargeController.dispose();
    _pulloutCpeSnController.dispose();
    _connectionRemarksController.dispose();
    _newVlanController.dispose();
    super.dispose();
  }

  String get _draftKey => 'service_order_${widget.orderId}';

  void _onDraftControllerEdited() {
    if (_isApplyingProgrammaticText) return;
    _markDirtyAndSave();
  }

  void _markDirtyAndSave() {
    if (!_hasUnsavedChanges && mounted) {
      setState(() => _hasUnsavedChanges = true);
    } else {
      _hasUnsavedChanges = true;
    }
    _scheduleDraftSave();
  }

  void _scheduleDraftSave() {
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(_saveDraftNow());
    });
  }

  Future<void> _saveDraftNow() async {
    String? sig = _draftSignature;
    if (!_signatureController.isEmpty) {
      sig = await _signatureController.toDataUrl();
    }
    final materials = <String, int>{
      for (final entry in _materialsUsed.entries)
        if (entry.value > 0) entry.key: entry.value,
    };

    await DraftStorageService.instance.saveDraft(_draftKey, {
      'remarks': _remarksController.text,
      'newSn': _newSnController.text,
      'pulloutSn': _pulloutSnController.text,
      'pulloutRemarks': _pulloutRemarksController.text,
      'visitWithOthers': _visitWithOthersController.text,
      'serviceCharge': _serviceChargeController.text,
      'pulloutCpeSn': _pulloutCpeSnController.text,
      'connectionRemarks': _connectionRemarksController.text,
      'newVlan': _newVlanController.text,
      'visitStatus': _visitStatus,
      'repairCategory': _repairCategory,
      'visitBy': _visitBy,
      'visitWith': _visitWith,
      'newLcp': _newLcp,
      'newNap': _newNap,
      'newPort': _newPort,
      'newPlan': _newPlan,
      'routerModel': _selectedRouterModel,
      'pulloutRouterModel': _pulloutRouterModel,
      'materialsUsed': materials,
      'photo1': _photo1,
      'photo2': _photo2,
      'photo3': _photo3,
      'photo4': _photo4,
      'houseFrontPhoto': _houseFrontPhoto,
      'signature': sig,
      'signatureCleared': _signatureCleared,
    });
  }

  Future<void> _restoreDraftIfAny() async {
    final draft = await DraftStorageService.instance.loadDraft(_draftKey);
    if (!mounted || draft == null) return;

    _isApplyingProgrammaticText = true;
    try {
      setState(() {
        final remarks = draft['remarks'] as String?;
        if (remarks != null) _remarksController.text = remarks;
        final newSn = draft['newSn'] as String?;
        if (newSn != null) _newSnController.text = newSn;
        final pulloutSn = draft['pulloutSn'] as String?;
        if (pulloutSn != null) _pulloutSnController.text = pulloutSn;
        final pulloutRemarks = draft['pulloutRemarks'] as String?;
        if (pulloutRemarks != null) {
          _pulloutRemarksController.text = pulloutRemarks;
        }
        final visitWithOthers = draft['visitWithOthers'] as String?;
        if (visitWithOthers != null) {
          _visitWithOthersController.text = visitWithOthers;
        }
        final serviceCharge = draft['serviceCharge'] as String?;
        if (serviceCharge != null) {
          _serviceChargeController.text = serviceCharge;
        }
        final pulloutCpeSn = draft['pulloutCpeSn'] as String?;
        if (pulloutCpeSn != null) {
          _pulloutCpeSnController.text = pulloutCpeSn;
        }
        final connRemarks = draft['connectionRemarks'] as String?;
        if (connRemarks != null) {
          _connectionRemarksController.text = connRemarks;
        }
        final newVlan = draft['newVlan'] as String?;
        if (newVlan != null) _newVlanController.text = newVlan;
        if (draft['visitStatus'] is String) {
          _visitStatus = _normalizeVisitStatus(draft['visitStatus'] as String);
        }
        if (draft.containsKey('repairCategory')) {
          _repairCategory = draft['repairCategory'] as String?;
          /*
          // Gene - Dec, 14, 2026: sync Plant / Plan Reassignment expanded state after restoring draft
          _plantReassignmentExpanded =
              _isTransferLcpNapCategory(_repairCategory);
          */
          _plantReassignmentExpanded = _showsPlantReassignment(_repairCategory);
        }
        // Gene - Dec, 18, 2026: copy pulloutRemarks into remarks when restoring a Pullout draft with blank remarks
        if (_isPulloutCategory(_repairCategory) &&
            _remarksController.text.trim().isEmpty &&
            _pulloutRemarksController.text.trim().isNotEmpty) {
          _remarksController.text = _pulloutRemarksController.text;
        }
        if (draft.containsKey('visitBy')) {
          _visitBy = draft['visitBy'] as String?;
        }
        if (draft.containsKey('visitWith')) {
          _visitWith = draft['visitWith'] as String?;
        }
        if (draft.containsKey('newLcp')) {
          _newLcp = draft['newLcp'] as String?;
        }
        if (draft.containsKey('newNap')) {
          _newNap = draft['newNap'] as String?;
        }
        if (draft.containsKey('newPort')) {
          _newPort = draft['newPort'] as String?;
        }
        if (draft.containsKey('newPlan')) {
          _newPlan = draft['newPlan'] as String?;
        }
        if (draft.containsKey('routerModel')) {
          _selectedRouterModel = draft['routerModel'] as String?;
        }
        if (draft.containsKey('pulloutRouterModel')) {
          _pulloutRouterModel = draft['pulloutRouterModel'] as String?;
        }
        final matsRaw = draft['materialsUsed'];
        if (matsRaw is Map) {
          final restored = <String, int>{};
          matsRaw.forEach((k, v) {
            final qty = v is num ? v.toInt() : int.tryParse(v.toString()) ?? 0;
            if (qty > 0) restored[k.toString()] = qty;
          });
          _materialsUsed = restored;
        }
        if (draft.containsKey('photo1')) _photo1 = draft['photo1'] as String?;
        if (draft.containsKey('photo2')) _photo2 = draft['photo2'] as String?;
        if (draft.containsKey('photo3')) _photo3 = draft['photo3'] as String?;
        if (draft.containsKey('photo4')) _photo4 = draft['photo4'] as String?;
        if (draft.containsKey('houseFrontPhoto')) {
          _houseFrontPhoto = draft['houseFrontPhoto'] as String?;
        }
        _draftSignature = draft['signature'] as String?;
        _signatureCleared = draft['signatureCleared'] == true;
        _draftRestored = true;
        _hasUnsavedChanges = true;
      });
    } finally {
      _isApplyingProgrammaticText = false;
    }
  }

  Future<void> _discardDraft() async {
    await DraftStorageService.instance.clearDraft(_draftKey);
    final order = _findOrder();
    _isApplyingProgrammaticText = true;
    try {
      setState(() {
        _remarksController.text = order?.visitRemarks ?? '';
        _newSnController.text = order?.newRouterModemSN ?? '';
        _pulloutSnController.text =
            order?.pulloutRouterModelSN ?? order?.routerModemSN ?? '';
        _pulloutRemarksController.text = order?.pulloutRemarks ?? '';
        _visitWithOthersController.text = order?.visitWithOthers ?? '';
        _serviceChargeController.text =
            (order != null && order.serviceCharge > 0)
                ? (order.serviceCharge == order.serviceCharge.roundToDouble()
                    ? order.serviceCharge.toInt().toString()
                    : order.serviceCharge.toStringAsFixed(2))
                : '';
        _pulloutCpeSnController.text = order?.pulloutCPESN ?? '';
        _connectionRemarksController.text = order?.connectionRemarks ?? '';
        _newVlanController.text = order?.newVLAN ?? '';
        _visitStatus = _normalizeVisitStatus(order?.visitStatus);
        _repairCategory = _initialRepairCategory(order);
        // Gene - Dec, 18, 2026: keep pulloutRemarks fallback when discarding a Pullout draft
        if (_isPulloutCategory(_repairCategory) &&
            _remarksController.text.trim().isEmpty &&
            (order?.pulloutRemarks?.trim().isNotEmpty == true)) {
          _remarksController.text = order!.pulloutRemarks!;
        }
        /*
        // Gene - Dec, 14, 2026: sync Plant / Plan Reassignment expanded state when discarding draft
        _plantReassignmentExpanded = _isTransferLcpNapCategory(_repairCategory);
        */
        _plantReassignmentExpanded = _showsPlantReassignment(_repairCategory);
        _visitBy = order?.visitBy?.trim().isNotEmpty == true
            ? order!.visitBy!.trim()
            : (AuthSignals.instance.currentUser.value?.fullName ??
                widget.signals.technicianEmail.value);
        _visitWith = order?.visitWith?.trim().isNotEmpty == true &&
                order!.visitWith!.trim().toLowerCase() != 'none'
            ? order.visitWith!.trim()
            : null;
        _newLcp =
            order?.newLCP?.trim().isNotEmpty == true ? order!.newLCP : null;
        _newNap =
            order?.newNAP?.trim().isNotEmpty == true ? order!.newNAP : null;
        _newPort =
            order?.newPORT?.trim().isNotEmpty == true ? order!.newPORT : null;
        _initialNewLcp = _newLcp;
        _initialNewNap = _newNap;
        _initialNewPort = _newPort;
        _newPlan =
            order?.newPLAN?.trim().isNotEmpty == true ? order!.newPLAN : null;
        _pulloutRouterModel =
            order?.pulloutRouterModel?.trim().isNotEmpty == true
                ? order!.pulloutRouterModel!.trim()
                : null;
        _materialsUsed = order == null
            ? <String, int>{}
            : {
                for (final e in order.materialsUsed.entries)
                  if (e.value > 0) e.key: e.value,
              };
        _photo1 = order?.image1;
        _photo2 = order?.image2;
        _photo3 = order?.image3;
        _photo4 = order?.image4;
        _houseFrontPhoto = order?.houseFrontPicture;
        _selectedRouterModel = _initialRouterModel(_availableRouters);
        _draftSignature = null;
        _signatureCleared = false;
        _isSignaturePadActive = false;
        _signatureController.clear();
        _draftRestored = false;
        _hasUnsavedChanges = false;
      });
    } finally {
      _isApplyingProgrammaticText = false;
    }
  }

  Future<void> _handleBackWithUnsavedDraft() async {
    await _saveDraftNow();
    if (!mounted) return;
    final leave = await showConfirmDialog(
      context,
      title: 'Leave repair ticket?',
      message:
          'Your progress is saved as a draft on this phone and will resume when you return.',
      confirmLabel: 'Leave (keep draft)',
    );
    if (leave == true && mounted) {
      setState(() => _hasUnsavedChanges = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
  }

  Future<void> _handleScanSerial(TextEditingController controller) async {
    final scanFn = widget.scanBarcode ?? SerialScannerSheet.show;
    final scanned = await scanFn(context);
    if (!mounted || scanned == null) return;
    final clean = scanned.trim();
    if (clean.isNotEmpty) {
      setState(() {
        controller.text = clean;
      });
      if (identical(controller, _newSnController)) {
        unawaited(_checkNewSerialVanMatch(clean));
      }
      _markDirtyAndSave();
    }
  }

  Future<void> _handleSubmit(ServiceOrderDto order) async {
    /*
    // Gene - Nov, 26, 2026: Reject Service Order report/completion submission unless started and not finished.
    if (!order.isWorkUnlocked) return;
    */
    // Gene - Nov, 29, 2026: Reject submission in readOnly mode or when order is not unlocked for work.
    if (widget.readOnly || !order.isWorkUnlocked) return;
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    /*
    // Gene - Dec, 14, 2026: require all required SO fields before completing as Done
    if (_visitStatus == 'Done') {
      final missing = _missingCompletionFields(order);
      if (missing.isNotEmpty) {
        ...
        return;
      }
    }

    // Gene - Dec, 14, 2026: confirm before closing SO as Failed from Repair Report
    final isFailedSelected = _visitStatus.toLowerCase() == 'failed';
    if (isFailedSelected) {
      final soCode = 'SO-${order.id.toString().padLeft(4, '0')}';
      final confirmed = await showConfirmDialog(
        context,
        title: 'Mark as Failed?',
        message:
            '$soCode for ${order.fullName} will be marked Failed and moved to your repair history. This cannot be undone from the app.',
        confirmLabel: 'Mark Failed',
        destructive: true,
      );
      if (confirmed != true || !mounted) return;
    }
    */
    // Gene - Dec, 15, 2026: always validate completion fields when submitting SO form (Visit Status chips removed)
    final missing = _missingCompletionFields(order);
    if (missing.isNotEmpty) {
      final targetKey = switch (missing.first) {
        'Technician Remarks' => _hardwareSwapCardKey,
        'Repair Category' || 'Connection Remarks' => _repairReportCardKey,
        'Before Repair photo' ||
        'After Repair photo' ||
        'Modem Setup photo' =>
          _photosCardKey,
        _ => _signatureCardKey,
      };
      if (targetKey.currentContext != null) {
        Scrollable.ensureVisible(
          targetKey.currentContext!,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Colors.white,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Cannot complete service order. Missing: ${missing.join(', ')}.',
                ),
              ),
            ],
          ),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    // Gene - Dec, 13, 2026: validate new relocation LCP-NAP-PORT only when the tech entered or changed it
    final currentNewLcp = _newLcp?.trim() ?? '';
    final currentNewNap = _newNap?.trim() ?? '';
    final currentNewPort = _newPort?.trim() ?? '';
    /*
    // Gene - Dec, 14, 2026: only run new port check when Transfer LCP / NAP reassignment is active
    final changedPlantPort = _isTransferLcpNapCategory(_repairCategory) &&
        currentNewPort.isNotEmpty &&
        (currentNewLcp != (_initialNewLcp?.trim() ?? '') ||
            currentNewNap != (_initialNewNap?.trim() ?? '') ||
            currentNewPort != (_initialNewPort?.trim() ?? ''));
    */
    // Gene - Dec, 15, 2026: check port availability for both Transfer LCP/NAP and Retain categories
    final changedPlantPort = _showsPlantReassignment(_repairCategory) &&
        currentNewPort.isNotEmpty &&
        (currentNewLcp != (_initialNewLcp?.trim() ?? '') ||
            currentNewNap != (_initialNewNap?.trim() ?? '') ||
            currentNewPort != (_initialNewPort?.trim() ?? ''));
    if (changedPlantPort) {
      final targetLcp = _effectiveNewLcp(order);
      final targetNap = _effectiveNewNap(order);
      if (targetLcp.isNotEmpty && targetNap.isNotEmpty) {
        /*
        final portCheck = await _portService.checkPortAvailable(
          lcp: targetLcp,
          nap: targetNap,
          port: currentNewPort,
        );
        */
        // Gene - Dec, 13, 2026: exclude this SO from local order port checks while keeping used_ports active
        final portCheck = await _portService.checkPortAvailable(
          lcp: targetLcp,
          nap: targetNap,
          port: currentNewPort,
          excludeServiceOrderId: order.id,
        );
        if (!mounted) return;
        if (portCheck != null && portCheck.disabled) {
          setState(() {
            _isSubmitting = false;
            _plantReassignmentExpanded = true;
          });
          unawaited(_refreshNewBoxAvailability(order, resetIfInvalid: true));
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${portCheck.port} on ${portCheck.lcpNap} is already in use. Please choose an available port.',
              ),
              backgroundColor: AppTheme.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
      }
    }

    String? signature;
    if (!_signatureController.isEmpty) {
      signature = await _signatureController.toDataUrl();
    }

    /*
    final materials = <String, int>{};
    if (_dropCableMeters > 0) materials['Drop Cable (m)'] = _dropCableMeters;
    if (_fastConnectors > 0) {
      materials['SC/APC Fast Connector'] = _fastConnectors;
    }
    if (_sClamps > 0) materials['S-Clamp'] = _sClamps;
    */
    // Gene - Nov, 23, 2026: Serialize full dynamic _materialsUsed map on completion.
    final materials = <String, int>{
      for (final entry in _materialsUsed.entries)
        if (entry.value > 0) entry.key: entry.value,
    };

    /*
    final updated = ServiceOrderDto(
      id: order.id,
      accountNumber: order.accountNumber,
      fullName: order.fullName,
      contactNumber: order.contactNumber,
      emailAddress: order.emailAddress,
      address: order.address,
      barangay: order.barangay,
      city: order.city,
      provider: order.provider,
      plan: order.plan,
      username: order.username,
      connectionType: order.connectionType,
      routerModemSN: order.routerModemSN,
      lcp: order.lcp,
      nap: order.nap,
      port: order.port,
      vlan: order.vlan,
      supportStatus: 'Resolved',
      concern: order.concern,
      priorityLevel: order.priorityLevel,
      visitStatus: 'Done',
      visitBy: widget.signals.technicianEmail.value ?? 'Technician',
      visitRemarks: _remarksController.text.trim(),
      assignedEmail: order.assignedEmail,
      newRouterModemSN: _newSnController.text.trim().isNotEmpty
          ? _newSnController.text.trim()
          : null,
      routerModel: _selectedRouterModel,
      pulloutRouterModelSN: _pulloutSnController.text.trim().isNotEmpty
          ? _pulloutSnController.text.trim()
          : null,
      pulloutRemarks: _pulloutRemarksController.text.trim(),
      materialsUsed: materials,
      clientSignature: signature ?? _draftSignature ?? order.clientSignature,
      image1: _photo1 ?? order.image1,
      image2: _photo2 ?? order.image2,
      image3: _photo3 ?? order.image3,
      houseFrontPicture: _photo3 ?? order.houseFrontPicture,
      addressCoordinates: order.addressCoordinates,
    );
    */
    /*
    // Gene - Nov, 25, 2026: Use order.copyWith to preserve server metadata/rawJson, persist all Repair Report fields, and honor explicit photo clears.
    final now = DateTime.now();
    final isDone = _visitStatus == 'Done';
    final nextSupportStatus = isDone
        ? 'Resolved'
        : (_visitStatus == 'In Progress' ? 'In Progress' : order.supportStatus);
    final parsedCharge =
        double.tryParse(_serviceChargeController.text.trim()) ??
            order.serviceCharge;
    final techEmail = widget.signals.technicianEmail.value?.trim();
    final resolvedVisitBy = (_visitBy?.trim().isNotEmpty == true)
        ? _visitBy!.trim()
        : (AuthSignals.instance.currentUser.value?.fullName ??
            techEmail ??
            order.visitBy ??
            'Technician');

    final updated = order.copyWith(
      supportStatus: nextSupportStatus,
      visitStatus: _visitStatus,
      visitBy: resolvedVisitBy,
      visitWith:
          _visitWith?.trim().isNotEmpty == true ? _visitWith!.trim() : '',
      visitWithOthers: _visitWithOthersController.text.trim(),
      visitRemarks: _remarksController.text.trim(),
      repairCategory: _repairCategory?.trim().isNotEmpty == true
          ? _repairCategory!.trim()
          : order.repairCategory,
      connectionRemarks: _connectionRemarksController.text.trim(),
      newRouterModemSN: _newSnController.text.trim(),
      newLCP: _newLcp ?? order.newLCP,
      newNAP: _newNap ?? order.newNAP,
      newPORT: _newPort ?? order.newPORT,
      newVLAN: _newVlanController.text.trim(),
      newPLAN: _newPlan ?? order.newPLAN,
      routerModel: _selectedRouterModel,
      pulloutRouterModel: _pulloutRouterModel ?? order.pulloutRouterModel,
      pulloutRouterModelSN: _pulloutSnController.text.trim(),
      pulloutCPESN: _pulloutCpeSnController.text.trim(),
      pulloutRemarks: _pulloutRemarksController.text.trim(),
      serviceCharge: parsedCharge,
      startTimestamp: order.startTimestamp ?? _reportStartedAt,
      stopTimestamp: isDone ? now : order.stopTimestamp,
      modifiedBy: resolvedVisitBy,
      modifiedDate: now,
      techModifiedDate: now,
      userEmail: (techEmail != null && techEmail.isNotEmpty)
          ? techEmail
          : order.userEmail,
      materialsUsed: materials,
      clientSignature: signature ??
          (_signatureCleared ? '' : (_draftSignature ?? order.clientSignature)),
      image1: _photo1 ?? order.image1,
      image2: _photo2 ?? order.image2,
      image3: _photo3 ?? order.image3,
      image4: _photo4 ?? order.image4,
      houseFrontPicture: _houseFrontPhoto ?? order.houseFrontPicture,
    );
    */
    // Gene - Nov, 29, 2026: Ensure Done or Rescheduled submissions normalize visitStatus, close active timing with stopTimestamp > startTimestamp, and log WorkTimingHistoryDao.
    /*
    final now = DateTime.now();
    final isDone = _visitStatus == 'Done';
    final isReschedule = _visitStatus.toLowerCase().startsWith('reschedule');
    final nextSupportStatus = isDone
        ? 'Resolved'
        : (_visitStatus == 'In Progress' ? 'In Progress' : order.supportStatus);
    */
    /*
    // Gene - Dec, 14, 2026: handle Failed submission alongside Done and Rescheduled
    final now = DateTime.now();
    final isDone = _visitStatus == 'Done';
    final isReschedule = _visitStatus.toLowerCase().startsWith('reschedule');
    final isFailed = _visitStatus.toLowerCase() == 'failed';
    final nextSupportStatus = isDone
        ? 'Resolved'
        : (_visitStatus == 'In Progress'
            ? 'In Progress'
            : (isFailed && order.supportStatus.toLowerCase() == 'in progress'
                ? 'Open'
                : order.supportStatus));
    */
    // Gene - Dec, 15, 2026: SO form submission always completes as Done/Resolved
    final now = DateTime.now();
    const nextSupportStatus = 'Resolved';
    final parsedCharge =
        double.tryParse(_serviceChargeController.text.trim()) ??
            order.serviceCharge;
    final techEmail = widget.signals.technicianEmail.value?.trim();
    final resolvedVisitBy = (_visitBy?.trim().isNotEmpty == true)
        ? _visitBy!.trim()
        : (AuthSignals.instance.currentUser.value?.fullName ??
            techEmail ??
            order.visitBy ??
            'Technician');
    /*
    // Gene - Dec, 14, 2026: stop active work clock when closing SO as Failed too
    if (isDone || isReschedule || isFailed) {
      await widget.signals.finishOrder(
        order,
        pauseReason: isFailed
            ? WorkClockPauseReasons.failed
            : (isReschedule
                ? WorkClockPauseReasons.rescheduled
                : WorkClockPauseReasons.completed),
        stopNotes: isFailed || isReschedule
            ? _remarksController.text.trim()
            : null,
      );
    }
    */
    await widget.signals.finishOrder(
      order,
      pauseReason: WorkClockPauseReasons.completed,
    );

    final isPullout = _isPulloutCategory(_repairCategory);
    final resolvedMaterials = isPullout ? const <String, int>{} : materials;
    final resolvedPulloutRemarks = isPullout
        ? _remarksController.text.trim()
        : _pulloutRemarksController.text.trim();
    final updated = order.copyWith(
      supportStatus: nextSupportStatus,
      /*
      visitStatus: isReschedule ? 'Rescheduled' : _visitStatus,
      */
      visitStatus: 'Done',
      visitBy: resolvedVisitBy,
      visitWith:
          _visitWith?.trim().isNotEmpty == true ? _visitWith!.trim() : '',
      visitWithOthers: _visitWithOthersController.text.trim(),
      visitRemarks: _remarksController.text.trim(),
      repairCategory: _repairCategory?.trim().isNotEmpty == true
          ? _repairCategory!.trim()
          : order.repairCategory,
      connectionRemarks: isPullout
          ? (order.connectionRemarks ?? '')
          : _connectionRemarksController.text.trim(),
      newRouterModemSN: _newSnController.text.trim(),
      newLCP: _newLcp ?? order.newLCP,
      newNAP: _newNap ?? order.newNAP,
      newPORT: _newPort ?? order.newPORT,
      newVLAN: _newVlanController.text.trim(),
      newPLAN: _newPlan ?? order.newPLAN,
      routerModel: _selectedRouterModel,
      pulloutRouterModel: _pulloutRouterModel ?? order.pulloutRouterModel,
      pulloutRouterModelSN: _pulloutSnController.text.trim(),
      pulloutCPESN: _pulloutCpeSnController.text.trim(),
      pulloutRemarks: resolvedPulloutRemarks,
      serviceCharge: parsedCharge,
      /*
      startTimestamp: resolvedStart,
      stopTimestamp: resolvedStop,
      */
      /*
      modifiedBy: resolvedVisitBy,
      */
      // Gene - Dec, 13, 2026: store signed-in technician email in modifiedBy without changing assignedEmail
      modifiedBy: (techEmail != null && techEmail.isNotEmpty)
          ? techEmail
          : resolvedVisitBy,
      modifiedDate: now,
      techModifiedDate: now,
      userEmail: (techEmail != null && techEmail.isNotEmpty)
          ? techEmail
          : order.userEmail,
      materialsUsed: resolvedMaterials,
      clientSignature: signature ??
          (_signatureCleared ? '' : (_draftSignature ?? order.clientSignature)),
      image1: _photo1 ?? order.image1,
      image2: _photo2 ?? order.image2,
      image3: _photo3 ?? order.image3,
      image4: _photo4 ?? order.image4,
      houseFrontPicture: _houseFrontPhoto ?? order.houseFrontPicture,
    );

    if (_visitWith != null && _visitWith!.trim().isNotEmpty) {
      unawaited(_persistVisitWithForToday(_visitWith));
    }

    final success = await widget.signals.submitCompletion(updated);
    if (!mounted) return;
    if (success) {
      await _persistServiceOrderMaterials(order, resolvedMaterials);
      if (!mounted) return;
    }
    setState(() => _isSubmitting = false);

    if (success) {
      HapticFeedback.mediumImpact().catchError((_) {});
      // Gene - Nov, 23, 2026: Clear saved draft before popping after successful service order save.
      _draftDebounce?.cancel();
      await DraftStorageService.instance.clearDraft(_draftKey);
      if (!mounted) return;
      _hasUnsavedChanges = false;
      _draftRestored = false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          /*
          // Gene - Dec, 14, 2026: show clear Failed snackbar copy
          content: Text(
            isDone
                ? 'Service Order marked as Completed!'
                : (isFailed
                    ? 'Service Order marked as Failed. It now appears in History.'
                    : 'Repair report saved and queued for sync.'),
          ),
          */
          content: const Text('Service Order marked as Completed!'),
          backgroundColor: AppTheme.success,
        ),
      );
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(widget.signals.syncError.value ??
              'Failed to submit service order'),
          backgroundColor: AppTheme.primary,
        ),
      );
    }
  }

  void _copyRepairSummary(
    BuildContext context,
    ServiceOrderDto order,
    bool isDark,
  ) {
    // Gene - Dec, 8, 2026: block copying repair report summary on view-only or locked tickets
    if (widget.readOnly || !order.isWorkUnlocked) return;
    final lines = <String>[
      'Switch Fiber Repair Report: SO-${order.id.toString().padLeft(4, '0')}',
      'Account: ${order.accountNumber} · ${order.fullName}',
      'Concern: ${order.concern}',
      if (_repairCategory?.trim().isNotEmpty == true)
        'Repair Category: ${_repairCategory!.trim()}',
      'Visit Status: $_visitStatus',
      if (_visitWith?.trim().isNotEmpty == true)
        'Crew Partner: ${_visitWith!.trim()}',
      if (_remarksController.text.trim().isNotEmpty)
        'Remarks: ${_remarksController.text.trim()}',
      if (_materialsUsed.isNotEmpty)
        'Materials: ${_materialsUsed.entries.map((e) => '${e.key} x${e.value}').join(', ')}',
    ];
    Clipboard.setData(ClipboardData(text: lines.join('\n')));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Repair report summary copied to clipboard!'),
        backgroundColor: isDark ? AppTheme.darkCard : AppTheme.darkSlate,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // Gene - Nov, 23, 2026: Added draft restored banner helper for ServiceOrderDetailScreen.
  Widget _buildDraftRestoredBanner() {
    if (!_draftRestored) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('service_order_draft_restored_banner'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.primarySubtleBgOf(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        border: Border.all(
          color: AppTheme.primarySubtleBorderOf(context),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.restore_rounded,
            size: 20,
            color: AppTheme.brandInkOf(context),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Restored saved draft from phone',
              style: context.text.bodySmall!.copyWith(
                fontWeight: FontWeight.w600,
                color: AppTheme.brandInkOf(context),
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('discard_service_order_draft_button'),
            onPressed: _discardDraft,
            child: const Text('Discard'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SignalBuilder(
      builder: (context) {
        final order = _findOrder();
        final isNotAssigned = widget.signals.isOrderNotAssigned(widget.orderId);
        if (order == null || isNotAssigned) {
          return Scaffold(
            appBar: AppBar(title: const Text('Service Order')),
            body: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isNotAssigned
                          ? CupertinoIcons.exclamationmark_shield
                          : CupertinoIcons.checkmark_shield,
                      size: 40,
                      color: isNotAssigned
                          ? AppTheme.warningInkOf(context)
                          : AppTheme.successInkOf(context),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      isNotAssigned
                          ? 'Order Reassigned'
                          : 'Order Completed or Reassigned',
                      style: context.text.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      /*
                      isNotAssigned
                          ? 'This repair ticket was reassigned to another technician.'
                          : 'This service order was completed or removed from your active queue.',
                      */
                      // Gene - Dec, 13, 2026: reflect direct reassignment or team membership change on 403 NOT_ASSIGNED
                      isNotAssigned
                          ? 'This repair ticket was reassigned or you are no longer on its assigned team.'
                          : 'This service order was completed or removed from your active queue.',
                      style: context.text.bodySmall!.copyWith(
                        color: AppTheme.secondaryInkOf(context),
                      ),
                      textAlign: TextAlign.center,
                    ),
                    if (Navigator.of(context).canPop()) ...[
                      const SizedBox(height: 20),
                      ElevatedButton.icon(
                        key:
                            const ValueKey('service_order_back_to_list_button'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        label: const Text('Back to List'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }

        /*
        // Gene - Nov, 23, 2026: Wrapped ServiceOrderDetailScreen Scaffold in PopScope unsaved-changes guard.
        return PopScope(
          canPop: !_hasUnsavedChanges || _isSubmitting || isNotAssigned,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            unawaited(_handleBackWithUnsavedDraft());
          },
          child: Scaffold(
            appBar: AppBar(
              // Ticket id only, same as the job detail; the concern is the
              // first line of the subscriber card. One line at 200% text.
              title: Text(
                'SO-${order.id.toString().padLeft(4, '0')}',
                style: context.text.bodyLarge!
                    .copyWith(fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              // Gene - Nov, 25, 2026: Added sync badge, StatusStamp, and Copy Repair Report button to ServiceOrderDetailScreen AppBar.
              actions: [
                Tooltip(
                  message: order.isSynced
                      ? 'Synced with the server'
                      : 'Saved on phone, not yet synced',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      order.isSynced
                          ? Icons.cloud_done_rounded
                          : Icons.cloud_off_rounded,
                      size: 22,
                      color: order.isSynced
                          ? AppTheme.successInkOf(context)
                          : AppTheme.warningInkOf(context),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Center(
                    child: StatusStamp(
                      label: order.visitStatus?.trim().isNotEmpty == true
                          ? order.visitStatus!
                          : order.supportStatus,
                      color: order.isDone
                          ? AppTheme.successInkOf(context)
                          : AppTheme.infoInkOf(context),
                    ),
                  ),
                ),
                /*
                IconButton(
                  key: const ValueKey('service_order_share_report_button'),
                  icon: const Icon(Icons.share_outlined, size: 24),
                  tooltip: 'Copy Repair Report',
                  onPressed: () => _copyRepairSummary(context, order, isDark),
                ),
                */
                // Gene - Dec, 8, 2026: hide Copy Repair Report button on view-only or locked service orders
                if (canEdit)
                  IconButton(
                    key: const ValueKey('service_order_share_report_button'),
                    icon: const Icon(Icons.share_outlined, size: 24),
                    tooltip: 'Copy Repair Report',
                    onPressed: () => _copyRepairSummary(context, order, isDark),
                  ),
              ],
            ),
            // The screen's one red verb, pinned where the job detail pins its
            // own (DESIGN.md: read at the top, act at the bottom).
            // Gene - Nov, 25, 2026: Gate repair/report submission until technician clicks Start in the list (and re-lock after Finish).
            bottomNavigationBar: !order.isWorkUnlocked
                ? null
                : StickyActionBar(
                    label: _isSubmitting
                        ? 'Saving…'
                        : (_visitStatus == 'Done'
                            ? 'Complete service order'
                            : 'Save repair report'),
                    icon: Icons.check_circle_rounded,
                    onPressed:
                        _isSubmitting ? null : () => _handleSubmit(order),
                  ),
            body: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  _buildDraftRestoredBanner(),
                  // Gene - Nov, 25, 2026: Display Start/Finish timing lock banner when Service Order editing is locked.
                  if (!order.isWorkUnlocked)
                    WorkTimingLockBanner(
                      key: const ValueKey('service_order_timing_lock_banner'),
                      status: order.isOpen
                          ? order.workTimingStatus
                          : WorkTimingStatus.finished,
                      startTime: order.startTimestamp,
                      endTime: order.stopTimestamp,
                      // Gene - Nov, 28, 2026: Use 'Finish' consistently on Service Order detail banner.
                      // finishLabel: 'Stop',
                      finishLabel: 'Finish',
                    ),
                  // 1. Concern & Subscriber Card
                  /*
                  _buildSubscriberCard(order, isDark),
                  const SizedBox(height: 16),

                  // 2. Plant & Hardware Allocation (2x2 Instrument Grid)
                  _buildPlantAndHardwareCard(order, isDark),
                  */
                  _buildSubscriberCard(order, isDark, canAct: canEdit),
                  const SizedBox(height: 16),

                  // Gene - Dec, 13, 2026: show active work_assignments team/user assignees or legacy fallback when populated
                  SignalBuilder(
                    builder: (context) {
                      final ts = widget.teamsSignals ?? widget.signals.teamsSignals;
                      final summary = ts != null
                          ? ts.resolveOrderAssignment(
                              entityType: 'SERVICE_ORDER',
                              entityId: order.id,
                              assignedTeamId: order.assignedTeamId,
                              assignedEmail: order.assignedEmail,
                            )
                          : widget.signals.resolveAssignment(order);
                      if (summary.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: AssignedToSection(summary: summary),
                      );
                    },
                  ),

                  // 2. Plant & Hardware Allocation (2x2 Instrument Grid)
                  _buildPlantAndHardwareCard(order, isDark, canAct: canEdit),
                  const SizedBox(height: 16),

                  // 3. Hardware Swaps & Pullout Card
                  IgnorePointer(
                    ignoring: !order.isWorkUnlocked,
                    child: Opacity(
                      opacity: order.isWorkUnlocked ? 1.0 : 0.58,
                      child: _buildHardwareSwapCard(order, isDark),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 3b. Live RADIUS PPPoE Connection & Reconnect Test
                  RadiusConnectionCard(
                    accountName: (order.username != null &&
                            order.username!.isNotEmpty &&
                            order.username!.toLowerCase() != 'switch')
                        ? order.username!
                        : order.accountNumber,
                    subscriberName: order.fullName,
                    readOnly: !canEdit,
                  ),
                  const SizedBox(height: 16),

                  // 4. Materials Used (BOM)
                  IgnorePointer(
                    ignoring: !order.isWorkUnlocked,
                    child: Opacity(
                      opacity: order.isWorkUnlocked ? 1.0 : 0.58,
                      child: _buildMaterialsCounterCard(isDark),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Gene - Nov, 25, 2026: Render structured Field Repair Report card and remote/local Site Photo Proofs gallery.
                  // 5. Field Repair Report (Status, Category, Crew, Charge, Pullout Model/CPE, Reassignment)
                  IgnorePointer(
                    ignoring: !order.isWorkUnlocked,
                    child: Opacity(
                      opacity: order.isWorkUnlocked ? 1.0 : 0.58,
                      child: _buildRepairReportCard(order, isDark),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 6. Site Photo Proofs (from GetServiceOrderImage + local fallback)
                  ServiceOrderSitePhotosCard(
                    order: order,
                    signals: widget.signals,
                    allowExternalNavigation: canEdit,
                    onImagesLoaded: (imgs) {
                      if (mounted) {
                        setState(() => _serverImages = imgs);
                      }
                    },
                  ),
                  const SizedBox(height: 16),

                  // 7. Photos Proofs (with GPS EXIF)
                  IgnorePointer(
                    ignoring: !order.isWorkUnlocked,
                    child: Opacity(
                      opacity: order.isWorkUnlocked ? 1.0 : 0.58,
                      child: _buildPhotosCard(isDark),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 8. Subscriber Signature Pad
                  IgnorePointer(
                    ignoring: !order.isWorkUnlocked,
                    child: Opacity(
                      opacity: order.isWorkUnlocked ? 1.0 : 0.58,
                      child: _buildSignatureCard(isDark),
                    ),
                  ),
                  // Gene - Nov, 28, 2026: Fall back to synced start/stop timestamps when local timing history is empty (e.g. after reinstall).
                  if ((widget.signals.timingHistory ??
                              widget.jobsSignals?.timingHistory) !=
                          null ||
                      order.startTimestamp != null) ...[
                    const SizedBox(height: 16),
                    OrderTimingHistoryCard(
                      dao: widget.signals.timingHistory ??
                          widget.jobsSignals?.timingHistory,
                      orderType: WorkTimingEntry.orderTypeServiceOrder,
                      orderId: order.id,
                      // Gene - Nov, 28, 2026: Use 'Finish' consistently on Service Order timing history.
                      // finishLabel: 'Stop',
                      finishLabel: 'Finish',
                      orderReference: order.accountNumber,
                      customerName: order.fullName,
                      fallbackStartTime: order.startTimestamp,
                      fallbackEndTime: order.stopTimestamp,
                      fallbackUserId: (order.visitBy?.trim().isNotEmpty == true)
                          ? order.visitBy!.trim()
                          : order.assignedEmail,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        */
        // Gene - Nov, 29, 2026: Apply Job Order rules parity (readOnly/Rescheduled view-only banners, Workflow & Status card with Change sheet, and PopScope/StickyActionBar locking).
        final isViewOnly =
            widget.readOnly || order.isHistory || order.isRescheduled;
        final canEdit = !widget.readOnly && order.isWorkUnlocked;
        final formOpacity = canEdit ? 1.0 : (isViewOnly ? 0.88 : 0.58);
        final stampLabel = order.isRescheduled
            ? (order.visitStatus?.trim().isNotEmpty == true
                ? order.visitStatus!
                : 'Rescheduled')
            : (order.visitStatus?.trim().isNotEmpty == true
                ? order.visitStatus!
                : order.supportStatus);
        final stampColor = order.isFailedOrCancelled
            ? AppTheme.dangerInkOf(context)
            : (order.isHistory || order.isDone
                ? AppTheme.successInkOf(context)
                : (order.isRescheduled
                    ? AppTheme.rescheduledInkOf(context)
                    : AppTheme.infoInkOf(context)));

        return PopScope(
          canPop: !_hasUnsavedChanges ||
              _isSubmitting ||
              isNotAssigned ||
              isViewOnly,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            unawaited(_handleBackWithUnsavedDraft());
          },
          child: Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: widget.automaticallyImplyLeading,
              title: Text(
                'SO-${order.id.toString().padLeft(4, '0')}',
                style: context.text.bodyLarge!
                    .copyWith(fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                Tooltip(
                  message: order.isSynced
                      ? 'Synced with the server'
                      : 'Saved on phone, not yet synced',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      order.isSynced
                          ? Icons.cloud_done_rounded
                          : Icons.cloud_off_rounded,
                      size: 22,
                      color: order.isSynced
                          ? AppTheme.successInkOf(context)
                          : AppTheme.warningInkOf(context),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Center(
                    child: StatusStamp(
                      label: stampLabel,
                      color: stampColor,
                    ),
                  ),
                ),
                /*
                IconButton(
                  key: const ValueKey('service_order_share_report_button'),
                  icon: const Icon(Icons.share_outlined, size: 24),
                  tooltip: 'Copy Repair Report',
                  onPressed: () => _copyRepairSummary(context, order, isDark),
                ),
                */
                // Gene - Dec, 8, 2026: hide Copy Repair Report button on view-only or locked service orders
                if (canEdit)
                  IconButton(
                    key: const ValueKey('service_order_share_report_button'),
                    icon: const Icon(Icons.share_outlined, size: 24),
                    tooltip: 'Copy Repair Report',
                    onPressed: () => _copyRepairSummary(context, order, isDark),
                  ),
              ],
            ),
            bottomNavigationBar: !canEdit
                ? null
                /*
                : StickyActionBar(
                    label: _isSubmitting
                        ? 'Saving…'
                        : (_visitStatus == 'Done'
                            ? 'Complete service order'
                            : 'Save repair report'),
                    icon: Icons.check_circle_rounded,
                    onPressed:
                        _isSubmitting ? null : () => _handleSubmit(order),
                  ),
                */
                /*
                // Gene - Dec, 14, 2026: label bottom bar clearly when Failed is selected
                : StickyActionBar(
                    label: _isSubmitting
                        ? 'Saving…'
                        : (_visitStatus == 'Done'
                            ? 'Complete service order'
                            : (_visitStatus == 'Failed'
                                ? 'Mark service order Failed'
                                : 'Save repair report')),
                    icon: _visitStatus == 'Failed'
                        ? Icons.cancel_outlined
                        : Icons.check_circle_rounded,
                    onPressed:
                        _isSubmitting ? null : () => _handleSubmit(order),
                  ),
                */
                // Gene - Dec, 14, 2026: show missing required fields above Complete service order bar
                : ListenableBuilder(
                    listenable: Listenable.merge([
                      _remarksController,
                      _connectionRemarksController,
                      _signatureController,
                    ]),
                    builder: (context, _) {
                      /*
                      final doneSelected = _visitStatus == 'Done';
                      final summary = doneSelected
                          ? _missingCompletionBarSummary(order)
                          : null;
                      return StickyActionBar(
                        label: _isSubmitting
                            ? 'Saving…'
                            : (doneSelected
                                ? 'Complete service order'
                                : (_visitStatus == 'Failed'
                                    ? 'Mark service order Failed'
                                    : 'Save repair report')),
                        icon: _visitStatus == 'Failed'
                            ? Icons.cancel_outlined
                            : Icons.check_circle_rounded,
                        why: doneSelected
                            ? (summary == null
                                ? 'All required fields answered · ready to complete'
                                : 'Missing: $summary')
                            : null,
                        onPressed:
                            _isSubmitting ? null : () => _handleSubmit(order),
                      );
                      */
                      // Gene - Dec, 15, 2026: bottom bar always completes SO now that Visit Status chips are removed
                      final summary = _missingCompletionBarSummary(order);
                      return StickyActionBar(
                        label: _isSubmitting
                            ? 'Saving…'
                            : 'Complete service order',
                        icon: Icons.check_circle_rounded,
                        why: summary == null
                            ? 'All required fields answered · ready to complete'
                            : 'Missing: $summary',
                        onPressed:
                            _isSubmitting ? null : () => _handleSubmit(order),
                      );
                    },
                  ),
            body: Form(
              key: _formKey,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                    16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
                children: [
                  if (!isViewOnly) _buildDraftRestoredBanner(),
                  if (order.isRescheduled) ...[
                    _buildRescheduledBanner(order, isDark),
                    const SizedBox(height: 12),
                  ] else if (widget.readOnly || order.isHistory) ...[
                    _buildFinishedViewOnlyBanner(order, isDark),
                    const SizedBox(height: 12),
                  ] else if (!order.isWorkUnlocked)
                    WorkTimingLockBanner(
                      key: const ValueKey('service_order_timing_lock_banner'),
                      status: order.workTimingStatus,
                      startTime: order.effectiveTimingStart,
                      endTime: order.effectiveTimingEnd,
                      finishLabel: 'Finish',
                    ),
                  // 1. Concern & Subscriber Card
                  /*
                  _buildSubscriberCard(order, isDark),
                  const SizedBox(height: 16),

                  // 2. Plant & Hardware Allocation (2x2 Instrument Grid)
                  _buildPlantAndHardwareCard(order, isDark),
                  */
                  _buildSubscriberCard(order, isDark, canAct: canEdit),
                  const SizedBox(height: 16),

                  // Gene - Dec, 13, 2026: shared WorkClock v2 card for Service Order timing and session history
                  Watch((context) {
                    final wc =
                        widget.workClockSignals ?? widget.signals.workClocks;
                    final hasOther = wc.myActiveSessions.value.any(
                      (s) => !(s.isServiceOrder && s.entityId == order.id),
                    );
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: WorkClockCard(
                        entityType: WorkClockEntityType.serviceOrder,
                        entityId: order.id,
                        orderLabel:
                            'SO-${order.id.toString().padLeft(4, '0')} · ${order.fullName}',
                        workClockSignals: wc,
                        canStartClock: !widget.readOnly && order.canWork,
                        hasOtherActiveOrder: hasOther,
                        accentColor: AppTheme.serviceOrderAccent,
                        onStartClock: (startNotes) {
                          widget.signals.markOrderAsRead(order.id);
                          return widget.signals.startOrder(
                            order,
                            hasOtherActiveOrder: hasOther,
                            startNotes: startNotes,
                          );
                        },
                        onStopClock: (stopNotes, pauseReason) {
                          widget.signals.markOrderAsRead(order.id);
                          return widget.signals.finishOrder(
                            order,
                            stopNotes: stopNotes,
                            pauseReason: pauseReason,
                          );
                        },
                        onCancelClock: (uid, stopNotes, pauseReason) =>
                            widget.signals.cancelOrderClock(
                          order,
                          sessionUid: uid,
                          stopNotes: stopNotes,
                          pauseReason: pauseReason,
                        ),
                        fallbackStartTime: order.startTimestamp,
                        fallbackEndTime: order.stopTimestamp,
                        fallbackUserLabel:
                            (order.visitBy?.trim().isNotEmpty == true)
                                ? order.visitBy!.trim()
                                : order.assignedEmail,
                      ),
                    );
                  }),

                  // Gene - Dec, 14, 2026: quick Rescheduled and Failed buttons visible after Start
                  if (canEdit)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          WorkStatusQuickActionButton(
                            key: ValueKey(
                                'service_order_detail_reschedule_button_${order.id}'),
                            label: 'Rescheduled',
                            icon: Icons.event_repeat_rounded,
                            inkColor: AppTheme.warningInkOf(context),
                            borderColor:
                                AppTheme.warning.withValues(alpha: 0.5),
                            onPressed: () => _handleChangeStatus(
                              order,
                              initialVisitStatus: 'Rescheduled',
                            ),
                          ),
                          WorkStatusQuickActionButton(
                            key: ValueKey(
                                'service_order_detail_failed_button_${order.id}'),
                            label: 'Failed',
                            icon: Icons.cancel_outlined,
                            inkColor: AppTheme.dangerInkOf(context),
                            borderColor: AppTheme.danger.withValues(alpha: 0.5),
                            onPressed: () => _handleChangeStatus(
                              order,
                              initialVisitStatus: 'Failed',
                            ),
                          ),
                        ],
                      ),
                    ),

                  // Gene - Dec, 13, 2026: show active work_assignments team/user assignees or legacy fallback when populated
                  SignalBuilder(
                    builder: (context) {
                      final ts =
                          widget.teamsSignals ?? widget.signals.teamsSignals;
                      final summary = ts != null
                          ? ts.resolveOrderAssignment(
                              entityType: 'SERVICE_ORDER',
                              entityId: order.id,
                              assignedTeamId: order.assignedTeamId,
                              assignedEmail: order.assignedEmail,
                            )
                          : widget.signals.resolveAssignment(order);
                      if (summary.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: AssignedToSection(summary: summary),
                      );
                    },
                  ),

                  // 2. Plant & Hardware Allocation (2x2 Instrument Grid)
                  _buildPlantAndHardwareCard(order, isDark, canAct: canEdit),
                  const SizedBox(height: 16),

                  /*
                  // 3. Hardware Swaps & Pullout Card
                  KeyedSubtree(
                    key: _hardwareSwapCardKey,
                    child: IgnorePointer(
                      ignoring: !canEdit,
                      child: Opacity(
                        opacity: formOpacity,
                        child: _buildHardwareSwapCard(order, isDark),
                      ),
                    ),
                  ),
                  */
                  // Gene - Dec, 14, 2026: keep Technician Remarks always visible at _hardwareSwapCardKey
                  KeyedSubtree(
                    key: _hardwareSwapCardKey,
                    child: IgnorePointer(
                      ignoring: !canEdit,
                      child: Opacity(
                        opacity: formOpacity,
                        child: _buildTechnicianRemarksCard(isDark),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  /*
                  // Gene - Nov, 29, 2026: Place Workflow & Status card after Hardware Swap card (keeping pullout_remarks_field in initial 800x600 build window while keeping bottom signature pad scroll geometry intact).
                  _buildWorkflowStatusCard(order, isDark, canEdit: canEdit),
                  const SizedBox(height: 16),
                  */

                  // Gene - Dec, 14, 2026: remove RADIUS PPPoE connection card from service order details
                  /*
                  // 3b. Live RADIUS PPPoE Connection & Reconnect Test
                  RadiusConnectionCard(
                    accountName: (order.username != null &&
                            order.username!.isNotEmpty &&
                            order.username!.toLowerCase() != 'switch')
                        ? order.username!
                        : order.accountNumber,
                    subscriberName: order.fullName,
                    readOnly: !canEdit,
                  ),
                  const SizedBox(height: 16),
                  */

                  // Gene - Dec, 14, 2026: show lightweight RADIUS username card in place of live RADIUS connection card
                  Card(
                    key: const ValueKey('service_order_radius_username_banner'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.wifi_lock_rounded,
                            size: 20,
                            color: AppTheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'RADIUS Username',
                                  style: context.text.labelSmall!.copyWith(
                                    color: AppTheme.secondaryInkOf(context),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  order.radiusUsername.isNotEmpty
                                      ? order.radiusUsername
                                      : 'Unassigned',
                                  style: context.text.bodyMedium!.copyWith(
                                    fontFamily: AppTheme.fontMono,
                                    fontWeight: FontWeight.w700,
                                    color: order.radiusUsername.isNotEmpty
                                        ? AppTheme.brandInkOf(context)
                                        : AppTheme.secondaryInkOf(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            key: const ValueKey(
                              'service_order_copy_radius_username_button',
                            ),
                            icon: const Icon(Icons.copy_rounded, size: 20),
                            tooltip: 'Copy RADIUS username',
                            constraints: const BoxConstraints(
                              minWidth: AppTheme.minTarget,
                              minHeight: AppTheme.minTarget,
                            ),
                            onPressed: (order.radiusUsername.isEmpty ||
                                    !canEdit)
                                ? null
                                : () {
                                    Clipboard.setData(
                                      ClipboardData(text: order.radiusUsername),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'RADIUS username copied to clipboard',
                                        ),
                                        duration: Duration(seconds: 2),
                                        behavior: SnackBarBehavior.floating,
                                      ),
                                    );
                                  },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 4. Materials Used (BOM) — hidden for Pullout service orders (only retrieved materials apply)
                  if (!_isPulloutCategory(_repairCategory)) ...[
                    IgnorePointer(
                      ignoring: !canEdit,
                      child: Opacity(
                        opacity: formOpacity,
                        child: _buildMaterialsCounterCard(isDark),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // 5. Field Repair Report (Status, Category, Crew, Charge, Pullout Model/CPE, Reassignment)
                  KeyedSubtree(
                    key: _repairReportCardKey,
                    child: IgnorePointer(
                      ignoring: !canEdit,
                      child: Opacity(
                        opacity: formOpacity,
                        child: _buildRepairReportCard(order, isDark),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  /*
                  // Gene - Dec, 14, 2026: show Hardware Swap / Pullout card only when repair category is Change Modem
                  if (_isChangeModemCategory(_repairCategory)) ...[
                  */
                  // Gene - Dec, 15, 2026: show new modem card for Change Modem and Retain categories
                  if (_showsNewModemFields(_repairCategory)) ...[
                    IgnorePointer(
                      ignoring: !canEdit,
                      child: Opacity(
                        opacity: formOpacity,
                        child: _buildHardwareSwapCard(order, isDark),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // 6. Site Photo Proofs (from GetServiceOrderImage + local fallback)
                  ServiceOrderSitePhotosCard(
                    order: order,
                    signals: widget.signals,
                    allowExternalNavigation: canEdit,
                    onImagesLoaded: (imgs) {
                      if (mounted) {
                        setState(() => _serverImages = imgs);
                      }
                    },
                  ),
                  const SizedBox(height: 16),

                  // 7. Photos Proofs (with GPS EXIF)
                  KeyedSubtree(
                    key: _photosCardKey,
                    child: IgnorePointer(
                      ignoring: !canEdit,
                      child: Opacity(
                        opacity: formOpacity,
                        child: _buildPhotosCard(isDark),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Gene - Nov, 29, 2026: Place Workflow & Status card after Photos card (above Signature Pad) so #1-#7 card scroll positions and bottom signature geometry all stay intact.
                  _buildWorkflowStatusCard(order, isDark, canEdit: canEdit),
                  const SizedBox(height: 16),

                  // 8. Subscriber Signature Pad
                  IgnorePointer(
                    ignoring: !canEdit,
                    child: Opacity(
                      opacity: formOpacity,
                      child: _buildSignatureCard(isDark),
                    ),
                  ),
                  /*
                  const SizedBox(height: 16),

                  // 9. Workflow & Status Card (matches JobOrderDetailScreen)
                  _buildWorkflowStatusCard(order, isDark, canEdit: canEdit),
                  */

                  /*
                  // 10. Work Timing History
                  if ((widget.signals.timingHistory ??
                              widget.jobsSignals?.timingHistory) !=
                          null ||
                      order.startTimestamp != null) ...[
                    const SizedBox(height: 16),
                    OrderTimingHistoryCard(
                      dao: widget.signals.timingHistory ??
                          widget.jobsSignals?.timingHistory,
                      orderType: WorkTimingEntry.orderTypeServiceOrder,
                      orderId: order.id,
                      finishLabel: 'Finish',
                      orderReference: order.accountNumber,
                      customerName: order.fullName,
                      fallbackStartTime: order.startTimestamp,
                      fallbackEndTime: order.stopTimestamp,
                      fallbackUserId: (order.visitBy?.trim().isNotEmpty == true)
                          ? order.visitBy!.trim()
                          : order.assignedEmail,
                    ),
                  ],
                  */
                  // Gene - Dec, 13, 2026: timing history now displayed in shared WorkClockCard above
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /*
  Widget _buildSubscriberCard(ServiceOrderDto order, bool isDark) {
  */
  // Gene - Dec, 8, 2026: hide SMS, Copy Address, Navigate, and Call actions on view-only or locked service orders
  Widget _buildSubscriberCard(
    ServiceOrderDto order,
    bool isDark, {
    required bool canAct,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            /*
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppTheme.primarySubtleBgDark
                        : AppTheme.primarySubtleBg,
                    borderRadius: BorderRadius.circular(8),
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
                        order.concern.toLowerCase().contains('pullout')
                            ? CupertinoIcons.arrow_right_arrow_left
                            : CupertinoIcons.wrench_fill,
                        size: 20,
                        color: AppTheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        order.concern,
                        style: context.text.labelMedium!
                            .copyWith(color: AppTheme.brandInkOf(context)),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                if (order.isUrgent)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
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
            ),
            const SizedBox(height: 12),
            Text(
              order.fullName,
              style: context.text.titleMedium,
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Text(
                  'Account: ',
                  style: context.text.bodySmall,
                ),
                Flexible(
                    child: Text(
                  order.accountNumber,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall!.copyWith(
                    fontFamily: 'JetBrains Mono',
                    fontWeight: FontWeight.w700,
                    color: AppTheme.brandInkOf(context),
                  ),
                )),
                Text(
                  ' • ${order.provider ?? order.plan ?? "Switch Fiber"}',
                  style: context.text.bodySmall,
                ),
              ],
            ),
            */
            // Gene - Nov, 23, 2026: Wrapped concern/URGENT header and account/provider line for 200% text-scale safety.
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppTheme.primarySubtleBgDark
                        : AppTheme.primarySubtleBg,
                    borderRadius: BorderRadius.circular(8),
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
                        order.concern.toLowerCase().contains('pullout')
                            ? CupertinoIcons.arrow_right_arrow_left
                            : CupertinoIcons.wrench_fill,
                        size: 20,
                        color: AppTheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          order.concern,
                          style: context.text.labelMedium!
                              .copyWith(color: AppTheme.brandInkOf(context)),
                        ),
                      ),
                    ],
                  ),
                ),
                if (order.isUrgent)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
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
            ),
            const SizedBox(height: 12),
            /*
            Text(
              order.fullName,
              style: context.text.titleMedium,
            ),
            const SizedBox(height: 2),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Account: ',
                    style: context.text.bodySmall,
                  ),
                  TextSpan(
                    text: order.accountNumber,
                    style: context.text.bodySmall!.copyWith(
                      fontFamily: 'JetBrains Mono',
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandInkOf(context),
                    ),
                  ),
                  TextSpan(
                    text:
                        ' • ${order.provider ?? order.plan ?? "Switch Fiber"}',
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
            const Divider(height: 24),
            */
            // Gene - Nov, 29, 2026: Place standard 48dp SMS and Copy Address IconButtons inline in the subscriber header to eliminate compact density while keeping #3 Hardware Swap in initial viewport.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order.fullName,
                        style: context.text.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: 'Account: ',
                              style: context.text.bodySmall,
                            ),
                            TextSpan(
                              text: order.accountNumber,
                              style: context.text.bodySmall!.copyWith(
                                fontFamily: 'JetBrains Mono',
                                fontWeight: FontWeight.w700,
                                color: AppTheme.brandInkOf(context),
                              ),
                            ),
                            TextSpan(
                              text:
                                  ' • ${order.provider ?? order.plan ?? "Switch Fiber"}',
                              style: context.text.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                /*
                if (order.contactNumber.trim().isNotEmpty)
                  IconButton(
                    key: const ValueKey('service_order_detail_sms_button'),
                    tooltip: 'SMS',
                    icon: const Icon(Icons.sms_outlined, size: 24),
                    onPressed: () => _sendSms(order),
                  ),
                if (order.address.trim().isNotEmpty ||
                    order.barangay?.trim().isNotEmpty == true ||
                    order.city?.trim().isNotEmpty == true)
                  IconButton(
                    key: const ValueKey('service_order_copy_address_button'),
                    tooltip: 'Copy Address',
                    icon: const Icon(CupertinoIcons.doc_on_clipboard, size: 24),
                    onPressed: () => _copyAddress(order, isDark),
                  ),
                */
                if (canAct && order.contactNumber.trim().isNotEmpty)
                  IconButton(
                    key: const ValueKey('service_order_detail_sms_button'),
                    tooltip: 'SMS',
                    icon: const Icon(Icons.sms_outlined, size: 24),
                    onPressed: () => _sendSms(order),
                  ),
                if (canAct &&
                    (order.address.trim().isNotEmpty ||
                        order.barangay?.trim().isNotEmpty == true ||
                        order.city?.trim().isNotEmpty == true))
                  IconButton(
                    key: const ValueKey('service_order_copy_address_button'),
                    tooltip: 'Copy Address',
                    icon: const Icon(CupertinoIcons.doc_on_clipboard, size: 24),
                    onPressed: () => _copyAddress(order, isDark),
                  ),
              ],
            ),
            const Divider(height: 16),
            /*
            // Hidden entirely when the ticket has no address (DESIGN.md,
            // Repairs), rather than a lone pin over an empty line.
            if (order.address.trim().isNotEmpty) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(CupertinoIcons.location_solid,
                      size: 20, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      order.address,
                      style: context.text.bodyMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],
            */
            /*
            // Gene - Nov, 29, 2026: Show full address (barangay/city) with inline Copy Address, plus compact phone and email rows matching JobOrderDetailScreen.
            if (order.address.trim().isNotEmpty ||
                order.barangay?.trim().isNotEmpty == true ||
                order.city?.trim().isNotEmpty == true) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(CupertinoIcons.location_solid,
                        size: 20, color: AppTheme.primary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        if (order.address.trim().isNotEmpty)
                          order.address.trim(),
                        if (order.barangay?.trim().isNotEmpty == true &&
                            !order.address
                                .toLowerCase()
                                .contains(order.barangay!.trim().toLowerCase()))
                          order.barangay!.trim(),
                        if (order.city?.trim().isNotEmpty == true &&
                            !order.address
                                .toLowerCase()
                                .contains(order.city!.trim().toLowerCase()))
                          order.city!.trim(),
                      ].join(', '),
                      style: context.text.bodyMedium,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('service_order_copy_address_button'),
                    tooltip: 'Copy Address',
                    icon: const Icon(CupertinoIcons.doc_on_clipboard, size: 20),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    constraints:
                        const BoxConstraints(minWidth: 40, minHeight: 40),
                    onPressed: () => _copyAddress(order, isDark),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
            if (order.contactNumber.trim().isNotEmpty) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.call_rounded,
                      size: 20, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      order.contactNumber.trim(),
                      style: context.text.bodyMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
            if (order.emailAddress.trim().isNotEmpty) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.alternate_email_rounded,
                      size: 20, color: AppTheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      order.emailAddress.trim(),
                      style: context.text.bodyMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 6),
            */
            // Gene - Nov, 29, 2026: Render full address row and Wrap of phone & email lines for compact initial viewport height without compact density.
            /*
            if (order.address.trim().isNotEmpty ||
                order.barangay?.trim().isNotEmpty == true ||
                order.city?.trim().isNotEmpty == true) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(CupertinoIcons.location_solid,
                        size: 20, color: AppTheme.primary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        if (order.address.trim().isNotEmpty)
                          order.address.trim(),
                        if (order.barangay?.trim().isNotEmpty == true &&
                            !order.address
                                .toLowerCase()
                                .contains(order.barangay!.trim().toLowerCase()))
                          order.barangay!.trim(),
                        if (order.city?.trim().isNotEmpty == true &&
                            !order.address
                                .toLowerCase()
                                .contains(order.city!.trim().toLowerCase()))
                          order.city!.trim(),
                      ].join(', '),
                      style: context.text.bodyMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
            ],
            if (order.contactNumber.trim().isNotEmpty ||
                order.emailAddress.trim().isNotEmpty) ...[
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (order.contactNumber.trim().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.call_rounded,
                            size: 20, color: AppTheme.primary),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            order.contactNumber.trim(),
                            style: context.text.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  if (order.emailAddress.trim().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.alternate_email_rounded,
                            size: 20, color: AppTheme.primary),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            order.emailAddress.trim(),
                            style: context.text.bodySmall,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 6),
            */
            () {
              final place = LocationService.formatDisplayPlace(
                order.address,
                barangay: order.barangay,
                city: order.city,
              );
              if (place.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(CupertinoIcons.location_solid,
                          size: 20, color: AppTheme.primary),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        place,
                        style: context.text.bodyMedium,
                      ),
                    ),
                  ],
                ),
              );
            }(),
            if (canAct) ...[
              if (order.contactNumber.trim().isNotEmpty ||
                  order.emailAddress.trim().isNotEmpty) ...[
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (order.contactNumber.trim().isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.call_rounded,
                              size: 20, color: AppTheme.primary),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              order.contactNumber.trim(),
                              style: context.text.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    if (order.emailAddress.trim().isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.alternate_email_rounded,
                              size: 20, color: AppTheme.primary),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              order.emailAddress.trim(),
                              style: context.text.bodySmall,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ] else
                const SizedBox(height: 6),
            ] else ...[
              Row(
                key: const ValueKey('service_order_detail_contact_locked'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 20,
                    color: AppTheme.secondaryInkOf(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      (widget.readOnly ||
                              order.isHistory ||
                              order.isRescheduled)
                          ? 'Contact details are hidden for this record.'
                          : order.isTimingFinished
                              ? 'Tap Start Again on the list to view contact details.'
                              : 'Start this record on the list to view contact details.',
                      style: context.text.bodySmall!.copyWith(
                        color: AppTheme.secondaryInkOf(context),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],

            // Gene - Oct 12, 2026: Added House Front Picture preview matching AppSheet blue annotation ("ADD FRONT HOUSE PIC").
            /*
            if (order.houseFrontPicture != null &&
                order.houseFrontPicture!.trim().isNotEmpty) ...[
              _buildHouseFrontPicturePreview(order.houseFrontPicture!, isDark),
              const SizedBox(height: 14),
            ],
            */
            // Gene - Nov, 25, 2026: Show House Front Picture preview when resolved from GetServiceOrderImage or local/order field.
            if ((_serverImages?.houseFrontPicture?.hasImage == true) ||
                (order.houseFrontPicture != null &&
                    order.houseFrontPicture!.trim().isNotEmpty)) ...[
              _buildHouseFrontPicturePreview(
                order.houseFrontPicture ?? '',
                isDark,
                serverBytes: _serverImages?.houseFrontPicture?.bytes,
                allowExternalNavigation: canAct,
              ),
              const SizedBox(height: 14),
            ],

            // Gene - Oct 12, 2026: Added AppSheet metadata details (Concern remarks, Support remarks, Date installed, Connection type).
            if (order.concernRemarks != null ||
                order.supportRemarks != null ||
                order.dateInstalled != null ||
                order.connectionType != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? AppTheme.darkInput : AppTheme.lightBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
                    width: 0.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (order.concernRemarks != null &&
                        order.concernRemarks!.isNotEmpty) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.report_problem_outlined,
                              size: 20, color: AppTheme.warningInkOf(context)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Concern Remarks',
                                  style: context.text.labelSmall!.copyWith(
                                    color: AppTheme.secondaryInkOf(context),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  order.concernRemarks!,
                                  style: context.text.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (order.supportRemarks != null &&
                        order.supportRemarks!.isNotEmpty) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.support_agent_rounded,
                              size: 20, color: AppTheme.infoInkOf(context)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Support Remarks',
                                  style: context.text.labelSmall!.copyWith(
                                    color: AppTheme.secondaryInkOf(context),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  order.supportRemarks!,
                                  style: context.text.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        if (order.dateInstalled != null)
                          Text(
                            'Installed: ${order.dateInstalled!.month}/${order.dateInstalled!.day}/${order.dateInstalled!.year}',
                            style: context.text.labelSmall!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                        if (order.connectionType != null &&
                            order.connectionType!.isNotEmpty)
                          Text(
                            'Connection: ${order.connectionType}',
                            style: context.text.labelSmall!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                        if (order.visitStatus != null &&
                            order.visitStatus!.isNotEmpty)
                          Text(
                            'Status: ${order.visitStatus}',
                            style: context.text.labelSmall!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            /*
            // Navigate | Call in the same order, size and ink as the job
            // detail. Navigate is ink so the sticky verb stays the one red.
            ActionPair(
              primary: SizedBox(
                height: AppTheme.primaryButtonHeight,
                child: FilledButton.icon(
                  onPressed: () => _navigateTo(order),
                  icon: const Icon(Icons.navigation_rounded, size: 22),
                  label: const Text('Navigate'),
                ),
              ),
              secondary: order.contactNumber.isNotEmpty
                  ? SizedBox(
                      height: AppTheme.primaryButtonHeight,
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            launchUrl(Uri.parse('tel:${order.contactNumber}')),
                        icon: const Icon(Icons.call_rounded, size: 22),
                        label: const Text('Call'),
                      ),
                    )
                  : null,
            ),
            */
            if (canAct)
              ActionPair(
                primary: SizedBox(
                  height: AppTheme.primaryButtonHeight,
                  child: FilledButton.icon(
                    key: const ValueKey('service_order_detail_navigate_button'),
                    onPressed: () => _navigateTo(order),
                    icon: const Icon(Icons.navigation_rounded, size: 22),
                    label: const Text('Navigate'),
                  ),
                ),
                secondary: order.contactNumber.isNotEmpty
                    ? SizedBox(
                        height: AppTheme.primaryButtonHeight,
                        child: OutlinedButton.icon(
                          key: const ValueKey(
                              'service_order_detail_call_button'),
                          onPressed: () => launchUrl(
                              Uri.parse('tel:${order.contactNumber}')),
                          icon: const Icon(Icons.call_rounded, size: 22),
                          label: const Text('Call'),
                        ),
                      )
                    : null,
              ),
            /*
            // Gene - Nov, 29, 2026: Compact SMS button row when contact number is present (Copy Address moved inline with address).
            if (order.contactNumber.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const ValueKey('service_order_detail_sms_button'),
                  onPressed: () => _sendSms(order),
                  icon: const Icon(Icons.sms_outlined, size: 20),
                  label: const Text('SMS'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                  ),
                ),
              ),
            ],
            */
          ],
        ),
      ),
    );
  }

  Future<void> _sendSms(ServiceOrderDto order) async {
    // Gene - Dec, 8, 2026: block SMS on view-only or locked service orders
    if (widget.readOnly || !order.isWorkUnlocked) return;
    final raw = order.contactNumber.trim();
    if (raw.isEmpty) return;
    final clean = raw.replaceAll(RegExp(r'[^0-9+]'), '');
    final soCode = 'SO-${order.id.toString().padLeft(4, '0')}';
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
  }

  void _copyAddress(ServiceOrderDto order, bool isDark) {
    // Gene - Dec, 8, 2026: block copying address on view-only or locked service orders
    if (widget.readOnly || !order.isWorkUnlocked) return;
    final fullAddr = [
      if (order.address.trim().isNotEmpty) order.address.trim(),
      if (order.barangay?.trim().isNotEmpty == true) order.barangay!.trim(),
      if (order.city?.trim().isNotEmpty == true) order.city!.trim(),
    ].join(', ');
    if (fullAddr.isEmpty) return;
    Clipboard.setData(ClipboardData(text: fullAddr));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Address copied to clipboard!'),
        backgroundColor: isDark ? AppTheme.darkCard : AppTheme.darkSlate,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // Gene - Nov, 29, 2026: View-only banners & Workflow/Status Change card matching JobOrderDetailScreen parity.
  Widget _buildRescheduledBanner(ServiceOrderDto order, bool isDark) {
    final detail = order.visitRemarks?.trim().isNotEmpty == true
        ? order.visitRemarks!.trim()
        : (order.supportRemarks?.trim().isNotEmpty == true
            ? order.supportRemarks!.trim()
            : null);
    final rescheduledInk = AppTheme.rescheduledInkOf(context);
    return Container(
      key: const ValueKey('service_order_rescheduled_banner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.rescheduledSubtleOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppTheme.rescheduledBorderOf(context),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.event_repeat_rounded,
            color: AppTheme.rescheduledOrange,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Rescheduled',
                  style:
                      context.text.titleSmall!.copyWith(color: rescheduledInk),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    detail,
                    style:
                        context.text.bodySmall!.copyWith(color: rescheduledInk),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  'View only. This service order is rescheduled and cannot be completed or reported on.',
                  style:
                      context.text.bodySmall!.copyWith(color: rescheduledInk),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFinishedViewOnlyBanner(ServiceOrderDto order, bool isDark) {
    final isFailed = order.isFailedOrCancelled;
    final ink = isFailed
        ? AppTheme.dangerInkOf(context)
        : AppTheme.successInkOf(context);
    return Container(
      key: const ValueKey('service_order_view_only_banner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark
            ? (isFailed
                ? const Color(0xFF3B1215)
                : const Color(0xFF059669).withValues(alpha: 0.2))
            : (isFailed ? AppTheme.dangerSubtle : AppTheme.successSubtle),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? (isFailed
                  ? const Color(0xFF7F1D1D)
                  : const Color(0xFF059669).withValues(alpha: 0.4))
              : (isFailed ? const Color(0xFFFECACA) : const Color(0xFFBBF7D0)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isFailed ? Icons.cancel_outlined : Icons.verified_rounded,
            size: 22,
            color: isFailed ? AppTheme.danger : AppTheme.success,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isFailed
                      ? 'Finished · Failed / Cancelled'
                      : 'Finished · View only',
                  style: context.text.titleSmall!.copyWith(color: ink),
                ),
                const SizedBox(height: 2),
                /*
                Text(
                  'View only. This service order is finished and kept here as your record.',
                  style: context.text.bodySmall!.copyWith(
                    color: AppTheme.secondaryInkOf(context),
                  ),
                ),
                */
                // Gene - Dec, 14, 2026: show failure reason in SO finished banner when present
                Text(
                  (isFailed && order.visitRemarks?.trim().isNotEmpty == true)
                      ? '${order.visitRemarks!.trim()} · View only. Kept here in your repair history.'
                      : 'View only. This service order is finished and kept here as your record.',
                  style: context.text.bodySmall!.copyWith(
                    color: isFailed ? ink : AppTheme.secondaryInkOf(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkflowStatusCard(
    ServiceOrderDto order,
    bool isDark, {
    required bool canEdit,
  }) {
    final assignedEmail = order.assignedEmail?.trim() ?? '';
    final statusLabel = order.isRescheduled
        ? 'Rescheduled'
        : (order.visitStatus?.trim().isNotEmpty == true
            ? order.visitStatus!.trim()
            : order.supportStatus);
    /*
    final reason = order.isRescheduled ? order.visitRemarks?.trim() : null;
    */
    // Gene - Dec, 14, 2026: display visitRemarks reason on Failed SOs in Workflow card
    final reason = (order.isRescheduled || order.isFailedOrCancelled)
        ? order.visitRemarks?.trim()
        : null;

    return Card(
      key: const ValueKey('service_order_workflow_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  'Workflow & Status',
                  style: context.text.labelMedium!.copyWith(
                    color: AppTheme.secondaryInkOf(context),
                  ),
                ),
                StatusStamp(
                  label: statusLabel,
                  color: order.isFailedOrCancelled
                      ? AppTheme.dangerInkOf(context)
                      : (order.isHistory
                          ? AppTheme.successInkOf(context)
                          : (order.isRescheduled
                              ? AppTheme.rescheduledInkOf(context)
                              : AppTheme.serviceOrderInkOf(context))),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.person_pin_rounded,
                  size: 20,
                  color: AppTheme.secondaryInkOf(context),
                ),
                const SizedBox(width: 8),
                Text('Assigned To', style: context.text.bodySmall),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    assignedEmail.isEmpty ? 'Unassigned' : assignedEmail,
                    textAlign: TextAlign.end,
                    style: context.text.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(
                  Icons.event_repeat_rounded,
                  size: 20,
                  color: AppTheme.secondaryInkOf(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Status', style: context.text.bodySmall),
                      Text(
                        reason == null || reason.isEmpty
                            ? statusLabel
                            : '$statusLabel · $reason',
                        style: context.text.titleSmall,
                      ),
                    ],
                  ),
                ),
                if (canEdit)
                  TextButton.icon(
                    key: const ValueKey('service_order_status_change'),
                    onPressed: () => _handleChangeStatus(order),
                    icon: const Icon(Icons.edit_calendar_rounded, size: 20),
                    label: const Text('Change'),
                  ),
              ],
            ),
            if (order.isRescheduled) ...[
              const SizedBox(height: 12),
              Text(
                'View only. This service order is rescheduled and cannot be completed or reported on.',
                style: context.text.bodySmall!.copyWith(
                  color: AppTheme.rescheduledInkOf(context),
                ),
              ),
            ] else if (widget.readOnly || order.isHistory) ...[
              const SizedBox(height: 12),
              Text(
                'View only. This service order is finished and cannot be changed.',
                style: context.text.bodySmall!.copyWith(
                  color: AppTheme.secondaryInkOf(context),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /*
  Future<void> _handleChangeStatus(ServiceOrderDto order) async {
    // Gene - Dec, 8, 2026: block changing status on view-only or locked service orders
    if (widget.readOnly || !order.isWorkUnlocked) return;
    final messenger = ScaffoldMessenger.of(context);
    final change = await ServiceOrderStatusChangeSheet.show(
      context,
      currentVisitStatus: order.visitStatus ?? order.supportStatus,
      currentRemarks: order.visitRemarks,
    );
    if (change == null || !mounted) return;

    final ok = await widget.signals.changeOrderStatus(
      order,
      visitStatus: change.visitStatus,
      visitRemarks: change.visitRemarks,
    );
    if (!mounted) return;
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            widget.signals.syncError.value ?? 'Failed to update status',
          ),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    _isApplyingProgrammaticText = true;
    try {
      setState(() {
        _visitStatus = _normalizeVisitStatus(change.visitStatus);
        if (change.visitRemarks?.trim().isNotEmpty == true) {
          _remarksController.text = change.visitRemarks!.trim();
        }
        _hasUnsavedChanges = false;
      });
    } finally {
      _isApplyingProgrammaticText = false;
    }

    messenger.showSnackBar(
      SnackBar(
        content: Text(
          change.visitStatus == 'Rescheduled'
              ? 'Marked Rescheduled · ${change.visitRemarks}'
              : 'Marked ${change.visitStatus}',
        ),
      ),
    );
  }
  */
  // Gene - Dec, 14, 2026: support initialVisitStatus, confirm Failed, and pop back on Failed
  Future<void> _handleChangeStatus(
    ServiceOrderDto order, {
    String? initialVisitStatus,
  }) async {
    if (widget.readOnly || !order.isWorkUnlocked) return;
    final messenger = ScaffoldMessenger.of(context);
    /*
    final change = await ServiceOrderStatusChangeSheet.show(
      context,
      currentVisitStatus: order.visitStatus ?? order.supportStatus,
      currentRemarks: order.visitRemarks,
      initialVisitStatus: initialVisitStatus,
    );
    if (change == null || !mounted) return;
    */
    // Gene - Dec, 15, 2026: pass Who Visited defaults and technician list to SO status sheet
    final change = await ServiceOrderStatusChangeSheet.show(
      context,
      currentVisitStatus: order.visitStatus ?? order.supportStatus,
      currentRemarks: order.visitRemarks,
      initialVisitStatus: initialVisitStatus,
      currentVisitBy: _visitBy ?? order.visitBy,
      defaultVisitBy: AuthSignals.instance.currentUser.value?.fullName ??
          widget.signals.technicianEmail.value,
      technicians: _availableTechnicians,
    );
    if (change == null || !mounted) return;

    if (change.visitStatus == 'Failed') {
      final soCode = 'SO-${order.id.toString().padLeft(4, '0')}';
      final reasonText = change.visitRemarks?.trim();
      final reasonNote =
          (reasonText != null && reasonText.isNotEmpty) ? ' ($reasonText)' : '';
      final confirmed = await showConfirmDialog(
        context,
        title: 'Mark as Failed?',
        message:
            '$soCode for ${order.fullName} will be marked Failed$reasonNote and moved to your repair history. This cannot be undone from the app.',
        confirmLabel: 'Mark Failed',
        destructive: true,
      );
      if (confirmed != true || !mounted) return;
    }

    /*
    final ok = await widget.signals.changeOrderStatus(
      order,
      visitStatus: change.visitStatus,
      visitRemarks: change.visitRemarks,
    );
    */
    final ok = await widget.signals.changeOrderStatus(
      order,
      visitStatus: change.visitStatus,
      visitBy: change.visitBy,
      visitRemarks: change.visitRemarks,
    );
    if (!mounted) return;
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            widget.signals.syncError.value ?? 'Failed to update status',
          ),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    _isApplyingProgrammaticText = true;
    try {
      setState(() {
        _visitStatus = _normalizeVisitStatus(change.visitStatus);
        if (change.visitBy?.trim().isNotEmpty == true) {
          _visitBy = change.visitBy!.trim();
        }
        if (change.visitRemarks?.trim().isNotEmpty == true) {
          _remarksController.text = change.visitRemarks!.trim();
        }
        _hasUnsavedChanges = false;
      });
    } finally {
      _isApplyingProgrammaticText = false;
    }

    if (change.visitStatus == 'Failed') {
      _draftDebounce?.cancel();
      await DraftStorageService.instance.clearDraft(_draftKey);
      if (!mounted) return;
    }
    HapticFeedback.mediumImpact().catchError((_) {});

    final feedback = switch (change.visitStatus) {
      'Rescheduled' => 'Marked Rescheduled · ${change.visitRemarks}',
      'Failed' => 'Marked Failed · ${change.visitRemarks}. Moved to History.',
      _ => 'Marked ${change.visitStatus}',
    };
    messenger.showSnackBar(
      SnackBar(
        content: Text(feedback),
        behavior: SnackBarBehavior.floating,
      ),
    );
    if (change.visitStatus == 'Failed' && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  /// Pinned coordinates when the ticket has them, else the written address,
  /// the same fallback the repair card uses.
  Future<void> _navigateTo(ServiceOrderDto order) {
    // Gene - Dec, 8, 2026: block map navigation on view-only or locked service orders
    if (widget.readOnly || !order.isWorkUnlocked) return Future<void>.value();
    final latLng = order.latLng;
    if (latLng != null) {
      return MapNavigationService.navigateTo(latLng, label: order.fullName);
    }
    final fullAddr =
        '${order.address}${order.barangay != null ? ", ${order.barangay}" : ""}${order.city != null ? ", ${order.city}" : ""}, Philippines';
    return MapNavigationService.navigateToAddress(fullAddr);
  }

  /*
  // Gene - Oct 12, 2026: Added House Front Picture thumbnail preview and full-screen viewer per AppSheet Page 4 requirement.
  Widget _buildHouseFrontPicturePreview(String picture, bool isDark) {
    final clean = picture.trim();
    final bytes = PhotoStorageService.instance.resolveBytes(clean) ??
        DataUrl.decode(clean);
    final isHttp = clean.startsWith('http://') || clean.startsWith('https://');
  */
  // Gene - Nov, 25, 2026: Prefer fetched GetServiceOrderImage bytes for House Front preview and open remote URLs in closeable photo viewer.
  Widget _buildHouseFrontPicturePreview(
    String picture,
    bool isDark, {
    Uint8List? serverBytes,
    bool allowExternalNavigation = true,
  }) {
    final clean = picture.trim();
    final bytes = serverBytes ??
        PhotoStorageService.instance.resolveBytes(clean) ??
        DataUrl.decode(clean);
    final isHttp = clean.startsWith('http://') || clean.startsWith('https://');

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkInput : AppTheme.lightBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Row(
              children: [
                const Icon(CupertinoIcons.house_fill,
                    size: 20, color: AppTheme.primary),
                const SizedBox(width: 8),
                Text(
                  'House Front Picture',
                  style: context.text.labelMedium!.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          InkWell(
            onTap: () {
              if (bytes != null) {
                // showPhotoViewer(context, bytes, title: 'House Front Picture');
                showPhotoViewer(
                  context,
                  bytes,
                  title: 'House Front Picture',
                  allowExternalNavigation: allowExternalNavigation,
                );
              } else if (isHttp) {
                /*
                showPhotoViewer(
                  context,
                  Uint8List(0),
                  title: 'House Front Picture',
                  imageUrl: clean,
                );
                */
                showPhotoViewer(
                  context,
                  Uint8List(0),
                  title: 'House Front Picture',
                  imageUrl: clean,
                  allowExternalNavigation: allowExternalNavigation,
                );
              }
            },
            child: SizedBox(
              height: 180,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (bytes != null)
                    Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                    )
                  else if (isHttp)
                    Image.network(
                      clean,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(CupertinoIcons.link,
                                size: 28, color: AppTheme.primary),
                            const SizedBox(height: 8),
                            Text(
                              'Tap to open photo link',
                              style: context.text.labelSmall!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.cloud_done_outlined,
                              size: 28,
                              color: AppTheme.secondaryInkOf(context),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Photo stored on server',
                              style: context.text.labelSmall!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(CupertinoIcons.zoom_in,
                              size: 20, color: Colors.white),
                          const SizedBox(width: 4),
                          Text(
                            'Pinch / Zoom',
                            style: context.text.labelSmall!.copyWith(
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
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

  /*
  Widget _buildPlantAndHardwareCard(ServiceOrderDto order, bool isDark) {
  */
  // Gene - Dec, 8, 2026: hide Open NAP pole action when service order is view-only or locked
  Widget _buildPlantAndHardwareCard(
    ServiceOrderDto order,
    bool isDark, {
    required bool canAct,
  }) {
    final borderColor = isDark ? AppTheme.borderDark : AppTheme.borderLight;
    final muted = AppTheme.secondaryInkOf(context);
    final lcpText = order.lcp?.isNotEmpty == true ? order.lcp! : 'Unassigned';
    final napText = order.nap?.isNotEmpty == true ? order.nap! : 'Unassigned';
    final portText =
        order.port?.isNotEmpty == true ? order.port! : 'Unassigned';
    final ontText = order.routerModel?.isNotEmpty == true
        ? order.routerModel!
        : (order.routerModemSN?.isNotEmpty == true
            ? order.routerModemSN!
            : 'Pending Inspection');

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.hub_outlined,
                    size: 20, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Plant & Hardware Allocation',
                    style: context.text.titleMedium,
                  ),
                ),
                if (order.vlan != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: isDark ? AppTheme.darkInput : AppTheme.fillLight,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: borderColor, width: 0.5),
                    ),
                    child: Text(
                      'VLAN ${order.vlan}',
                      style: context.text.labelMedium!.copyWith(
                        fontFamily: 'JetBrains Mono',
                        color: AppTheme.infoInkOf(context),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),

            // Modern 2x2 Instrument Grid Partitioned by Hairlines
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor, width: 0.5),
                color:
                    isDark ? const Color(0xFF14171F) : const Color(0xFFF8FAFC),
              ),
              child: Column(
                children: [
                  // Row 1: LCP & NAP
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.storage_rounded,
                                        size: 20, color: muted),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        'LCP CABINET',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            context.text.labelSmall!.copyWith(
                                          color: muted,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  lcpText,
                                  style: context.text.titleSmall!.copyWith(
                                    fontFamily: 'JetBrains Mono',
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        VerticalDivider(
                            width: 0.5, thickness: 0.5, color: borderColor),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.alt_route_rounded,
                                        size: 20, color: muted),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        'NAP BOX',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            context.text.labelSmall!.copyWith(
                                          color: muted,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  napText,
                                  style: context.text.titleSmall!.copyWith(
                                    fontFamily: 'JetBrains Mono',
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 0.5, thickness: 0.5, color: borderColor),
                  // Row 2: Port & ONT
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.settings_ethernet_rounded,
                                        size: 20, color: muted),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        'NAP PORT',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            context.text.labelSmall!.copyWith(
                                          color: muted,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  portText,
                                  style: context.text.titleSmall!.copyWith(
                                    fontFamily: 'JetBrains Mono',
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        VerticalDivider(
                            width: 0.5, thickness: 0.5, color: borderColor),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.router_rounded,
                                        size: 20, color: muted),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        'ONT / MODEM',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            context.text.labelSmall!.copyWith(
                                          color: muted,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  ontText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.titleSmall!.copyWith(
                                    fontFamily: 'JetBrains Mono',
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Gene - Nov, 23, 2026: One-tap deep link from repair ticket's assigned NAP to its Plant pole details.
            /*
            if (widget.lcpNapSignals != null)
            */
            if (canAct && widget.lcpNapSignals != null)
              Builder(
                builder: (context) {
                  final locations = widget.lcpNapSignals!.allLocations.value;
                  final matched = findMatchingNapLocation(
                        locations,
                        napName: order.nap,
                        lcpName: order.lcp,
                      ) ??
                      findMatchingNapLocation(
                        locations,
                        napName: order.newNAP,
                        lcpName: order.newLCP,
                      );
                  if (matched == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: const ValueKey(
                            'service_order_open_nap_pole_button'),
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => LcpNapDetailScreen(
                                locationId: matched.id,
                                signals: widget.lcpNapSignals!,
                                jobsSignals: widget.jobsSignals,
                                serviceOrdersSignals: widget.signals,
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.hub_outlined, size: 20),
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                'Open ${matched.lcpNap} pole',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.chevron_right_rounded, size: 20),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  // Gene - Nov, 25, 2026: Added structured Field Repair Report card covering visit status, repair category, crew partner, service charge, diagnostic remarks, and optional plant/plan reassignment.
  Widget _buildRepairReportCard(ServiceOrderDto order, bool isDark) {
    final borderColor = isDark ? AppTheme.borderDark : AppTheme.borderLight;
    final lcpItems = _availableLcps.map((e) => e.name).toList();
    final napItems = _availableNaps.map((e) => e.name).toList();
    final portItems = _availablePorts.map((e) => e.name).toList();
    final planItems = _availablePlans.map((e) => e.name).toList();
    final techItems = ['None', ..._availableTechnicians];

    return Card(
      key: const ValueKey('service_order_repair_report_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.assignment_turned_in_outlined,
                    size: 20, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Field Repair Report',
                    style: context.text.titleMedium,
                  ),
                ),
              ],
            ),
            /*
            const SizedBox(height: 12),
            Text(
              'Visit Status',
              style: context.text.labelMedium!.copyWith(
                color: AppTheme.secondaryInkOf(context),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final status in _visitStatusOptions)
                  ChoiceChip(
                    key: ValueKey(
                        'service_order_visit_status_${status.toLowerCase().replaceAll(' ', '_')}'),
                    label: Text(status),
                    selected: _visitStatus == status,
                    onSelected: (selected) {
                      if (!selected) return;
                      setState(() => _visitStatus = status);
                      _markDirtyAndSave();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 14),
            */
            // Gene - Dec, 15, 2026: show Concern in its own read-only field separate from Repair Category, and drop redundant Visit Status chips
            const SizedBox(height: 12),
            InputDecorator(
              key: const ValueKey('service_order_concern_field'),
              decoration: const InputDecoration(
                labelText: 'Concern',
                prefixIcon: Icon(Icons.report_problem_outlined, size: 20),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              ),
              child: Text(
                order.concern.trim().isNotEmpty
                    ? order.concern.trim()
                    : 'Unspecified',
                style: context.text.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 12),
            PickerField(
              key: const ValueKey('service_order_repair_category_field'),
              label: 'Repair Category',
              value: _repairCategory?.trim(),
              placeholder: 'Select repair category...',
              icon: Icons.build_circle_outlined,
              onTap: () async {
                final picked = await SearchablePickerSheet.show<String>(
                  context,
                  title: 'Select Repair Category',
                  icon: Icons.build_circle_outlined,
                  searchHint: 'Filter repair categories...',
                  items: _repairCategoryOptions,
                  titleOf: (c) => c,
                  matches: (c, q) => c.toLowerCase().contains(q),
                  isSelected: (c) =>
                      c.toLowerCase() ==
                      (_repairCategory ?? '').trim().toLowerCase(),
                  emptyMessage: (q) => 'No category matching "$q"',
                );
                if (picked != null && mounted) {
                  /*
                  // Gene - Dec, 14, 2026: auto-expand reassignment and refresh ports only for Transfer LCP / NAP
                  setState(() {
                    _repairCategory = picked;
                    _plantReassignmentExpanded =
                        _isTransferLcpNapCategory(picked);
                  });
                  */
                  // Gene - Dec, 15, 2026: expand plant reassignment for Transfer LCP/NAP and Retain
                  setState(() {
                    _repairCategory = picked;
                    _plantReassignmentExpanded =
                        _showsPlantReassignment(picked);
                  });
                  // Gene - Dec, 18, 2026: seed remarks from pulloutRemarks when switching to Pullout with blank remarks
                  if (_isPulloutCategory(picked) &&
                      _remarksController.text.trim().isEmpty &&
                      _pulloutRemarksController.text.trim().isNotEmpty) {
                    _isApplyingProgrammaticText = true;
                    try {
                      _remarksController.text = _pulloutRemarksController.text;
                    } finally {
                      _isApplyingProgrammaticText = false;
                    }
                  }
                  if (_plantReassignmentExpanded) {
                    unawaited(_portService.refreshUsedPorts());
                    unawaited(
                      _refreshNewBoxAvailability(
                        order,
                        resetIfInvalid: false,
                      ),
                    );
                  }
                  _markDirtyAndSave();
                }
              },
            ),
            const SizedBox(height: 12),
            PickerField(
              key: const ValueKey('service_order_visit_with_field'),
              label: 'Crew Partner (Visit With)',
              value: _visitWith?.trim(),
              placeholder: 'Optional companion technician...',
              icon: Icons.group_outlined,
              onTap: () async {
                final picked = await SearchablePickerSheet.show<String>(
                  context,
                  title: 'Select Crew Partner',
                  icon: Icons.group_outlined,
                  searchHint: 'Search technician name...',
                  items: techItems,
                  titleOf: (t) => t,
                  matches: (t, q) => t.toLowerCase().contains(q),
                  isSelected: (t) =>
                      (_visitWith == null && t == 'None') ||
                      (_visitWith != null &&
                          t.toLowerCase() == _visitWith!.trim().toLowerCase()),
                  emptyMessage: (q) => 'No technician matching "$q"',
                );
                if (picked != null && mounted) {
                  setState(() {
                    _visitWith = picked == 'None' ? null : picked;
                  });
                  _markDirtyAndSave();
                }
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('service_order_visit_with_others_field'),
              controller: _visitWithOthersController,
              decoration: const InputDecoration(
                labelText: 'Other Crew / Helper (Optional)',
                hintText: 'Names not in technician list',
                prefixIcon: Icon(Icons.person_add_alt_1_outlined, size: 20),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('service_order_service_charge_field'),
              controller: _serviceChargeController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
              ],
              decoration: const InputDecoration(
                labelText: 'Service Charge (PHP)',
                hintText: '0.00',
                prefixIcon: Icon(Icons.payments_outlined, size: 20),
              ),
            ),
            if (!_isPulloutCategory(_repairCategory)) ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('service_order_connection_remarks_field'),
                controller: _connectionRemarksController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Connection / Diagnostic Remarks',
                  hintText: 'e.g. Optical reading -19.2 dBm; LOS cleared',
                  prefixIcon: Icon(Icons.network_check_rounded, size: 20),
                ),
              ),
            ],
            // Gene - Dec, 18, 2026: show Retrieved Materials (model, modem S/N with scanner, optional CPE S/N) for Pullout; remarks use unified Technician / Pullout Remarks card
            if (_isPulloutCategory(_repairCategory)) ...[
              const SizedBox(height: 14),
              Text(
                'Retrieved Materials',
                style: context.text.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              PickerField(
                key: const ValueKey('pullout_router_model_field'),
                label: 'Pullout Modem Model (Old)',
                value: _pulloutRouterModel?.trim(),
                placeholder: 'Select retrieved modem model...',
                icon: Icons.devices_other_rounded,
                onTap: () async {
                  final picked = await RouterModelPicker.show(
                    context,
                    routers: _availableRouters,
                    selected: _pulloutRouterModel,
                  );
                  if (picked != null && mounted) {
                    setState(() => _pulloutRouterModel = picked);
                    _markDirtyAndSave();
                  }
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('pullout_modem_sn_field'),
                controller: _pulloutSnController,
                style: const TextStyle(fontFamily: 'JetBrains Mono'),
                decoration: InputDecoration(
                  labelText: 'Pullout Modem Serial Number (Old)',
                  prefixIcon: const Icon(Icons.qr_code_rounded, size: 20),
                  suffixIcon: IconButton(
                    key: const ValueKey('scan_pullout_serial_button'),
                    tooltip: 'Scan Old Modem Serial',
                    icon: const Icon(
                      Icons.qr_code_scanner_rounded,
                      color: AppTheme.primary,
                      size: 22,
                    ),
                    onPressed: () => _handleScanSerial(_pulloutSnController),
                  ),
                  hintText: 'e.g. HWTC991823 or ZTE88301',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('pullout_cpe_sn_field'),
                controller: _pulloutCpeSnController,
                style: const TextStyle(fontFamily: 'JetBrains Mono'),
                decoration: InputDecoration(
                  labelText: 'Pullout CPE Serial Number (Optional)',
                  prefixIcon: const Icon(Icons.qr_code_2_rounded, size: 20),
                  suffixIcon: IconButton(
                    key: const ValueKey('scan_pullout_cpe_serial_button'),
                    tooltip: 'Scan Pullout CPE Serial',
                    icon: const Icon(
                      Icons.qr_code_scanner_rounded,
                      color: AppTheme.primary,
                      size: 22,
                    ),
                    onPressed: () => _handleScanSerial(_pulloutCpeSnController),
                  ),
                  hintText: 'If different from router S/N',
                ),
              ),
            ],
            /*
            // Gene - Dec, 14, 2026: show Plant / Plan Reassignment section only for Transfer LCP / NAP
            if (_isTransferLcpNapCategory(_repairCategory)) ...[
            */
            // Gene - Dec, 15, 2026: show Plant / Plan Reassignment for Transfer LCP/NAP and Retain
            if (_showsPlantReassignment(_repairCategory)) ...[
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: isDark ? AppTheme.darkInput : AppTheme.lightBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: borderColor, width: 0.5),
                ),
                child: Column(
                  children: [
                    InkWell(
                      key: const ValueKey(
                          'service_order_plant_reassignment_toggle'),
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        final expanding = !_plantReassignmentExpanded;
                        setState(() => _plantReassignmentExpanded = expanding);
                        if (expanding) {
                          unawaited(_portService.refreshUsedPorts());
                          unawaited(
                            _refreshNewBoxAvailability(
                              order,
                              resetIfInvalid: false,
                            ),
                          );
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        child: Row(
                          children: [
                            const Icon(Icons.swap_calls_rounded,
                                size: 20, color: AppTheme.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Plant / Plan Reassignment (Transfer / Upgrade)',
                                style: context.text.titleSmall!.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Icon(
                              _plantReassignmentExpanded
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                              size: 24,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_plantReassignmentExpanded)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        child: Column(
                          children: [
                            const Divider(height: 1),
                            const SizedBox(height: 12),
                            PickerField(
                              key:
                                  const ValueKey('service_order_new_lcp_field'),
                              label: 'New LCP Cabinet',
                              value: _newLcp?.trim(),
                              placeholder:
                                  'Keep current (${order.lcp ?? "None"})',
                              icon: Icons.storage_rounded,
                              onTap: () async {
                                final picked =
                                    await SearchablePickerSheet.show<String>(
                                  context,
                                  title: 'Select New LCP',
                                  icon: Icons.storage_rounded,
                                  searchHint: 'Filter LCP cabinets...',
                                  items: lcpItems,
                                  titleOf: (v) => v,
                                  matches: (v, q) =>
                                      v.toLowerCase().contains(q),
                                  isSelected: (v) =>
                                      v.toLowerCase() ==
                                      (_newLcp ?? '').trim().toLowerCase(),
                                  emptyMessage: (q) => 'No LCP matching "$q"',
                                );
                                if (picked != null && mounted) {
                                  final changed = picked.trim().toLowerCase() !=
                                      (_newLcp ?? '').trim().toLowerCase();
                                  setState(() {
                                    _newLcp = picked;
                                    if (changed) {
                                      _newNap = null;
                                      _newPort = null;
                                      _newBoxAvailability = null;
                                    }
                                  });
                                  _markDirtyAndSave();
                                  if (changed) {
                                    unawaited(
                                      _refreshNewBoxAvailability(
                                        order,
                                        resetIfInvalid: true,
                                      ),
                                    );
                                  }
                                }
                              },
                            ),
                            const SizedBox(height: 10),
                            PickerField(
                              key:
                                  const ValueKey('service_order_new_nap_field'),
                              label: 'New NAP Box',
                              value: _newNap?.trim(),
                              placeholder:
                                  'Keep current (${order.nap ?? "None"})',
                              icon: Icons.alt_route_rounded,
                              onTap: () async {
                                final picked =
                                    await SearchablePickerSheet.show<String>(
                                  context,
                                  title: 'Select New NAP',
                                  icon: Icons.alt_route_rounded,
                                  searchHint: 'Filter NAP boxes...',
                                  items: napItems,
                                  titleOf: (v) => v,
                                  matches: (v, q) =>
                                      v.toLowerCase().contains(q),
                                  isSelected: (v) =>
                                      v.toLowerCase() ==
                                      (_newNap ?? '').trim().toLowerCase(),
                                  emptyMessage: (q) => 'No NAP matching "$q"',
                                );
                                if (picked != null && mounted) {
                                  final changed = picked.trim().toLowerCase() !=
                                      (_newNap ?? '').trim().toLowerCase();
                                  setState(() {
                                    _newNap = picked;
                                    if (changed) _newPort = null;
                                  });
                                  _markDirtyAndSave();
                                  unawaited(_portService.refreshUsedPorts());
                                  unawaited(
                                    _refreshNewBoxAvailability(
                                      order,
                                      resetIfInvalid: true,
                                    ),
                                  );
                                }
                              },
                            ),
                            const SizedBox(height: 10),
                            PickerField(
                              key: const ValueKey(
                                  'service_order_new_port_field'),
                              label: 'New NAP Port',
                              value: _newPort?.trim(),
                              placeholder:
                                  'Keep current (${order.port ?? "None"})',
                              icon: Icons.settings_ethernet_rounded,
                              onTap: () async {
                                if (_newBoxAvailability == null &&
                                    _effectiveNewLcp(order).isNotEmpty &&
                                    _effectiveNewNap(order).isNotEmpty) {
                                  await _refreshNewBoxAvailability(
                                    order,
                                    resetIfInvalid: false,
                                  );
                                  if (!mounted) return;
                                }
                                final boxAvail = _newBoxAvailability;
                                if (boxAvail != null &&
                                    boxAvail.ports.isNotEmpty) {
                                  final pickedItem = await SearchablePickerSheet
                                      .show<PortStatusItem>(
                                    context,
                                    title: 'Select New Port',
                                    icon: Icons.settings_ethernet_rounded,
                                    searchHint: 'Filter ports...',
                                    items: boxAvail.ports,
                                    titleOf: (p) => p.port,
                                    subtitleOf: (p) => p.disabled
                                        ? (p.billingStatus?.isNotEmpty == true
                                            ? 'Occupied (${p.billingStatus})'
                                            : 'Occupied')
                                        : 'Available',
                                    matches: (p, q) =>
                                        p.port.toLowerCase().contains(q),
                                    isSelected: (p) =>
                                        PortAvailabilityService.samePort(
                                      p.port,
                                      _newPort,
                                    ),
                                    isDisabled: (p) => p.disabled,
                                    badgeOf: (p) =>
                                        p.disabled ? 'In Use' : null,
                                    headerBanner: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: boxAvail.isFull
                                            ? (isDark
                                                ? AppTheme.fillDark
                                                : AppTheme.dangerSubtle)
                                            : AppTheme.fillOf(context),
                                        borderRadius: BorderRadius.circular(
                                          AppTheme.radiusStamp,
                                        ),
                                      ),
                                      child: Text(
                                        boxAvail.isFull
                                            ? 'NAP Full (0 of ${boxAvail.portTotal} ports available)'
                                            : '${boxAvail.availableCount} of ${boxAvail.portTotal} ports available (${boxAvail.lcpNap})',
                                        style: context.text.bodySmall!.copyWith(
                                          color: boxAvail.isFull
                                              ? AppTheme.dangerInkOf(context)
                                              : AppTheme.secondaryInkOf(
                                                  context),
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    emptyMessage: (q) =>
                                        'No port matching "$q"',
                                  );
                                  if (pickedItem != null &&
                                      !pickedItem.disabled &&
                                      mounted) {
                                    setState(() => _newPort = pickedItem.port);
                                    _markDirtyAndSave();
                                  }
                                  return;
                                }

                                final picked =
                                    await SearchablePickerSheet.show<String>(
                                  context,
                                  title: 'Select New Port',
                                  icon: Icons.settings_ethernet_rounded,
                                  searchHint: 'Filter ports...',
                                  items: portItems,
                                  titleOf: (v) => v,
                                  matches: (v, q) =>
                                      v.toLowerCase().contains(q),
                                  isSelected: (v) =>
                                      v.toLowerCase() ==
                                      (_newPort ?? '').trim().toLowerCase(),
                                  emptyMessage: (q) => 'No port matching "$q"',
                                );
                                if (picked != null && mounted) {
                                  setState(() => _newPort = picked);
                                  _markDirtyAndSave();
                                }
                              },
                            ),
                            if (_loadingNewPortAvailability)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    'Checking port availability...',
                                    style: context.text.bodySmall,
                                  ),
                                ),
                              )
                            else if (_newBoxAvailability != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    _newBoxAvailability!.isFull
                                        ? 'NAP Full (0 of ${_newBoxAvailability!.portTotal} ports available)'
                                        : '${_newBoxAvailability!.availableCount} of ${_newBoxAvailability!.portTotal} ports available',
                                    style: context.text.bodySmall!.copyWith(
                                      color: _newBoxAvailability!.isFull
                                          ? AppTheme.dangerInkOf(context)
                                          : AppTheme.secondaryInkOf(context),
                                      fontWeight: _newBoxAvailability!.isFull
                                          ? FontWeight.w600
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            const SizedBox(height: 10),
                            TextFormField(
                              key: const ValueKey(
                                  'service_order_new_vlan_field'),
                              controller: _newVlanController,
                              decoration: InputDecoration(
                                labelText: 'New VLAN',
                                hintText: order.vlan?.isNotEmpty == true
                                    ? 'Current: ${order.vlan}'
                                    : 'e.g. 100',
                                prefixIcon:
                                    const Icon(Icons.lan_outlined, size: 20),
                              ),
                            ),
                            const SizedBox(height: 10),
                            PickerField(
                              key: const ValueKey(
                                  'service_order_new_plan_field'),
                              label: 'New Plan (Migration / Upgrade)',
                              value: _newPlan?.trim(),
                              placeholder:
                                  'Keep current (${order.plan ?? "None"})',
                              icon: Icons.speed_rounded,
                              onTap: () async {
                                final picked =
                                    await SearchablePickerSheet.show<String>(
                                  context,
                                  title: 'Select New Plan',
                                  icon: Icons.speed_rounded,
                                  searchHint: 'Filter broadband plans...',
                                  items: planItems,
                                  titleOf: (v) => v,
                                  matches: (v, q) =>
                                      v.toLowerCase().contains(q),
                                  isSelected: (v) =>
                                      v.toLowerCase() ==
                                      (_newPlan ?? '').trim().toLowerCase(),
                                  emptyMessage: (q) => 'No plan matching "$q"',
                                );
                                if (picked != null && mounted) {
                                  setState(() => _newPlan = picked);
                                  _markDirtyAndSave();
                                }
                              },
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
    );
  }

  /*
  Widget _buildHardwareSwapCard(ServiceOrderDto order, bool isDark) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.swap_horiz_rounded,
                    size: 18, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Hardware Swap / Pullout',
                      style: context.text.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _pulloutSnController,
              style: const TextStyle(fontFamily: 'JetBrains Mono'),
              decoration: InputDecoration(
                labelText: 'Pullout Modem Serial Number (Old)',
                prefixIcon: const Icon(Icons.qr_code_rounded, size: 20),
                suffixIcon: IconButton(
                  key: const ValueKey('scan_pullout_serial_button'),
                  tooltip: 'Scan Old Modem Serial',
                  icon: const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: AppTheme.primary,
                    size: 22,
                  ),
                  onPressed: () => _handleScanSerial(_pulloutSnController),
                ),
                hintText: 'e.g. HWTC991823 or ZTE88301',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _newSnController,
              style: const TextStyle(fontFamily: 'JetBrains Mono'),
              decoration: InputDecoration(
                labelText: 'Replacement Modem Serial Number (New)',
                prefixIcon: const Icon(Icons.router_outlined, size: 20),
                suffixIcon: IconButton(
                  key: const ValueKey('scan_replacement_serial_button'),
                  tooltip: 'Scan Replacement Modem Serial',
                  icon: const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: AppTheme.primary,
                    size: 22,
                  ),
                  onPressed: () => _handleScanSerial(_newSnController),
                ),
                hintText: 'e.g. HWTC2026889',
              ),
            ),
            const SizedBox(height: 12),
            // Same searchable sheet as the report's ONT model and NAP box
            // pickers. A model the catalog no longer lists is kept at the
            // top of the sheet so what is on file stays visible.
            PickerField(
              key: const ValueKey('router_model_field'),
              label: 'Approved Replacement Model',
              value: _selectedRouterModel?.trim(),
              placeholder: 'Select or filter model...',
              icon: Icons.router_rounded,
              onTap: () async {
                final picked = await RouterModelPicker.show(
                  context,
                  routers: _availableRouters,
                  selected: _selectedRouterModel,
                );
                if (picked != null && mounted) {
                  setState(() => _selectedRouterModel = picked);
                  _markDirtyAndSave();
                }
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('pullout_remarks_field'),
              controller: _pulloutRemarksController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Pullout Remarks / Retrieved Hardware Status',
                hintText:
                    'e.g. Modem recovered with power supply; optical patch cord intact',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('technician_remarks_field'),
              controller: _remarksController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Technician Remarks / Work Performed',
                hintText:
                    'e.g. Replaced faulty ONU, re-spliced fast connector on Port 4',
              ),
            ),
            // Gene - Nov, 23, 2026: Added 1-tap repair quick-remark ActionChips below remarks field.
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final phrase in const [
                  'Re-spliced drop cable',
                  'Replaced patch cord',
                  'Replaced SC/APC connector',
                  'Replaced faulty ONT',
                  'Relocated router',
                  'Transferred NAP port',
                  'Rebooted / reconfigured ONT',
                  'Optical reading restored normal',
                ])
                  ActionChip(
                    label: Text(phrase),
                    onPressed: () => _appendQuickRemark(phrase),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
  */

  // Gene - Dec, 14, 2026: separate Technician Remarks into its own card so swap fields can be gated
  // Gene - Dec, 18, 2026: unify Pullout remarks into Technician / Pullout Remarks
  Widget _buildTechnicianRemarksCard(bool isDark) {
    final isPullout = _isPulloutCategory(_repairCategory);
    final quickPhrases = isPullout
        ? const [
            'Modem recovered with power supply',
            'Optical patch cord retrieved',
            'Drop cable disconnected',
            'CPE serial verified',
            'No power adapter retrieved',
          ]
        : const [
            'Re-spliced drop cable',
            'Replaced patch cord',
            'Replaced SC/APC connector',
            'Replaced faulty ONT',
            'Relocated router',
            'Transferred NAP port',
            'Rebooted / reconfigured ONT',
            'Optical reading restored normal',
          ];

    return Card(
      key: const ValueKey('service_order_technician_remarks_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.notes_rounded,
                    size: 20, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      isPullout
                          ? 'Technician / Pullout Remarks'
                          : 'Technician Remarks',
                      style: context.text.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextFormField(
              key: const ValueKey('technician_remarks_field'),
              controller: _remarksController,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: isPullout
                    ? 'Technician / Pullout Remarks'
                    : 'Technician Remarks / Work Performed',
                hintText: isPullout
                    ? 'e.g. Modem recovered with power supply; drop cable disconnected'
                    : 'e.g. Replaced faulty ONU, re-spliced fast connector on Port 4',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final phrase in quickPhrases)
                  ActionChip(
                    label: Text(phrase),
                    onPressed: () => _appendQuickRemark(phrase),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /*
  // Gene - Dec, 14, 2026: keep Hardware Swap / Pullout fields in dedicated card shown only for Change Modem
  Widget _buildHardwareSwapCard(ServiceOrderDto order, bool isDark) {
  */
  // Gene - Dec, 15, 2026: show new modem serial and model for Retain without old pullout fields
  Widget _buildHardwareSwapCard(ServiceOrderDto order, bool isDark) {
    final isRetain = _isRetainCategory(_repairCategory);
    return Card(
      key: const ValueKey('service_order_hardware_swap_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.swap_horiz_rounded,
                    size: 20, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      isRetain
                          ? 'New Modem Details'
                          : 'Hardware Swap / Pullout',
                      style: context.text.titleMedium),
                ),
              ],
            ),
            if (!isRetain) ...[
              const SizedBox(height: 14),
              TextFormField(
                controller: _pulloutSnController,
                style: const TextStyle(fontFamily: 'JetBrains Mono'),
                decoration: InputDecoration(
                  labelText: 'Pullout Modem Serial Number (Old)',
                  prefixIcon: const Icon(Icons.qr_code_rounded, size: 20),
                  suffixIcon: IconButton(
                    key: const ValueKey('scan_pullout_serial_button'),
                    tooltip: 'Scan Old Modem Serial',
                    icon: const Icon(
                      Icons.qr_code_scanner_rounded,
                      color: AppTheme.primary,
                      size: 22,
                    ),
                    onPressed: () => _handleScanSerial(_pulloutSnController),
                  ),
                  hintText: 'e.g. HWTC991823 or ZTE88301',
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _newSnController,
              style: const TextStyle(fontFamily: 'JetBrains Mono'),
              onChanged: (val) => unawaited(_checkNewSerialVanMatch(val)),
              decoration: InputDecoration(
                labelText: 'Replacement Modem Serial Number (New)',
                prefixIcon: const Icon(Icons.router_outlined, size: 20),
                suffixIcon: IconButton(
                  key: const ValueKey('scan_replacement_serial_button'),
                  tooltip: 'Scan Replacement Modem Serial',
                  icon: const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: AppTheme.primary,
                    size: 22,
                  ),
                  onPressed: () => _handleScanSerial(_newSnController),
                ),
                hintText: 'e.g. HWTC2026889',
              ),
            ),
            if (_matchedNewSerialUnit != null)
              VanSerialMatchBadge(unit: _matchedNewSerialUnit!),
            const SizedBox(height: 12),
            // Same searchable sheet as the report's ONT model and NAP box
            // pickers. A model the catalog no longer lists is kept at the
            // top of the sheet so what is on file stays visible.
            PickerField(
              key: const ValueKey('router_model_field'),
              label: 'Approved Replacement Model',
              value: _selectedRouterModel?.trim(),
              placeholder: 'Select or filter model...',
              icon: Icons.router_rounded,
              onTap: () async {
                final picked = await RouterModelPicker.show(
                  context,
                  routers: _availableRouters,
                  selected: _selectedRouterModel,
                );
                if (picked != null && mounted) {
                  setState(() => _selectedRouterModel = picked);
                  _markDirtyAndSave();
                }
              },
            ),
            if (!isRetain && !_isPulloutCategory(_repairCategory)) ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('pullout_remarks_field'),
                controller: _pulloutRemarksController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Pullout Remarks / Retrieved Hardware Status',
                  hintText:
                      'e.g. Modem recovered with power supply; optical patch cord intact',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _appendQuickRemark(String phrase) {
    final current = _remarksController.text.trim();
    if (current.toLowerCase().contains(phrase.toLowerCase())) return;
    final updated = current.isEmpty ? phrase : '$current, $phrase';
    setState(() {
      _remarksController.text = updated;
      _remarksController.selection =
          TextSelection.collapsed(offset: updated.length);
    });
    _markDirtyAndSave();
  }

  static String _unitForMaterial(String material) {
    final lower = material.toLowerCase();
    if (lower.contains('cable') || lower.contains('(m)')) return 'meters';
    if (lower.contains('tape')) return 'rolls';
    if (lower.contains('printer') ||
        lower.contains('meter') ||
        lower.contains('trolly')) {
      return 'units';
    }
    if (lower.contains('screw') ||
        lower.contains('tox') ||
        lower.contains('clip')) {
      return 'sets/pcs';
    }
    return 'pcs';
  }

  static String _materialKeySlug(String material) {
    if (material.contains('Drop Cable')) return 'drop_cable';
    if (material.contains('Fast Connector')) return 'fast_connectors';
    if (material.contains('S-Clamp')) return 's_clamps';
    return material
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  String _resolveCatalogMaterialName(String preferred, List<String> aliases) {
    if (_invConsumableItems.isNotEmpty) {
      final sku = InventoryRepository.matchItemInMemory(
        _invConsumableItems,
        preferred,
        aliases: aliases,
      );
      if (sku != null) {
        final label = sku.shortDisplayName;
        _selectedSkusByLabel[label] = sku;
        return label;
      }
    }
    for (final candidate in [preferred, ...aliases]) {
      final lower = candidate.toLowerCase();
      for (final item in _availableMaterials) {
        if (item.toLowerCase() == lower) return item;
      }
    }
    for (final candidate in [preferred, ...aliases]) {
      final lower = candidate.toLowerCase();
      for (final item in _availableMaterials) {
        if (item.toLowerCase().contains(lower)) return item;
      }
    }
    return preferred;
  }

  void _quickAddMaterial(String preferred, List<String> aliases) {
    final name = _resolveCatalogMaterialName(preferred, aliases);
    setState(() {
      _materialsUsed[name] = (_materialsUsed[name] ?? 0) + 1;
    });
    _markDirtyAndSave();
  }

  Future<void> _showMaterialPickerDialog(BuildContext context) async {
    if (_invConsumableItems.isNotEmpty) {
      final pickedSku = await showSkuMaterialPickerSheet(
        context,
        items: _invConsumableItems,
        teamStockByItemId: _teamStockByItemId,
        categories: _invCategories,
      );
      if (pickedSku != null && mounted) {
        final label = pickedSku.shortDisplayName;
        setState(() {
          _selectedSkusByLabel[label] = pickedSku;
          _materialsUsed[label] = (_materialsUsed[label] ?? 0) + 1;
        });
        _markDirtyAndSave();
      }
      return;
    }

    final picked = await SearchablePickerSheet.show<String>(
      context,
      title: 'Select Material',
      icon: Icons.inventory_2_outlined,
      searchHint: 'Filter material list (e.g. Patch Cord, Cable)...',
      items: _availableMaterials,
      titleOf: (m) => m,
      subtitleOf: (m) => 'Unit: ${_unitForMaterial(m)}',
      matches: (m, q) => m.toLowerCase().contains(q),
      isSelected: (m) => _materialsUsed.containsKey(m),
      emptyMessage: (q) => 'No material matching "$q"',
    );
    if (picked != null && mounted) {
      setState(() {
        _materialsUsed[picked] = (_materialsUsed[picked] ?? 0) + 1;
      });
      _markDirtyAndSave();
    }
  }

  Future<void> _saveAndLockSignature() async {
    if (!_signatureController.isEmpty) {
      final dataUrl = await _signatureController.toDataUrl();
      if (dataUrl != null && mounted) {
        _draftSignature = dataUrl;
        _signatureCleared = false;
        _signatureController.clear();
      }
    }
    if (mounted) {
      setState(() => _isSignaturePadActive = false);
      _markDirtyAndSave();
    }
  }

  /*
  Widget _buildMaterialsCounterCard(bool isDark) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.inventory_2_outlined,
                    size: 18, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Materials Consumed On-Site',
                      style: context.text.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 14),
            MaterialCounterRow(
              name: 'Drop Cable',
              unit: 'meters',
              count: _dropCableMeters,
              fieldKey: const ValueKey('counter_field_drop_cable'),
              onChanged: (v) {
                setState(() => _dropCableMeters = v);
                _markDirtyAndSave();
              },
            ),
            const Divider(height: 16),
            MaterialCounterRow(
              name: 'SC/APC Fast Connectors',
              unit: 'pcs',
              count: _fastConnectors,
              fieldKey: const ValueKey('counter_field_fast_connectors'),
              onChanged: (v) {
                setState(() => _fastConnectors = v);
                _markDirtyAndSave();
              },
            ),
            const Divider(height: 16),
            MaterialCounterRow(
              name: 'S-Clamps',
              unit: 'pcs',
              count: _sClamps,
              fieldKey: const ValueKey('counter_field_s_clamps'),
              onChanged: (v) {
                setState(() => _sClamps = v);
                _markDirtyAndSave();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotosCard(bool isDark) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.camera_alt_outlined,
                    size: 18, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Proof of Service (GPS Geotagged)',
                    style: context.text.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Capture photos of the repaired hardware, drop line, and residence.',
              style: context.text.labelSmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: PhotoCaptureTile(
                    label: 'Modem Setup',
                    hint: 'Modem lights',
                    icon: Icons.router_rounded,
                    value: _photo1,
                    pick: (source) =>
                        ImageCaptureService.instance.pickAsDataUrl(source),
                    onChanged: (v) {
                      setState(() => _photo1 = v);
                      _markDirtyAndSave();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PhotoCaptureTile(
                    label: 'Drop / NAP',
                    hint: 'Drop cable',
                    icon: Icons.alt_route_rounded,
                    value: _photo2,
                    pick: (source) =>
                        ImageCaptureService.instance.pickAsDataUrl(source),
                    onChanged: (v) {
                      setState(() => _photo2 = v);
                      _markDirtyAndSave();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PhotoCaptureTile(
                    label: 'House Front',
                    hint: 'House facade',
                    icon: Icons.home_rounded,
                    value: _photo3,
                    pick: (source) =>
                        ImageCaptureService.instance.pickAsDataUrl(source),
                    onChanged: (v) {
                      setState(() => _photo3 = v);
                      _markDirtyAndSave();
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSignatureCard(bool isDark) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.draw_rounded,
                    size: 18, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Subscriber Sign-off',
                      style: context.text.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SignaturePad(controller: _signatureController),
          ],
        ),
      ),
    );
  }
  */
  // Gene - Nov, 23, 2026: Dynamic CatalogService materials (with quick-add chips & searchable picker), 2-col photo grid, and lockable signature pad.
  Widget _buildMaterialsCounterCard(bool isDark) {
    const quickMaterials = [
      (label: 'Drop Cable (m)', aliases: ['drop cable']),
      (
        label: 'SC/APC Fast Connector',
        aliases: ['fast connector', 'sc connector']
      ),
      (
        label: 'Patch Cord',
        aliases: ['apc-sc to apc-sc (green)', 'patch cord']
      ),
      (label: 'S-Clamp', aliases: ['s-clamp', 'clamp']),
      (label: 'Fiber Wall Plate', aliases: ['fiber wall plate', 'ioo box']),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.inventory_2_outlined,
                    size: 20, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Materials Consumed On-Site',
                      style: context.text.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Gene - Nov, 23, 2026: 1-tap import banner when Drop Cable Estimator stages a BOM.
            SignalBuilder(
              builder: (context) {
                final staged = BomHandoffService.instance.pendingBom.value;
                if (staged == null) return const SizedBox.shrink();
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.primarySubtleBgOf(context),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppTheme.primarySubtleBorderOf(context),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.calculate_outlined,
                              size: 20, color: AppTheme.brandInkOf(context)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              staged.summary.isNotEmpty
                                  ? 'Import Toolkit BOM (${staged.summary})'
                                  : 'Import calculated BOM from Toolkit',
                              style: context.text.labelLarge!.copyWith(
                                color: AppTheme.brandInkOf(context),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Dismiss BOM',
                            onPressed: BomHandoffService.instance.clear,
                            icon: Icon(Icons.close_rounded,
                                size: 20, color: AppTheme.brandInkOf(context)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.tonalIcon(
                          key: const ValueKey('import_toolkit_bom_button'),
                          onPressed: () {
                            const aliasMap = <String, List<String>>{
                              'Drop Cable (m)': ['drop cable'],
                              'SC/APC Fast Connector': [
                                'fast connector',
                                'sc connector',
                              ],
                              'S-Clamp': ['s-clamp', 'clamp'],
                              'Patch Cord': [
                                'apc-sc to apc-sc (green)',
                                'patch cord',
                              ],
                              'Fiber Wall Plate': [
                                'fiber wall plate',
                                'ioo box',
                              ],
                            };
                            setState(() {
                              for (final e in staged.materials.entries) {
                                final resolved = _resolveCatalogMaterialName(
                                  e.key,
                                  aliasMap[e.key] ?? const [],
                                );
                                _materialsUsed[resolved] =
                                    (_materialsUsed[resolved] ?? 0) + e.value;
                              }
                            });
                            BomHandoffService.instance.clear();
                            _markDirtyAndSave();
                          },
                          icon: const Icon(Icons.download_rounded, size: 20),
                          label: const Text('Import'),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: quickMaterials
                  .map(
                    (item) => ActionChip(
                      key: ValueKey(
                          'service_order_quick_material_${_materialKeySlug(item.label)}'),
                      label: Text('+ ${item.label}'),
                      onPressed: () =>
                          _quickAddMaterial(item.label, item.aliases),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                key: const ValueKey('service_order_add_material_button'),
                onPressed: () => _showMaterialPickerDialog(context),
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('Add Other Material...'),
              ),
            ),
            const SizedBox(height: 14),
            if (_materialsUsed.isEmpty)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
                decoration: BoxDecoration(
                  color: AppTheme.fillOf(context),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
                  ),
                ),
                child: Text(
                  'No materials added yet. Tap a quick-add chip or Add Other Material.',
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall!.copyWith(
                    color: AppTheme.secondaryInkOf(context),
                  ),
                ),
              )
            else
              for (final entry in _materialsUsed.entries.toList()) ...[
                Builder(
                  builder: (context) {
                    final sku = _selectedSkusByLabel[entry.key] ??
                        InventoryRepository.matchItemInMemory(
                          _invConsumableItems,
                          entry.key,
                        );
                    final badge = vanStockBadgeForItem(
                      context,
                      sku,
                      _teamStockByItemId,
                    );
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: MaterialCounterRow(
                              name: entry.key,
                              unit: sku?.consumeUnit ??
                                  _unitForMaterial(entry.key),
                              count: entry.value,
                              vanStockBadge: badge.text,
                              vanStockColor: badge.color,
                              minusKey: ValueKey(
                                  'counter_minus_${_materialKeySlug(entry.key)}'),
                              fieldKey: ValueKey(
                                  'counter_field_${_materialKeySlug(entry.key)}'),
                              plusKey: ValueKey(
                                  'counter_plus_${_materialKeySlug(entry.key)}'),
                              onChanged: (v) {
                                setState(() {
                                  if (v <= 0) {
                                    _materialsUsed.remove(entry.key);
                                  } else {
                                    _materialsUsed[entry.key] = v;
                                  }
                                });
                                _markDirtyAndSave();
                              },
                            ),
                          ),
                          IconButton(
                            key: ValueKey(
                                'service_order_remove_material_${_materialKeySlug(entry.key)}'),
                            constraints: const BoxConstraints(
                                minWidth: 48, minHeight: 48),
                            icon: const Icon(Icons.close_rounded, size: 20),
                            color: AppTheme.secondaryInkOf(context),
                            tooltip: 'Remove ${entry.key}',
                            onPressed: () {
                              setState(() => _materialsUsed.remove(entry.key));
                              _markDirtyAndSave();
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const Divider(height: 12),
              ],
          ],
        ),
      ),
    );
  }

  // Gene - Dec, 14, 2026: compute live missing required completion fields for Service Order
  List<String> _missingCompletionFields(ServiceOrderDto order) {
    final img1 = _effectivePhotoValue(
      _photo1,
      order.image1,
      _serverImages?.image1,
    );
    final img2 = _effectivePhotoValue(
      _photo2,
      order.image2,
      _serverImages?.image2,
    );
    final img3 = _effectivePhotoValue(
      _photo3,
      order.image3,
      _serverImages?.image3,
    );
    // Gene - Dec, 14, 2026: include image4 when evaluating live SO photo fields
    final img4 = _effectivePhotoValue(
      _photo4,
      order.image4,
      _serverImages?.image4,
    );
    final house = _effectivePhotoValue(
      _houseFrontPhoto,
      order.houseFrontPicture,
      _serverImages?.houseFrontPicture,
    );
    final hasSig = !_signatureController.isEmpty ||
        (!_signatureCleared &&
            ((_draftSignature?.trim().isNotEmpty ?? false) ||
                (order.clientSignature?.trim().isNotEmpty ?? false) ||
                (_serverImages?.clientSignature?.hasImage == true)));

    return ServiceOrderDto(
      id: order.id,
      accountNumber: order.accountNumber,
      fullName: order.fullName,
      contactNumber: order.contactNumber,
      emailAddress: order.emailAddress,
      address: order.address,
      supportStatus: order.supportStatus,
      concern: order.concern,
      repairCategory: _repairCategory,
      visitRemarks: _remarksController.text,
      connectionRemarks: _connectionRemarksController.text,
      image1: img1,
      image2: img2,
      image3: img3,
      image4: img4,
      houseFrontPicture: house,
      clientSignature: hasSig ? 'signed' : null,
    ).missingCompletionFields();
  }

  String? _missingCompletionBarSummary(ServiceOrderDto order) {
    final missing = _missingCompletionFields(order);
    if (missing.isEmpty) return null;
    final missingPhotosCount =
        missing.where((item) => item.endsWith(' photo')).length;
    /*
    final parts = <String>[
      for (final item in missing)
        if (!item.endsWith(' photo')) item,
      if (missingPhotosCount > 0) '$missingPhotosCount of 4 photos',
    ];
    */
    /*
    // Gene - Dec, 14, 2026: count 3 required photos now that Speed Test (image2) is optional
    */
    // Gene - Dec, 14, 2026: count 3 required photos (Before Repair, After Repair, Modem Setup)
    final parts = <String>[
      for (final item in missing)
        if (!item.endsWith(' photo')) item,
      if (missingPhotosCount > 0) '$missingPhotosCount of 3 photos',
    ];
    return parts.join(' · ');
  }

  // Gene - Nov, 25, 2026: Resolve photo tile value preferring explicit local edits/clears, then fetched server DataUrl, then order field.
  String? _effectivePhotoValue(
    String? localVal,
    String? orderVal,
    ServiceOrderImageFileDto? serverFile,
  ) {
    if (localVal != null) {
      if (localVal.isEmpty) return '';
      final resolvedLocal =
          PhotoStorageService.instance.resolveBytes(localVal) ??
              DataUrl.decode(localVal);
      if (resolvedLocal != null) return localVal;
    }
    if (serverFile?.hasImage == true) {
      return serverFile!.dataUrl;
    }
    return localVal ?? orderVal;
  }

  Widget _buildPhotosCard(bool isDark) {
    final order = _findOrder();
    final isPullout = _isPulloutCategory(_repairCategory);
    final pickFn =
        widget.pickImage ?? ImageCaptureService.instance.pickAsDataUrl;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.camera_alt_outlined,
                    size: 20, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Proof of Service (GPS Geotagged)',
                    style: context.text.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            // Gene - Dec, 18, 2026: Pullout shows only Before, After, and Modem photos
            Text(
              isPullout
                  ? 'Capture before, after, and retrieved modem photos.'
                  : 'Capture before/after repair, modem setup, and optional speed test or house front.',
              style: context.text.labelSmall,
            ),
            const SizedBox(height: 12),
            GridView.count(
              key: const ValueKey('service_order_photos_grid'),
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio:
                  (MediaQuery.textScalerOf(context).scale(16) / 16) > 1.2
                      ? 0.72
                      : 0.98,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              /*
              children: [
                PhotoCaptureTile(
                  key: const ValueKey('service_order_photo_tile_1'),
                  label: 'Modem Setup',
                  hint: 'Modem lights',
                  icon: Icons.router_rounded,
                  value: _effectivePhotoValue(
                      _photo1, order?.image1, _serverImages?.image1),
                  pick: pickFn,
                  onChanged: (v) {
                    setState(() => _photo1 = v);
                    _markDirtyAndSave();
                  },
                ),
                /*
                PhotoCaptureTile(
                  key: const ValueKey('service_order_photo_tile_2'),
                  label: 'Drop / NAP',
                  hint: 'Drop cable',
                  icon: Icons.alt_route_rounded,
                  value: _effectivePhotoValue(
                      _photo2, order?.image2, _serverImages?.image2),
                  pick: pickFn,
                  onChanged: (v) {
                    setState(() => _photo2 = v);
                    _markDirtyAndSave();
                  },
                ),
                */
                // Gene - Dec, 14, 2026: replace Drop / NAP tile with optional Speed Test upload on image2
                PhotoCaptureTile(
                  key: const ValueKey('service_order_photo_tile_2'),
                  label: 'Speed Test',
                  hint: 'Optional result',
                  icon: Icons.speed_rounded,
                  value: _effectivePhotoValue(
                      _photo2, order?.image2, _serverImages?.image2),
                  pick: pickFn,
                  onChanged: (v) {
                    setState(() => _photo2 = v);
                    _markDirtyAndSave();
                  },
                ),
                PhotoCaptureTile(
                  key: const ValueKey('service_order_photo_tile_3'),
                  label: 'Repair Proof',
                  hint: 'Splice / reading',
                  icon: CupertinoIcons.wrench_fill,
                  value: _effectivePhotoValue(
                      _photo3, order?.image3, _serverImages?.image3),
                  pick: pickFn,
                  onChanged: (v) {
                    setState(() => _photo3 = v);
                    _markDirtyAndSave();
                  },
                ),
                PhotoCaptureTile(
                  key: const ValueKey('service_order_photo_tile_house_front'),
                  label: 'House Front',
                  hint: 'House facade',
                  icon: Icons.home_rounded,
                  value: _effectivePhotoValue(
                      _houseFrontPhoto,
                      order?.houseFrontPicture,
                      _serverImages?.houseFrontPicture),
                  pick: pickFn,
                  onChanged: (v) {
                    setState(() => _houseFrontPhoto = v);
                    _markDirtyAndSave();
                  },
                ),
              ],
              */
              // Gene - Dec, 18, 2026: show Before, After, and Modem (3 tiles) for Pullout; full 5 tiles for other categories
              children: [
                PhotoCaptureTile(
                  key: const ValueKey('service_order_photo_tile_2'),
                  label: isPullout ? 'Before' : 'Before Repair',
                  hint: isPullout ? 'Before pullout' : 'Issue before fix',
                  icon: Icons.build_circle_outlined,
                  value: _effectivePhotoValue(
                      _photo2, order?.image2, _serverImages?.image2),
                  pick: pickFn,
                  onChanged: (v) {
                    setState(() => _photo2 = v);
                    _markDirtyAndSave();
                  },
                ),
                PhotoCaptureTile(
                  key: const ValueKey('service_order_photo_tile_3'),
                  label: isPullout ? 'After' : 'After Repair',
                  hint: isPullout ? 'After pullout' : 'Completed fix',
                  icon: Icons.verified_rounded,
                  value: _effectivePhotoValue(
                      _photo3, order?.image3, _serverImages?.image3),
                  pick: pickFn,
                  onChanged: (v) {
                    setState(() => _photo3 = v);
                    _markDirtyAndSave();
                  },
                ),
                PhotoCaptureTile(
                  key: const ValueKey('service_order_photo_tile_1'),
                  label: isPullout ? 'Modem' : 'Modem Setup',
                  hint: isPullout ? 'Retrieved modem' : 'Modem lights',
                  icon: Icons.router_rounded,
                  value: _effectivePhotoValue(
                      _photo1, order?.image1, _serverImages?.image1),
                  pick: pickFn,
                  onChanged: (v) {
                    setState(() => _photo1 = v);
                    _markDirtyAndSave();
                  },
                ),
                if (!isPullout) ...[
                  PhotoCaptureTile(
                    key: const ValueKey('service_order_photo_tile_4'),
                    label: 'Speed Test',
                    hint: 'After repair (opt)',
                    icon: Icons.speed_rounded,
                    value: _effectivePhotoValue(
                        _photo4, order?.image4, _serverImages?.image4),
                    pick: pickFn,
                    onChanged: (v) {
                      setState(() => _photo4 = v);
                      _markDirtyAndSave();
                    },
                  ),
                  PhotoCaptureTile(
                    key: const ValueKey('service_order_photo_tile_house_front'),
                    label: 'House Front',
                    hint: 'Facade (optional)',
                    icon: Icons.home_rounded,
                    value: _effectivePhotoValue(
                        _houseFrontPhoto,
                        order?.houseFrontPicture,
                        _serverImages?.houseFrontPicture),
                    pick: pickFn,
                    onChanged: (v) {
                      setState(() => _houseFrontPhoto = v);
                      _markDirtyAndSave();
                    },
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  // Gene - Nov, 29, 2026: Shared helper to unlock the signature pad and keep its header/Done button scrolled into view.
  void _unlockSignaturePad({bool clearExisting = false}) {
    if (clearExisting) {
      _signatureController.clear();
    }
    setState(() {
      if (clearExisting) {
        _draftSignature = null;
        _signatureCleared = true;
      }
      _isSignaturePadActive = true;
    });
    if (clearExisting) {
      _markDirtyAndSave();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final sigCtx = _signatureCardKey.currentContext;
      if (mounted && sigCtx != null) {
        Scrollable.ensureVisible(
          sigCtx,
          alignment: 0.15,
          duration: Duration.zero,
        );
      }
    });
  }

  Widget _buildSignatureCard(bool isDark) {
    final existing = _signatureCleared
        ? null
        : (_draftSignature ?? _findOrder()?.clientSignature);
    final existingBytes = _signatureCleared
        ? null
        : (PhotoStorageService.instance.resolveBytes(existing) ??
            DataUrl.decode(existing) ??
            _serverImages?.clientSignature?.bytes);
    final muted = AppTheme.secondaryInkOf(context);

    return Card(
      key: _signatureCardKey,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.draw_rounded,
                    size: 20, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Subscriber Sign-off',
                      style: context.text.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_isSignaturePadActive && existingBytes != null) ...[
              Container(
                height: 140,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppTheme.success.withValues(alpha: 0.6),
                    width: 1.5,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.memory(existingBytes,
                    cacheWidth: 600, fit: BoxFit.contain),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.verified_rounded,
                          size: 20, color: AppTheme.success),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Signature saved · Locked',
                          style: context.text.labelMedium!.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppTheme.successInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                  FilledButton.tonal(
                    key:
                        const ValueKey('service_order_unlock_signature_button'),
                    /*
                    onPressed: () {
                      _signatureController.clear();
                      setState(() {
                        _draftSignature = null;
                        _signatureCleared = true;
                        _isSignaturePadActive = true;
                      });
                      _markDirtyAndSave();
                    },
                    */
                    onPressed: () => _unlockSignaturePad(clearExisting: true),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_open_rounded, size: 20),
                        SizedBox(width: 8),
                        Flexible(child: Text('Unlock to sign')),
                      ],
                    ),
                  ),
                ],
              ),
            ] else if (!_isSignaturePadActive) ...[
              Container(
                constraints: const BoxConstraints(minHeight: 160),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                decoration: BoxDecoration(
                  color: isDark ? AppTheme.darkInput : AppTheme.fillLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
                    width: 1.5,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => setState(() => _isSignaturePadActive = true),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.1),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.draw_rounded,
                              size: 28,
                              color: AppTheme.primary,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Tap to sign',
                            style: context.text.titleSmall!.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppTheme.brandInkOf(context),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lock_outline_rounded,
                                  size: 20, color: muted),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  'Locked to prevent scroll marks',
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.bodySmall!
                                      .copyWith(color: muted),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  key: const ValueKey('service_order_unlock_signature_button'),
                  /*
                  onPressed: () => setState(() => _isSignaturePadActive = true),
                  */
                  onPressed: () => _unlockSignaturePad(),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_open_rounded, size: 20),
                      SizedBox(width: 8),
                      Flexible(child: Text('Unlock to sign')),
                    ],
                  ),
                ),
              ),
            ] else ...[
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.primary, width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withValues(alpha: 0.1),
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(10)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.edit_rounded,
                              size: 20, color: AppTheme.primary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Signing active · Sign in box',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.labelSmall!.copyWith(
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primary,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            key: const ValueKey(
                                'service_order_lock_signature_button'),
                            onPressed: _saveAndLockSignature,
                            icon: const Icon(Icons.check_rounded, size: 20),
                            label: const Text('Done'),
                          ),
                        ],
                      ),
                    ),
                    SignaturePad(
                      controller: _signatureController,
                      enabled: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    key: const ValueKey('service_order_clear_signature_button'),
                    onPressed: () {
                      _signatureController.clear();
                      setState(() {
                        _draftSignature = null;
                        _signatureCleared = true;
                      });
                      _markDirtyAndSave();
                    },
                    icon: const Icon(Icons.backspace_outlined, size: 20),
                    label: const Text('Clear'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
