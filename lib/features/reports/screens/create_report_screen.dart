import 'dart:async';

import 'package:flutter/material.dart';
// Gene - Oct 13, 2026: Added services.dart import for FilteringTextInputFormatter in dynamic materials input.
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:signals_flutter/signals_flutter.dart';
// Gene - Nov, 23, 2026: Added AppConstants, SecureStorageService, and AuthSignals for Visit By auto-fill & same-day Visit With memory.
import '../../../core/constants/app_constants.dart';
import '../../../core/services/draft_storage_service.dart';
import '../../../core/services/image_capture_service.dart';
import '../../../core/services/location_service.dart';
import '../../../core/services/photo_storage_service.dart';
// Gene - Dec, 13, 2026: import online/offline LCP-NAP-PORT availability service
import '../../../core/services/port_availability_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/adaptive_dialogs.dart';
import '../../../core/widgets/port_tile_grid.dart';
import '../../../core/widgets/step_header.dart';
import '../../../core/widgets/sticky_action_bar.dart';
// Gene - Nov, 26, 2026: Added WorkTimingLockBanner import to block/communicate unstarted completion reports.
import '../../../core/widgets/work_timing_bar.dart';
import '../../../core/utils/data_url.dart';
import '../../../core/widgets/material_counter_row.dart';
import '../../../core/widgets/searchable_picker_sheet.dart';
import '../../auth/signals/auth_signals.dart';
import '../../catalogs/models/catalog_model.dart';
import '../../catalogs/services/catalog_service.dart';
import '../../catalogs/widgets/router_model_picker.dart';
import '../../jobs/models/job_order_model.dart';
import '../../jobs/signals/jobs_signals.dart';
import '../../lcp_nap/models/lcp_nap_model.dart';
import '../../lcp_nap/services/nap_port_occupancy.dart';
import '../../lcp_nap/services/nearest_nap_finder.dart';
import '../../../core/widgets/serial_scanner_sheet.dart';
import '../../inventory/models/inventory_models.dart';
import '../../inventory/repositories/inventory_repository.dart';
import '../../inventory/widgets/sku_material_picker_sheet.dart';
import '../../inventory/widgets/van_serial_match_badge.dart';
import '../../toolkit/services/bom_handoff_service.dart';
import '../signals/report_signals.dart';
// Gene - Oct 13, 2026: Commented out unused optical_power_gauge import since Optical reading was removed from report.
// import '../widgets/optical_power_gauge.dart';
import '../widgets/photo_capture_tile.dart';
import '../widgets/signature_pad.dart';

/// On-Site Completion Report form screen for optical power validation and subscriber sign-off.
class CreateReportScreen extends StatefulWidget {
  final JobsSignals jobsSignals;
  final ReportSignals reportSignals;

  /// Photo source; injected so tests can hand over an image without a camera.
  final Future<String?> Function(ImageSource source)? pickImage;

  /// Barcode scanner callback; injected so tests can supply mock scans without camera.
  final Future<String?> Function(BuildContext context)? scanBarcode;
  final VoidCallback? onReportSubmitted;
  // Gene - Dec, 13, 2026: optional injectable port availability service for tests
  final PortAvailabilityService? portAvailabilityService;

  const CreateReportScreen({
    super.key,
    required this.jobsSignals,
    required this.reportSignals,
    this.onReportSubmitted,
    this.pickImage,
    this.scanBarcode,
    this.portAvailabilityService,
  });

  @override
  State<CreateReportScreen> createState() => _CreateReportScreenState();
}

class _CreateReportScreenState extends State<CreateReportScreen> {
  final _formKey = GlobalKey<FormState>();
  final _hardwareSectionKey = GlobalKey();
  // Gene - Dec, 14, 2026: scroll key for required photo proof validation
  final _photoSectionKey = GlobalKey();
  final _signOffSectionKey = GlobalKey();
  final _signatureController = SignatureController();
  late final TextEditingController _serialController;
  late final TextEditingController _remarksController;
  late final TextEditingController _dbmController;
/*
  List<RouterDto> _availableRouters = CatalogService.fallbackRouters;
  List<NapDto> _availableNaps = CatalogService.fallbackNaps;
  List<PortDto> _availablePorts = CatalogService.fallbackPorts;
*/
  /*
  // Gene - Oct 12, 2026: Added _availableLcps for LCP-first hierarchical workflow.
  List<RouterDto> _availableRouters = CatalogService.fallbackRouters;
  List<NapDto> _availableNaps = CatalogService.fallbackNaps;
  List<PortDto> _availablePorts = CatalogService.fallbackPorts;
  List<LcpOptionDto> _availableLcps = CatalogService.fallbackLcps;
  */
  /*
  // Gene - Oct 13, 2026: Added _availablePlans to allow updating or upgrading plan on-site from /Plans API.
  List<RouterDto> _availableRouters = CatalogService.fallbackRouters;
  List<NapDto> _availableNaps = CatalogService.fallbackNaps;
  List<PortDto> _availablePorts = CatalogService.fallbackPorts;
  List<LcpOptionDto> _availableLcps = CatalogService.fallbackLcps;
  List<PlanDto> _availablePlans = CatalogService.fallbackPlans;
  */
  /*
  // Gene - Oct 13, 2026: Added _availableTechnicians to populate Visit By and Visit With dropdowns.
  List<RouterDto> _availableRouters = CatalogService.fallbackRouters;
  List<NapDto> _availableNaps = CatalogService.fallbackNaps;
  List<PortDto> _availablePorts = CatalogService.fallbackPorts;
  List<LcpOptionDto> _availableLcps = CatalogService.fallbackLcps;
  List<PlanDto> _availablePlans = CatalogService.fallbackPlans;
  List<String> _availableTechnicians = CatalogService.fallbackTechnicians;
  */
  // Gene - Oct 24, 2026: Added _availableMaterials populated dynamically from CatalogService using the Inventory API.
  List<RouterDto> _availableRouters = CatalogService.fallbackRouters;
  List<NapDto> _availableNaps = CatalogService.fallbackNaps;
  List<PortDto> _availablePorts = CatalogService.fallbackPorts;
  List<LcpOptionDto> _availableLcps = CatalogService.fallbackLcps;
  List<PlanDto> _availablePlans = CatalogService.fallbackPlans;
  List<String> _availableTechnicians = CatalogService.fallbackTechnicians;
  List<String> _availableMaterials = CatalogService.fallbackMaterials;

  /// Whether the NAP port tiles are open. Closed by default: the header
  /// already names the port the job arrived with, and sixteen tiles pushed
  /// the photo step below the fold. Picking a tile closes it again.
  bool _portsExpanded = false;

  /// Whether the remarks box is open. Closed by default with the text (or
  /// "No remarks") read back, opened with one visible button, the same way
  /// the port tiles work.
  bool _remarksExpanded = false;

  // Gene - Oct 13, 2026: State variables for dynamic materials selection and addition.
  String? _selectedMaterialToAdd;
  /*
  final TextEditingController _materialAddQtyController =
      TextEditingController(text: '1');
  */
  // Gene - Oct 13, 2026: Removed qty text field on add; materials default to 1 on add and count is adjusted directly in the added list.

  // Gene - Oct 13, 2026: Signature pad lock state to prevent accidental scratch lines while scrolling.
  bool _isSignaturePadActive = false;

  // Gene - Nov, 23, 2026: Added draft auto-save state and unsaved-changes tracking for PopScope guard.
  bool _hasUnsavedChanges = false;
  bool _draftRestored = false;
  bool _isApplyingProgrammaticText = false;
  Timer? _draftDebounce;
  // Gene - Nov, 23, 2026: Reset nonce so cancelling Custom VLAN reverts dropdown display to current VLAN.
  int _vlanResetNonce = 0;
  // Gene - Dec, 13, 2026: cached live/offline port occupancy for the selected LCP + NAP box
  BoxPortAvailability? _boxAvailability;
  bool _loadingPortAvailability = false;
  int _availabilityEpoch = 0;
  List<NearestNapMatch> _nearestNaps = const [];
  List<LcpNapDto> _cachedPlantLocations = const [];
  bool _nearestNapsFromDeviceGps = false;
  bool _locatingNearestNaps = false;

  // Gene - Dec, 17, 2026: v16 inventory catalog, team van balances, SKU bindings, and serial match state
  List<InvCategoryDto> _invCategories = const [];
  List<InvItemDto> _invConsumableItems = const [];
  Map<int, double> _teamStockByItemId = const {};
  final Map<String, InvItemDto> _selectedSkusByLabel = {};
  TeamSerializedUnitDto? _matchedSerialUnit;
  int _serialMatchEpoch = 0;

  PortAvailabilityService get _portService =>
      widget.portAvailabilityService ?? PortAvailabilityService.instance;

  Future<void> _refreshBoxPortAvailability(
    String lcp,
    String nap, {
    bool resetIfInvalid = false,
  }) async {
    final cleanLcp = lcp.trim();
    final cleanNap = nap.trim();
    if (cleanLcp.isEmpty || cleanNap.isEmpty) {
      if (mounted) {
        setState(() {
          _boxAvailability = null;
          _loadingPortAvailability = false;
        });
      }
      return;
    }
    final epoch = ++_availabilityEpoch;
    if (mounted) {
      setState(() => _loadingPortAvailability = true);
    }
    try {
      /*
      final result = await _portService.getPortsForBox(
        lcp: cleanLcp,
        nap: cleanNap,
      );
      if (!mounted || epoch != _availabilityEpoch) return;
      final rep = widget.reportSignals;
      if (resetIfInvalid && result != null) {
        final currentPort = rep.napPort.value.trim();
        if (currentPort.isNotEmpty) {
          final matched = result.findPort(currentPort);
          if (matched == null || matched.disabled) {
            rep.napPort.value = '';
          }
        }
      }
      */
      // Gene - Dec, 13, 2026: exclude only the active JO from local order port checks and reset invalid or locally used ports
      final rep = widget.reportSignals;
      final result = await _portService.getPortsForBox(
        lcp: cleanLcp,
        nap: cleanNap,
        excludeJobOrderId: rep.selectedJobOrder.value?.id,
      );
      if (!mounted || epoch != _availabilityEpoch) return;
      if (resetIfInvalid) {
        final currentPort = rep.napPort.value.trim();
        if (currentPort.isNotEmpty) {
          final matched = result?.findPort(currentPort);
          final invalidInBox =
              result != null && (matched == null || matched.disabled);
          final usedInLocalJobs = _getUsedPorts(rep).any(
            (u) => PortAvailabilityService.samePort(u, currentPort),
          );
          if (invalidInBox || usedInLocalJobs) {
            rep.napPort.value = '';
          }
        }
      }
      setState(() {
        _boxAvailability = result;
        _loadingPortAvailability = false;
      });
    } catch (_) {
      if (!mounted || epoch != _availabilityEpoch) return;
      setState(() => _loadingPortAvailability = false);
    }
  }

  Future<void> _loadNearestNaps() async {
    try {
      final locs = await widget
          .jobsSignals.repository.database.lcpNapLocationsDao
          .getAllLocations();
      if (!mounted) return;
      _cachedPlantLocations = locs;
      final job = widget.reportSignals.selectedJobOrder.value;
      final pos = LocationService.instance.lastKnownPosition;
      final target = job?.latLng ??
          (pos != null ? LatLng(pos.latitude, pos.longitude) : null);
      if (target == null) return;
      final fromDeviceGps = job?.latLng == null && pos != null;
      final rawMatches = NearestNapFinder.findNearest(
        target: target,
        locations: locs,
        limit: 3,
      );
      final occupiedIndex = buildOccupiedPortsIndex(
        jobs: widget.jobsSignals.allJobs.value,
      );
      final matches = [
        for (final m in rawMatches)
          m.copyWith(
            freePorts: countFreePorts(m.nap, occupiedIndex: occupiedIndex),
            portTotal: m.nap.portTotal,
          ),
      ];
      setState(() {
        _nearestNaps = matches;
        _nearestNapsFromDeviceGps = fromDeviceGps;
      });
    } catch (_) {}
  }

  Future<void> _locateMeAndRefreshNearestNaps() async {
    if (_locatingNearestNaps) return;
    setState(() => _locatingNearestNaps = true);
    try {
      final pos = await LocationService.instance.getCurrentPosition();
      if (!mounted) return;
      if (pos == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Could not acquire GPS fix. Check location permissions.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      await _loadNearestNaps();
    } finally {
      if (mounted) {
        setState(() => _locatingNearestNaps = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    final rep = widget.reportSignals;
    _serialController = TextEditingController(text: rep.routerSerial.value);
    _remarksController = TextEditingController(text: rep.remarks.value);
    _dbmController =
        TextEditingController(text: rep.opticalPower.value.toStringAsFixed(1));

    _loadCatalog();

    // Auto-select first available job order if none selected
    if (rep.selectedJobOrder.value == null &&
        widget.jobsSignals.allJobs.value.isNotEmpty) {
      rep.setJobOrder(widget.jobsSignals.allJobs.value.first);
      _serialController.text = rep.routerSerial.value;
      _remarksController.text = rep.remarks.value;
      _dbmController.text = rep.opticalPower.value.toStringAsFixed(1);
    }

    _serialController.addListener(_onDraftControllerEdited);
    _remarksController.addListener(_onDraftControllerEdited);
    final initialJob = rep.selectedJobOrder.value;
    if (initialJob != null) {
      unawaited(_restoreDraftIfAny(initialJob.id));
    }
    // Gene - Dec, 13, 2026: refresh used_ports on open and load initial box occupancy if LCP + NAP are set
    unawaited(_portService.refreshUsedPorts());
    unawaited(_loadNearestNaps());
    /*
    final initLcp = rep.lcp.value?.trim() ?? '';
    final initNap = rep.nap.value?.trim() ?? '';
    if (initLcp.isNotEmpty && initNap.isNotEmpty) {
      unawaited(
        _refreshBoxPortAvailability(initLcp, initNap, resetIfInvalid: false),
      );
    }
    */
    // Gene - Dec, 13, 2026: clear defaulted PORT 001 on open if it is already used on this LCP-NAP
    final initLcp = rep.lcp.value?.trim() ?? '';
    final initNap = rep.nap.value?.trim() ?? '';
    if (initLcp.isNotEmpty && initNap.isNotEmpty) {
      final hasExplicitPort = (initialJob?.port?.trim().isNotEmpty == true &&
              initialJob?.port?.trim() != '0') ||
          (initialJob?.portId?.trim().isNotEmpty == true &&
              initialJob?.portId?.trim() != '0');
      unawaited(
        _refreshBoxPortAvailability(
          initLcp,
          initNap,
          resetIfInvalid: !hasExplicitPort,
        ),
      );
    }
  }

/*
  Future<void> _loadCatalog() async {
    final routersFuture = CatalogService.instance.getRouters();
    final napsFuture = CatalogService.instance.getNaps();
    final portsFuture = CatalogService.instance.getPorts();
    final results = await Future.wait([routersFuture, napsFuture, portsFuture]);
    if (!mounted) return;
    setState(() {
      _availableRouters = results[0] as List<RouterDto>;
      _availableNaps = results[1] as List<NapDto>;
      _availablePorts = results[2] as List<PortDto>;
    });
  }
*/
  /*
  // Gene - Oct 12, 2026: Also load available LCP cabinets in catalog fetch.
  Future<void> _loadCatalog() async {
    final routersFuture = CatalogService.instance.getRouters();
    final napsFuture = CatalogService.instance.getNaps();
    final portsFuture = CatalogService.instance.getPorts();
    final lcpsFuture = CatalogService.instance.getLcps();
    final results = await Future.wait([routersFuture, napsFuture, portsFuture, lcpsFuture]);
    if (!mounted) return;
    setState(() {
      _availableRouters = results[0] as List<RouterDto>;
      _availableNaps = results[1] as List<NapDto>;
      _availablePorts = results[2] as List<PortDto>;
      _availableLcps = results[3] as List<LcpOptionDto>;
    });
  }
  */
/*
  // Gene - Oct 13, 2026: Fetch available plans from /Plans API table to populate on-site plan dropdown.
  Future<void> _loadCatalog() async {
    final routersFuture = CatalogService.instance.getRouters();
    final napsFuture = CatalogService.instance.getNaps();
    final portsFuture = CatalogService.instance.getPorts();
    final lcpsFuture = CatalogService.instance.getLcps();
    final plansFuture = CatalogService.instance.getPlans();
    final results = await Future.wait([routersFuture, napsFuture, portsFuture, lcpsFuture, plansFuture]);
    if (!mounted) return;
    setState(() {
      _availableRouters = results[0] as List<RouterDto>;
      _availableNaps = results[1] as List<NapDto>;
      _availablePorts = results[2] as List<PortDto>;
      _availableLcps = results[3] as List<LcpOptionDto>;
      _availablePlans = results[4] as List<PlanDto>;
    });
  }
*/
  /*
  // Gene - Oct 13, 2026: Fetch available technicians to populate Visit By and Visit With dropdowns.
  Future<void> _loadCatalog() async {
    final routersFuture = CatalogService.instance.getRouters();
    final napsFuture = CatalogService.instance.getNaps();
    final portsFuture = CatalogService.instance.getPorts();
    final lcpsFuture = CatalogService.instance.getLcps();
    final plansFuture = CatalogService.instance.getPlans();
    final techFuture = CatalogService.instance.getTechnicians();
    final results = await Future.wait([
      routersFuture,
      napsFuture,
      portsFuture,
      lcpsFuture,
      plansFuture,
      techFuture,
    ]);
    if (!mounted) return;
    setState(() {
      _availableRouters = results[0] as List<RouterDto>;
      _availableNaps = results[1] as List<NapDto>;
      _availablePorts = results[2] as List<PortDto>;
      _availableLcps = results[3] as List<LcpOptionDto>;
      _availablePlans = results[4] as List<PlanDto>;
      _availableTechnicians = results[5] as List<String>;
    });
  }
  */
  // Gene - Oct 24, 2026: Fetch dynamic materials from CatalogService.getMaterials() using the Inventory API (no types filter).
  Future<void> _loadCatalog() async {
    final routersFuture = CatalogService.instance.getRouters();
    final napsFuture = CatalogService.instance.getNaps();
    final portsFuture = CatalogService.instance.getPorts();
    final lcpsFuture = CatalogService.instance.getLcps();
    final plansFuture = CatalogService.instance.getPlans();
    final techFuture = CatalogService.instance.getTechnicians();
    final materialsFuture = CatalogService.instance.getMaterials();
    final results = await Future.wait([
      routersFuture,
      napsFuture,
      portsFuture,
      lcpsFuture,
      plansFuture,
      techFuture,
      materialsFuture,
    ]);
    if (!mounted) return;
    setState(() {
      _availableRouters = results[0] as List<RouterDto>;
      _availableNaps = results[1] as List<NapDto>;
      _availablePorts = results[2] as List<PortDto>;
      _availableLcps = results[3] as List<LcpOptionDto>;
      _availablePlans = results[4] as List<PlanDto>;
      _availableTechnicians = results[5] as List<String>;
      _availableMaterials = results[6] as List<String>;
    });
    // Gene - Nov, 23, 2026: Apply logged-in technician Visit By & same-day Visit With defaults if no draft was restored.
    if (!_draftRestored) {
      await _applyCrewDefaults();
    }
    await _loadInventoryV2();
  }

  InventoryRepository? _safeInventoryRepo() {
    try {
      return widget.jobsSignals.repository.database.inventoryRepository;
    } catch (_) {
      return null;
    }
  }

  Set<int> _resolveTeamIds(JobOrderDto? job) {
    final ids = <int>{};
    final user = AuthSignals.instance.currentUser.value;
    if (user != null) {
      for (final t in user.teams) {
        if (t.id > 0) ids.add(t.id);
      }
    }
    if (job?.assignedTeamId != null && job!.assignedTeamId! > 0) {
      ids.add(job.assignedTeamId!);
    }
    return ids;
  }

  Future<void> _loadInventoryV2() async {
    final repo = _safeInventoryRepo();
    if (repo == null) return;
    final rep = widget.reportSignals;
    final job = rep.selectedJobOrder.value;
    try {
      final teamIds = _resolveTeamIds(job);
      final results = await Future.wait([
        repo.getCategories(),
        repo.getFieldItems(includeOsp: true),
        repo.getTeamStockMap(teamIds: teamIds),
      ]);
      if (!mounted) return;
      final cats = results[0] as List<InvCategoryDto>;
      final items = results[1] as List<InvItemDto>;
      final stockMap = results[2] as Map<int, double>;

      if (job != null && items.isNotEmpty) {
        final byId = {for (final i in items) i.id: i};
        final existingLines = await repo.getOrderMaterials('JOB_ORDER', job.id);
        if (!mounted) return;
        for (final line in existingLines) {
          if (line.actionType != 'CONSUMED') continue;
          final matched = byId[line.itemId];
          if (matched != null) {
            _selectedSkusByLabel[matched.shortDisplayName] = matched;
            if (rep.materialsUsed.value.isEmpty &&
                !_hasUnsavedChanges &&
                !_draftRestored &&
                line.quantityInput > 0) {
              rep.setMaterialQuantity(
                matched.shortDisplayName,
                line.quantityInput.round(),
              );
            }
          }
        }
      }

      setState(() {
        _invCategories = cats;
        _invConsumableItems = items;
        _teamStockByItemId = stockMap;
      });
      await _checkSerialVanMatch(
        _serialController.text,
        allowAutoSelectModel: false,
      );
    } catch (_) {}
  }

  Future<void> _checkSerialVanMatch(
    String rawSerial, {
    bool allowAutoSelectModel = true,
  }) async {
    final repo = _safeInventoryRepo();
    final clean = rawSerial.trim();
    final epoch = ++_serialMatchEpoch;
    if (repo == null || clean.isEmpty) {
      if (mounted && _matchedSerialUnit != null) {
        setState(() => _matchedSerialUnit = null);
      }
      return;
    }
    try {
      final matched = await repo.matchSerializedUnit(clean);
      if (!mounted || epoch != _serialMatchEpoch) return;
      setState(() => _matchedSerialUnit = matched);
      if (matched != null && allowAutoSelectModel && matched.routerId != null) {
        for (final router in _availableRouters) {
          if (router.id == matched.routerId) {
            widget.reportSignals.routerModel.value = router.compactName;
            break;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _persistJobOrderMaterials(ReportSignals rep) async {
    final repo = _safeInventoryRepo();
    final job = rep.selectedJobOrder.value;
    if (repo == null || job == null) return;
    try {
      final existing = await repo.getOrderMaterials('JOB_ORDER', job.id);
      final drafts = await repo.buildConsumableDrafts(
        materialsUsed: rep.materialsUsed.value,
        selectedSkusByLabel: _selectedSkusByLabel,
        fallbackItems: _invConsumableItems,
      );
      final cleanSerial = _serialController.text.trim();
      if (cleanSerial.isNotEmpty) {
        final matchedSerial = (_matchedSerialUnit != null &&
                _matchedSerialUnit!.serialNumber.toUpperCase() ==
                    cleanSerial.toUpperCase())
            ? _matchedSerialUnit
            : await repo.matchSerializedUnit(cleanSerial);
        InvItemDto? serialItem;
        if (matchedSerial != null) {
          final allSer = await repo.getSerializedItems();
          serialItem =
              allSer.where((i) => i.id == matchedSerial.itemId).firstOrNull;
        }
        serialItem ??= await repo.resolveSerializedItemForRouterModel(
          rep.routerModel.value,
        );
        if (serialItem != null) {
          drafts.add(
            OrderMaterialDraft(
              itemId: serialItem.id,
              displayName: serialItem.shortDisplayName,
              quantityInput: 1,
              inputUnit: 'PCS',
              serialNumber: cleanSerial,
              actionType: 'INSTALLED',
            ),
          );
        }
      }

      if (drafts.isEmpty && existing.isEmpty) return;

      final user = AuthSignals.instance.currentUser.value;
      await repo.saveOrderMaterials(
        entityType: 'JOB_ORDER',
        entityId: job.id,
        drafts: drafts,
        teamId: job.assignedTeamId,
        recordedByUserId: user?.effectiveNumericUserId,
        recordedByEmail: widget.jobsSignals.technicianEmail.value,
      );
    } catch (_) {}
  }

  static String _todayIsoDate() {
    final now = DateTime.now();
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '${now.year}-$m-$d';
  }

  String _matchTechnicianName(String raw) {
    final lower = raw.trim().toLowerCase();
    for (final tech in _availableTechnicians) {
      if (tech.toLowerCase() == lower) return tech;
    }
    return raw.trim();
  }

  Future<void> _applyCrewDefaults() async {
    if (!mounted || _draftRestored) return;
    final rep = widget.reportSignals;
    if (rep.visitBy.value == 'None') {
      final fullName =
          AuthSignals.instance.currentUser.value?.fullName.trim() ?? '';
      if (fullName.isNotEmpty) {
        rep.visitBy.value = _matchTechnicianName(fullName);
      }
    }
    if (rep.visitWith.value == 'None') {
      try {
        final storedDate = await SecureStorageService.instance
            .read(AppConstants.keyLastVisitWithDate);
        final storedPartner = await SecureStorageService.instance
            .read(AppConstants.keyLastVisitWith);
        if (!mounted || _draftRestored) return;
        if (rep.visitWith.value == 'None' &&
            storedDate == _todayIsoDate() &&
            storedPartner != null &&
            storedPartner.trim().isNotEmpty &&
            storedPartner.trim() != 'None') {
          rep.visitWith.value = _matchTechnicianName(storedPartner);
        }
      } catch (_) {}
    }
  }

  Future<void> _persistVisitWithForToday(String val) async {
    try {
      await SecureStorageService.instance.write(
        AppConstants.keyLastVisitWith,
        val == 'None' ? '' : val,
      );
      await SecureStorageService.instance.write(
        AppConstants.keyLastVisitWithDate,
        _todayIsoDate(),
      );
    } catch (_) {}
  }

  Timer? _signatureDebounce;

  /*
  @override
  void dispose() {
    _signatureDebounce?.cancel();
    _signatureController.dispose();
    _serialController.dispose();
    _remarksController.dispose();
    _dbmController.dispose();
    super.dispose();
  }
  */
  /*
  // Gene - Oct 13, 2026: Dispose _materialAddQtyController when CreateReportScreen is destroyed.
  @override
  void dispose() {
    _signatureDebounce?.cancel();
    _signatureController.dispose();
    _serialController.dispose();
    _remarksController.dispose();
    _dbmController.dispose();
    /*
    _materialAddQtyController.dispose();
    */
    super.dispose();
  }
  */
  // Gene - Nov, 23, 2026: Cancel pending draft timer and remove draft listeners on dispose.
  @override
  void dispose() {
    _signatureDebounce?.cancel();
    _draftDebounce?.cancel();
    _serialController.removeListener(_onDraftControllerEdited);
    _remarksController.removeListener(_onDraftControllerEdited);
    _signatureController.dispose();
    _serialController.dispose();
    _remarksController.dispose();
    _dbmController.dispose();
    super.dispose();
  }

  String _draftKeyFor(int jobId) => 'job_report_$jobId';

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
    final rep = widget.reportSignals;
    final job = rep.selectedJobOrder.value;
    if (job == null) return;

    final photosMap = <String, String>{
      for (final entry in rep.photos.value.entries) entry.key.name: entry.value,
    };

    String? sig = rep.signature.value;
    if ((sig == null || sig.isEmpty) && !_signatureController.isEmpty) {
      sig = await _signatureController.toDataUrl();
    }

    await DraftStorageService.instance.saveDraft(_draftKeyFor(job.id), {
      'routerSerial': _serialController.text,
      'routerModel': rep.routerModel.value,
      'lcp': rep.lcp.value,
      'nap': rep.nap.value,
      'napPort': rep.napPort.value,
      'vlan': rep.vlan.value,
      'planId': rep.planId.value,
      'planName': rep.planName.value,
      'connectionType': rep.connectionType.value,
      'usageType': rep.usageType.value,
      'visitBy': rep.visitBy.value,
      'visitWith': rep.visitWith.value,
      'remarks': _remarksController.text,
      'materialsUsed': rep.materialsUsed.value,
      'photos': photosMap,
      'signature': sig,
    });
  }

  Future<void> _restoreDraftIfAny(int jobId) async {
    final draft =
        await DraftStorageService.instance.loadDraft(_draftKeyFor(jobId));
    if (!mounted || draft == null) return;
    final rep = widget.reportSignals;
    if (rep.selectedJobOrder.value?.id != jobId) return;

    _isApplyingProgrammaticText = true;
    try {
      final serial = draft['routerSerial'] as String?;
      if (serial != null) {
        rep.routerSerial.value = serial;
        _serialController.text = serial;
      }
      final model = draft['routerModel'] as String?;
      if (model != null && model.isNotEmpty) {
        rep.routerModel.value = model;
      }
      if (draft.containsKey('lcp')) {
        rep.lcp.value = draft['lcp'] as String?;
      }
      if (draft.containsKey('nap')) {
        rep.nap.value = draft['nap'] as String?;
      }
      final napPort = draft['napPort'] as String?;
      if (napPort != null && napPort.isNotEmpty) {
        rep.napPort.value = napPort;
      }
      final vlan = draft['vlan'] as String?;
      if (vlan != null && vlan.isNotEmpty) {
        rep.vlan.value = vlan;
      }
      if (draft.containsKey('planId') || draft.containsKey('planName')) {
        rep.setPlan(
          draft['planId'] is num ? (draft['planId'] as num).toInt() : null,
          draft['planName'] as String?,
        );
      }
      final conn = draft['connectionType'] as String?;
      if (conn != null && conn.isNotEmpty) {
        rep.connectionType.value = conn;
      }
      final usage = draft['usageType'] as String?;
      if (usage != null && usage.trim().isNotEmpty) {
        rep.usageType.value = usage.trim();
      }
      final vBy = draft['visitBy'] as String?;
      if (vBy != null && vBy.isNotEmpty) {
        rep.visitBy.value = vBy;
      }
      final vWith = draft['visitWith'] as String?;
      if (vWith != null && vWith.isNotEmpty) {
        rep.visitWith.value = vWith;
      }
      final remarks = draft['remarks'] as String?;
      if (remarks != null) {
        rep.remarks.value = remarks;
        _remarksController.text = remarks;
      }
      final matsRaw = draft['materialsUsed'];
      if (matsRaw is Map) {
        final mats = <String, int>{};
        matsRaw.forEach((k, v) {
          final qty = v is num ? v.toInt() : int.tryParse(v.toString()) ?? 0;
          if (qty > 0) mats[k.toString()] = qty;
        });
        rep.materialsUsed.value = mats;
      }
      final photosRaw = draft['photos'];
      if (photosRaw is Map) {
        final restoredPhotos = <JobPhoto, String>{};
        photosRaw.forEach((k, v) {
          /*
          final match =
              JobPhoto.values.where((p) => p.name == k.toString()).firstOrNull;
          */
          // Gene - Dec, 14, 2026: ignore removed report slots when restoring saved drafts
          final match = JobPhoto.reportPhotos
              .where((p) => p.name == k.toString())
              .firstOrNull;
          if (match != null && v is String) {
            restoredPhotos[match] = v;
          }
        });
        if (restoredPhotos.isNotEmpty) {
          rep.photos.value = restoredPhotos;
        }
      }
      final sig = draft['signature'] as String?;
      if (sig != null && sig.isNotEmpty) {
        rep.setSignature(sig);
      }
    } finally {
      _isApplyingProgrammaticText = false;
    }

    if (mounted) {
      setState(() {
        _draftRestored = true;
        _hasUnsavedChanges = true;
      });
      final restoredLcp = rep.lcp.value?.trim() ?? '';
      final restoredNap = rep.nap.value?.trim() ?? '';
      if (restoredLcp.isNotEmpty && restoredNap.isNotEmpty) {
        unawaited(
          _refreshBoxPortAvailability(
            restoredLcp,
            restoredNap,
            resetIfInvalid: false,
          ),
        );
      }
    }
  }

  Future<void> _discardDraft(ReportSignals rep) async {
    final job = rep.selectedJobOrder.value;
    if (job != null) {
      await DraftStorageService.instance.clearDraft(_draftKeyFor(job.id));
      _isApplyingProgrammaticText = true;
      try {
        rep.setJobOrder(job);
        _serialController.text = rep.routerSerial.value;
        _remarksController.text = rep.remarks.value;
        _dbmController.text = rep.opticalPower.value.toStringAsFixed(1);
        _signatureController.clear();
      } finally {
        _isApplyingProgrammaticText = false;
      }
    }
    if (mounted) {
      setState(() {
        _draftRestored = false;
        _hasUnsavedChanges = false;
      });
    }
  }

  Future<String?> _pick(ImageSource source) =>
      (widget.pickImage ?? ImageCaptureService.instance.pickAsDataUrl)(source);

  Future<void> _handleScanRouterSerial() async {
    final scanFn = widget.scanBarcode ?? SerialScannerSheet.show;
    final scanned = await scanFn(context);
    if (!mounted || scanned == null) return;
    final clean = scanned.trim();
    if (clean.isNotEmpty) {
      setState(() {
        _serialController.text = clean;
      });
      widget.reportSignals.routerSerial.value = clean;
      unawaited(_checkSerialVanMatch(clean));
      _markDirtyAndSave();
    }
  }

  /*
  /// Debounced export after a stroke so fast consecutive strokes don't
  /// repeatedly encode PNGs on the UI thread, while ensuring signature is ready.
  void _onStrokeEnd() {
    _signatureDebounce?.cancel();
    _signatureDebounce = Timer(const Duration(milliseconds: 300), () {
      _captureSignature();
    });
  }

  Future<void> _captureSignature() async {
    final dataUrl = await _signatureController.toDataUrl();
    if (!mounted) return;
    widget.reportSignals.setSignature(dataUrl);
  }
  */
  // Gene - Oct 13, 2026: Debounced auto-save deprecated in favor of explicit Save & Lock button to prevent UI re-renders during active stroke drawing.

  /*
  // Gene - Oct 13, 2026: Opens dedicated modal dialog for subscriber signature to isolate signing from list scrolling.
  Future<void> _openSignatureDialog(ReportSignals rep) async {
    final dialogController = SignatureController();
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.draw_rounded, size: 24, color: AppTheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Subscriber Signature',
                    style: dialogContext.text.titleMedium),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Please sign in the space below:',
                  style: dialogContext.text.bodySmall,
                ),
                const SizedBox(height: 12),
                SignaturePad(
                  controller: dialogController,
                  height: 200,
                  enabled: true,
                ),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () => dialogController.clear(),
              icon: const Icon(Icons.backspace_outlined, size: 20),
              label: const Text('Clear'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(null),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () async {
                if (dialogController.isEmpty) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    const SnackBar(
                      content: Text('Please draw signature before saving'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                  return;
                }
                final dataUrl = await dialogController.toDataUrl();
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop(dataUrl);
                }
              },
              icon: const Icon(Icons.check_rounded, size: 20),
              label: const Text('Done'),
            ),
          ],
        );
      },
    );

    if (result != null && mounted) {
      rep.setSignature(result);
      _signatureController.clear();
      setState(() => _isSignaturePadActive = false);
    }
  }
  */
  // Gene - Oct 13, 2026: Removed signature dialog in favor of inline locked signature pad with Done/Save and Unlock to sign.
  Future<void> _saveAndLockSignature(ReportSignals rep) async {
    _signatureDebounce?.cancel();
    if (!_signatureController.isEmpty) {
      final dataUrl = await _signatureController.toDataUrl();
      if (dataUrl != null && mounted) {
        rep.setSignature(dataUrl);
        _markDirtyAndSave();
      }
      _signatureController.clear();
    }
    if (mounted) {
      setState(() => _isSignaturePadActive = false);
    }
  }

  Future<void> _handleSubmit() async {
    final rep = widget.reportSignals;

    /*
    // Gene - Nov, 26, 2026: Block completion report submission if the selected Job Order has not been started yet (or is finished).
    final currentJob = rep.selectedJobOrder.value;
    if (currentJob != null && !currentJob.isWorkUnlocked) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
              'Start this job order before submitting a completion report.'),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    */
    // Gene - Dec, 8, 2026: block report submission on view-only or locked job orders
    final currentJob = rep.selectedJobOrder.value;
    if (currentJob != null &&
        (currentJob.isViewOnlyOrder || !currentJob.isWorkUnlocked)) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            currentJob.isViewOnlyOrder
                ? 'This job order is view-only and cannot be modified.'
                : 'Start this job order before submitting a completion report.',
          ),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Gene - Dec, 14, 2026: validate all required plant, hardware, photo proof, and signature fields
    /*
    // Check 1: Modem / Router Serial Number
    if (_serialController.text.trim().isEmpty) {
      if (_hardwareSectionKey.currentContext != null) {
        Scrollable.ensureVisible(
          _hardwareSectionKey.currentContext!,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
      _formKey.currentState?.validate();
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text('Modem / Router Serial Number is required.'),
              ),
            ],
          ),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Check 2: Form validation
    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text('Please correct the highlighted form errors.'),
              ),
            ],
          ),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Check 3: Customer Signature
    if (_signatureController.isEmpty && !rep.hasSignature.value) {
      if (_signOffSectionKey.currentContext != null) {
        Scrollable.ensureVisible(
          _signOffSectionKey.currentContext!,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                    'Customer signature is required before saving report.'),
              ),
            ],
          ),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    */
    // Check 1: Hardware & Port required fields
    final missingHardware = <String>[
      if (_serialController.text.trim().isEmpty) 'Modem / ONT Serial Number',
      if (rep.lcp.value?.trim().isNotEmpty != true) 'LCP Cabinet',
      if (rep.nap.value?.trim().isNotEmpty != true) 'NAP Box',
      if (rep.napPort.value.trim().isEmpty) 'NAP Port',
      if (rep.vlan.value.trim().isEmpty) 'VLAN',
      if (rep.connectionType.value.trim().isEmpty) 'Connection Type',
      if (rep.routerModel.value.trim().isEmpty) 'Approved ONT Model',
    ];
    if (missingHardware.isNotEmpty) {
      if (_hardwareSectionKey.currentContext != null) {
        Scrollable.ensureVisible(
          _hardwareSectionKey.currentContext!,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
      _formKey.currentState?.validate();
      final errorMessage = missingHardware.length == 1 &&
              missingHardware.first == 'Modem / ONT Serial Number'
          ? 'Modem / Router Serial Number is required.'
          : 'Missing required fields: ${missingHardware.join(', ')}.';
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
              Expanded(child: Text(errorMessage)),
            ],
          ),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Check 2: Form validation
    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text('Please correct the highlighted form errors.'),
              ),
            ],
          ),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Check 3: Required photo proofs
    /*
    final missingPhotos = [
      for (final photo in JobPhoto.reportPhotos)
        if (rep.photoFor(photo)?.trim().isNotEmpty != true) photo.label,
    ];
    */
    // Gene - Dec, 15, 2026: check only requiredReportPhotos so Speed Test stays optional
    final missingPhotos = [
      for (final photo in JobPhoto.requiredReportPhotos)
        if (rep.photoFor(photo)?.trim().isNotEmpty != true) photo.label,
    ];
    if (missingPhotos.isNotEmpty) {
      if (_photoSectionKey.currentContext != null) {
        Scrollable.ensureVisible(
          _photoSectionKey.currentContext!,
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
                  'Missing required photos: ${missingPhotos.join(', ')}.',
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

    // Check 4: Customer Signature
    if (_signatureController.isEmpty && !rep.hasSignature.value) {
      if (_signOffSectionKey.currentContext != null) {
        Scrollable.ensureVisible(
          _signOffSectionKey.currentContext!,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                    'Customer signature is required before saving report.'),
              ),
            ],
          ),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    FocusScope.of(context).unfocus();
    _signatureDebounce?.cancel();

    // Gene - Dec, 13, 2026: pre-submit live/offline check to prevent saving an already occupied LCP-NAP-PORT
    final checkLcp = rep.lcp.value?.trim() ?? '';
    final checkNap = rep.nap.value?.trim() ?? '';
    final checkPort = rep.napPort.value.trim();
    if (checkLcp.isNotEmpty && checkNap.isNotEmpty && checkPort.isNotEmpty) {
      /*
      final portCheck = await _portService.checkPortAvailable(
        lcp: checkLcp,
        nap: checkNap,
        port: checkPort,
      );
      if (!mounted) return;
      if (portCheck != null && portCheck.disabled) {
      */
      final portCheck = await _portService.checkPortAvailable(
        lcp: checkLcp,
        nap: checkNap,
        port: checkPort,
        excludeJobOrderId: rep.selectedJobOrder.value?.id,
      );
      if (!mounted) return;
      final usedLocally = _getUsedPorts(rep).any(
        (u) => PortAvailabilityService.samePort(u, checkPort),
      );
      if ((portCheck != null && portCheck.disabled) || usedLocally) {
        if (_hardwareSectionKey.currentContext != null) {
          Scrollable.ensureVisible(
            _hardwareSectionKey.currentContext!,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
          );
        }
        setState(() => _portsExpanded = true);
        unawaited(
          _refreshBoxPortAvailability(
            checkLcp,
            checkNap,
            resetIfInvalid: true,
          ),
        );
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${portCheck?.port ?? checkPort} on ${portCheck?.lcpNap ?? '$checkLcp $checkNap'} is already in use. Please choose an available port.',
            ),
            backgroundColor: AppTheme.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }

    if (!_signatureController.isEmpty) {
      rep.setSignature(await _signatureController.toDataUrl());
      if (!mounted) return;
    }
    rep.routerSerial.value = _serialController.text.trim();
    rep.remarks.value = _remarksController.text.trim();

    final success = await rep.submitReport(
      widget.jobsSignals.repository,
      technicianEmail: widget.jobsSignals.technicianEmail.value,
    );

    if (!mounted) return;

    if (success) {
      await _persistJobOrderMaterials(rep);
      if (!mounted) return;
      // Gene - Nov, 23, 2026: Clear saved draft and unsaved-changes flag before closing/notifying on successful report save.
      _draftDebounce?.cancel();
      final job = rep.selectedJobOrder.value;
      if (job != null) {
        await DraftStorageService.instance.clearDraft(_draftKeyFor(job.id));
      }
      // Gene - Dec, 13, 2026: reload local SQLite jobs right after saving report and pop after PopScope rebuilds
      await widget.jobsSignals.reloadFromLocal();
      if (!mounted) return;
      setState(() {
        _hasUnsavedChanges = false;
        _draftRestored = false;
      });
      HapticFeedback.mediumImpact().catchError((_) {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded,
                  color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  rep.submissionMessage.value ??
                      'Report submitted successfully!',
                  style: context.text.bodySmall!.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
          backgroundColor: AppTheme.success,
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
      /*
      widget.onReportSubmitted?.call();
      */
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onReportSubmitted?.call();
      });
    }
  }

  /*
  @override
  Widget build(BuildContext context) {
    final rep = widget.reportSignals;

    return Scaffold(
      appBar: AppBar(title: const Text('Completion report')),
      bottomNavigationBar: _buildSaveBar(rep),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildJobOrderSummary(rep),
  */
  // Gene - Nov, 23, 2026: Wrapped Completion report in PopScope unsaved-changes guard and added restored-draft banner.
  Future<void> _handleBackWithUnsavedDraft() async {
    // Gene - Dec, 13, 2026: bail out cleanly if unsaved flag cleared right before pop callback ran
    if (!_hasUnsavedChanges) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    await _saveDraftNow();
    if (!mounted) return;
    final leave = await showConfirmDialog(
      context,
      title: 'Leave report?',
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

  Widget _buildDraftRestoredBanner(ReportSignals rep) {
    if (!_draftRestored) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('report_draft_restored_banner'),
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
            key: const ValueKey('discard_report_draft_button'),
            onPressed: () => _discardDraft(rep),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rep = widget.reportSignals;

    return SignalBuilder(
      builder: (context) {
        final submitting = rep.isSubmitting.value;
        /*
        // Gene - Nov, 26, 2026: Show timing lock banner at the top of CreateReportScreen if job is not started/unlocked.
        final selectedJob = rep.selectedJobOrder.value;
        final isTimingLocked = selectedJob != null && !selectedJob.isWorkUnlocked;
        */
        // Gene - Dec, 8, 2026: treat view-only jobs as locked on CreateReportScreen
        final selectedJob = rep.selectedJobOrder.value;
        final isTimingLocked = selectedJob != null &&
            (selectedJob.isViewOnlyOrder || !selectedJob.isWorkUnlocked);
        return PopScope(
          canPop: !_hasUnsavedChanges || submitting,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            unawaited(_handleBackWithUnsavedDraft());
          },
          child: Scaffold(
            appBar: AppBar(title: const Text('Completion report')),
            bottomNavigationBar: _buildSaveBar(rep),
            body: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isTimingLocked)
                      WorkTimingLockBanner(
                        key: const ValueKey('report_timing_lock_banner'),
                        status: selectedJob.workTimingStatus,
                        startTime: selectedJob.effectiveTimingStart,
                        endTime: selectedJob.effectiveTimingEnd,
                      ),
                    _buildDraftRestoredBanner(rep),
                    _buildJobOrderSummary(rep),
                    const SizedBox(height: 16),

                    // Step 1: Network Plant & Hardware Details
                    KeyedSubtree(
                      key: _hardwareSectionKey,
                      child: _buildHardwareSection(rep),
                    ),
                    const SizedBox(height: 16),

                    /*
              // Step 2: Optical Power Reading Gauge & Input
              _buildOpticalPowerSection(rep),
              const SizedBox(height: 16),
              */
                    // Gene - Oct 13, 2026: Removed optical reading from report screen as requested. Remaining sections follow physical flow.

                    // Step 2: Materials Consumed On-Site
                    _buildMaterialsSection(rep),
                    const SizedBox(height: 16),

                    // Step 3: Photo Proof Attachments
                    KeyedSubtree(
                      key: _photoSectionKey,
                      child: _buildPhotoProofSection(rep),
                    ),
                    const SizedBox(height: 16),

                    // Step 4: Customer Electronic Sign-Off
                    KeyedSubtree(
                      key: _signOffSectionKey,
                      child: _buildCustomerSignOffSection(rep),
                    ),
                    const SizedBox(height: 16),

                    // Step 5: Technician Remarks & Status
                    _buildRemarksSection(),
                    const SizedBox(height: 24),

                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The screen's one red verb. The line above it names what is still
  /// missing instead of greying the button out silently; saving still runs
  /// the validation that scrolls to the first empty field.
  Widget _buildSaveBar(ReportSignals rep) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _serialController,
      builder: (context, serial, _) => ListenableBuilder(
        listenable: _signatureController,
        builder: (context, _) => SignalBuilder(
          builder: (context) {
            /*
            final submitting = rep.isSubmitting.value;
            final photos = rep.attachedPhotoCount.value;
            /*
            final total = JobPhoto.values.length;
            */
            // Gene - Oct 13, 2026: Set total required photos to 4 (Signed Contract, Set Up, Box Reading, Router Reading).
            final total = JobPhoto.reportPhotos.length;
            final missing = <String>[
              if (serial.text.trim().isEmpty) 'serial number',
              if (photos < total) '${total - photos} of $total photos',
              if (!rep.hasSignature.value && _signatureController.isEmpty)
                'signature',
            ];
            */
            // Gene - Dec, 14, 2026: show all missing required JO fields in bottom save bar
            /*
            final submitting = rep.isSubmitting.value;
            final total = JobPhoto.reportPhotos.length;
            final attached = JobPhoto.reportPhotos
                .where((p) => rep.photoFor(p)?.trim().isNotEmpty == true)
                .length;
            */
            // Gene - Dec, 15, 2026: count requiredReportPhotos in bottom save bar so optional Speed Test is not flagged missing
            final submitting = rep.isSubmitting.value;
            final total = JobPhoto.requiredReportPhotos.length;
            final attached = JobPhoto.requiredReportPhotos
                .where((p) => rep.photoFor(p)?.trim().isNotEmpty == true)
                .length;
            final hasSig =
                rep.hasSignature.value || !_signatureController.isEmpty;
            final missing = <String>[
              if (rep.lcp.value?.trim().isNotEmpty != true) 'LCP',
              if (rep.nap.value?.trim().isNotEmpty != true) 'NAP',
              if (rep.napPort.value.trim().isEmpty) 'port',
              if (rep.vlan.value.trim().isEmpty) 'VLAN',
              if (rep.connectionType.value.trim().isEmpty) 'connection type',
              if (serial.text.trim().isEmpty) 'serial number',
              if (rep.routerModel.value.trim().isEmpty) 'ONT model',
              if (attached < total) '${total - attached} of $total photos',
              if (!hasSig) 'signature',
            ];
            /*
            return StickyActionBar(
              label: submitting ? 'Saving…' : 'Save report',
              icon: Icons.check_circle_outline_rounded,
              why: missing.isEmpty
                  ? 'All steps done · saved on the phone first, sent when online'
                  : 'Missing: ${missing.join(' · ')}',
              onPressed: submitting ? null : _handleSubmit,
            );
            */
            /*
            // Gene - Nov, 26, 2026: Disable Save report button when selected job order is not started/unlocked.
            final selectedJob = rep.selectedJobOrder.value;
            final isTimingLocked =
                selectedJob != null && !selectedJob.isWorkUnlocked;
            return StickyActionBar(
              label: submitting ? 'Saving…' : 'Save report',
              icon: Icons.check_circle_outline_rounded,
              why: isTimingLocked
                  ? 'Locked until started · go back and tap Start on the job order'
                  : (missing.isEmpty
                      ? 'All steps done · saved on the phone first, sent when online'
                      : 'Missing: ${missing.join(' · ')}'),
              onPressed: (submitting || isTimingLocked) ? null : _handleSubmit,
            );
            */
            // Gene - Dec, 8, 2026: keep Save report disabled on view-only or locked job orders
            final selectedJob = rep.selectedJobOrder.value;
            final isTimingLocked = selectedJob != null &&
                (selectedJob.isViewOnlyOrder || !selectedJob.isWorkUnlocked);
            return StickyActionBar(
              label: submitting ? 'Saving…' : 'Save report',
              icon: Icons.check_circle_outline_rounded,
              why: isTimingLocked
                  ? (selectedJob.isViewOnlyOrder
                      ? 'View only · this job order cannot be edited'
                      : 'Locked until started · go back and tap Start on the job order')
                  : (missing.isEmpty
                      ? 'All steps done · saved on the phone first, sent when online'
                      : 'Missing: ${missing.join(' · ')}'),
              onPressed: (submitting || isTimingLocked) ? null : _handleSubmit,
            );
          },
        ),
      ),
    );
  }

  /// A report always belongs to the job order the technician opened, so the
  /// job is shown read-only rather than as a picker. Letting it be changed
  /// here allowed a report to be filed against the wrong job.
  /*
  Widget _buildJobOrderSummary(ReportSignals rep) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SignalBuilder(
          builder: (context) {
            final job = rep.selectedJobOrder.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.receipt_long_rounded,
                        size: 18, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Job Order',
                        style: context.text.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (job == null)
                  Text(
                    'No job order is linked to this report.',
                    style: context.text.bodySmall,
                  )
                else ...[
                  Text(
                    job.displayTicketNumber,
                    style: context.text.titleSmall!.copyWith(
                      fontFamily: 'JetBrains Mono',
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                      color: AppTheme.brandInkOf(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    job.customerName,
                    style: context.text.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    job.address,
                    style: context.text.bodySmall,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
  */
/*
  // Gene - Oct 13, 2026: Enhanced Job Order & Subscriber summary card to display ticket, customer, plan, contact, and barangay/address matching AppSheet header hierarchy.
  Widget _buildJobOrderSummary(ReportSignals rep) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SignalBuilder(
          builder: (context) {
            final job = rep.selectedJobOrder.value;
            if (job == null) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.receipt_long_rounded,
                          size: 18, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Job Order & Subscriber',
                          style: context.text.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No job order is linked to this report.',
                    style: context.text.bodySmall,
                  ),
                ],
              );
            }

            final fullAddress = [
              job.address.trim(),
              if (job.barangay != null && job.barangay!.trim().isNotEmpty)
                'Brgy. ${job.barangay!.trim()}',
              if (job.city != null && job.city!.trim().isNotEmpty)
                job.city!.trim(),
            ].where((s) => s.isNotEmpty).join(', ');

            final phone = [
              if (job.contactNumber != null &&
                  job.contactNumber!.trim().isNotEmpty)
                job.contactNumber!.trim(),
              if (job.secondContactNumber != null &&
                  job.secondContactNumber!.trim().isNotEmpty)
                job.secondContactNumber!.trim(),
            ].join(' · ');

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Icon(Icons.receipt_long_rounded,
                        size: 20, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Job Order & Subscriber',
                        style: context.text.titleMedium,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.fillOf(context),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        job.displayTicketNumber,
                        style: context.text.labelSmall!.copyWith(
                          fontFamily: 'JetBrains Mono',
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brandInkOf(context),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  job.customerName,
                  style: context.text.titleSmall!.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (job.accountNo != null &&
                    job.accountNo!.isNotEmpty &&
                    job.accountNo != job.displayTicketNumber) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Account No. ${job.accountNo!}',
                    key: const ValueKey('report_account_no_label'),
                    style: context.text.labelMedium!.copyWith(
                      color: AppTheme.secondaryInkOf(context),
                    ),
                  ),
                ],
                if (job.planName != null && job.planName!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      /*
                      Icon(Icons.wifi_rounded,
                          size: 16, color: AppTheme.secondaryInkOf(context)), // map furniture
                      */
                      // Gene - Oct 13, 2026: Set icon size to 20 to meet outdoor readability standard.
                      Icon(Icons.wifi_rounded,
                          size: 20, color: AppTheme.secondaryInkOf(context)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${job.planName!} · Fiber to the Home',
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (phone.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      /*
                      Icon(Icons.call_outlined,
                          size: 16, color: AppTheme.secondaryInkOf(context)), // map furniture
                      */
                      // Gene - Oct 13, 2026: Set icon size to 20 to meet outdoor readability standard.
                      Icon(Icons.call_outlined,
                          size: 20, color: AppTheme.secondaryInkOf(context)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          phone,
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (fullAddress.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child:
                            /*
                            Icon(Icons.location_on_outlined,
                                size: 16, color: AppTheme.secondaryInkOf(context)), // map furniture
                            */
                            // Gene - Oct 13, 2026: Set icon size to 20 to meet outdoor readability standard.
                            Icon(Icons.location_on_outlined,
                                size: 20, color: AppTheme.secondaryInkOf(context)),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          fullAddress,
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
*/
  // Gene - Oct 13, 2026: Displayed subscriber PPPoE / RADIUS username badge with 1-tap clipboard copy at the top of the report for dedicated Wi-Fi records.
  Widget _buildJobOrderSummary(ReportSignals rep) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SignalBuilder(
          builder: (context) {
            final job = rep.selectedJobOrder.value;
            final isDark = Theme.of(context).brightness == Brightness.dark;
            if (job == null) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.receipt_long_rounded,
                          size: 20, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Job Order & Subscriber',
                          style: context.text.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No job order is linked to this report.',
                    style: context.text.bodySmall,
                  ),
                ],
              );
            }

            /*
            final fullAddress = [
              job.address.trim(),
              if (job.barangay != null && job.barangay!.trim().isNotEmpty)
                'Brgy. ${job.barangay!.trim()}',
              if (job.city != null && job.city!.trim().isNotEmpty)
                job.city!.trim(),
            ].where((s) => s.isNotEmpty).join(', ');

            final phone = [
              if (job.contactNumber != null &&
                  job.contactNumber!.trim().isNotEmpty)
                job.contactNumber!.trim(),
              if (job.secondContactNumber != null &&
                  job.secondContactNumber!.trim().isNotEmpty)
                job.secondContactNumber!.trim(),
            ].join(' · ');
            */
            // Gene - Oct 13, 2026: Removed un-important read-only contact number and address fields from report summary card.

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Icon(Icons.receipt_long_rounded,
                        size: 20, color: AppTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Job Order & Subscriber',
                        style: context.text.titleMedium,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.fillOf(context),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        job.displayTicketNumber,
                        style: context.text.labelSmall!.copyWith(
                          fontFamily: 'JetBrains Mono',
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brandInkOf(context),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  job.customerName,
                  style: context.text.titleSmall!.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (job.accountNo != null &&
                    job.accountNo!.isNotEmpty &&
                    job.accountNo != job.displayTicketNumber) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Account No. ${job.accountNo!}',
                    key: const ValueKey('report_account_no_label'),
                    style: context.text.labelMedium!.copyWith(
                      color: AppTheme.secondaryInkOf(context),
                    ),
                  ),
                ],
                /*
                if (job.planName != null && job.planName!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(Icons.wifi_rounded,
                          size: 20, color: AppTheme.secondaryInkOf(context)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${job.planName!} · Fiber to the Home',
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                */
                // Gene - Oct 13, 2026: Subscription plan dropdown selector allowing technician to upgrade or change plan on-site.
                SignalBuilder(
                  builder: (context) {
                    final activePlanId = rep.planId.value ?? job.planId;
                    final activePlanName = rep.planName.value ?? job.planName;

                    final plans = List<PlanDto>.from(_availablePlans);
                    int? matchedId;

                    if (activePlanId != null &&
                        plans.any((p) => p.id == activePlanId)) {
                      matchedId = activePlanId;
                    } else if (activePlanName != null &&
                        activePlanName.trim().isNotEmpty) {
                      final found = plans.where((p) =>
                          p.name.trim().toLowerCase() ==
                          activePlanName.trim().toLowerCase());
                      if (found.isNotEmpty) {
                        matchedId = found.first.id;
                      } else {
                        final fallbackId = activePlanId ?? -999;
                        plans.insert(
                          0,
                          PlanDto(
                            id: fallbackId,
                            name: activePlanName.trim(),
                            description: 'Assigned Subscription Plan',
                            amount: 0,
                          ),
                        );
                        matchedId = fallbackId;
                      }
                    } else if (plans.isNotEmpty) {
                      matchedId = plans.first.id;
                    }

                    final isUpgraded = (activePlanName != null &&
                            job.planName != null &&
                            activePlanName.trim() != job.planName!.trim()) ||
                        (activePlanId != null &&
                            job.planId != null &&
                            activePlanId != job.planId);

                    return Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 2),
                      child: DropdownButtonFormField<int>(
                        key: const ValueKey('plan_dropdown_field'),
                        initialValue: matchedId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: 'Subscription Plan',
                          prefixIcon: const Icon(Icons.wifi_rounded, size: 20),
                          helperText: isUpgraded
                              ? 'Plan updated on-site from: ${job.planName ?? "Initial Plan"}'
                              : 'Select to update or upgrade plan on-site',
                          helperStyle: isUpgraded
                              ? context.text.labelSmall!.copyWith(
                                  color: AppTheme.successInkOf(context),
                                  fontWeight: FontWeight.w600,
                                )
                              : null,
                        ),
                        items: plans.map((plan) {
                          final priceSuffix = plan.amount > 0
                              ? ' · ${plan.formattedPrice}'
                              : '';
                          return DropdownMenuItem<int>(
                            value: plan.id,
                            child: Text(
                              '${plan.name}$priceSuffix',
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodyMedium,
                            ),
                          );
                        }).toList(),
                        onChanged: (newId) {
                          if (newId != null) {
                            final chosen =
                                plans.firstWhere((p) => p.id == newId);
                            rep.setPlan(chosen.id, chosen.name);
                            _markDirtyAndSave();
                          }
                        },
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                // RADIUS / Wi-Fi dedicated account identity
                Container(
                  key: const ValueKey('radius_username_banner'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: isDark ? AppTheme.darkInput : AppTheme.fillLight,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color:
                          isDark ? AppTheme.borderDark : AppTheme.borderLight,
                      width: 0.5,
                    ),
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
                              'RADIUS / Wi-Fi Username',
                              style: context.text.labelSmall!.copyWith(
                                color: AppTheme.secondaryInkOf(context),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              job.radiusUsername,
                              style: context.text.bodyMedium!.copyWith(
                                fontFamily: 'JetBrains Mono',
                                fontWeight: FontWeight.w700,
                                color: AppTheme.brandInkOf(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('copy_radius_username_button'),
                        icon: const Icon(Icons.copy_rounded, size: 20),
                        tooltip: 'Copy username',
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 36, minHeight: 36),
                        /*
                        onPressed: () {
                          Clipboard.setData(
                              ClipboardData(text: job.radiusUsername));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content:
                                  Text('RADIUS username copied to clipboard'),
                              duration: Duration(seconds: 2),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                        */
                        /*
                        // Gene - Oct 13, 2026: Disable copy button if username is empty.
                        onPressed: job.radiusUsername.trim().isEmpty
                            ? null
                            : () {
                        */
                        // Gene - Dec, 8, 2026: also disable copying RADIUS username when job is view-only or locked
                        onPressed: (job.radiusUsername.trim().isEmpty ||
                                job.isViewOnlyOrder ||
                                !job.isWorkUnlocked)
                            ? null
                            : () {
                                Clipboard.setData(
                                    ClipboardData(text: job.radiusUsername));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                        'RADIUS username copied to clipboard'),
                                    duration: Duration(seconds: 2),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              },
                      ),
                    ],
                  ),
                ),
                /*
                if (phone.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(Icons.call_outlined,
                          size: 20, color: AppTheme.secondaryInkOf(context)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          phone,
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (fullAddress.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Icon(Icons.location_on_outlined,
                            size: 20, color: AppTheme.secondaryInkOf(context)),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          fullAddress,
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                */
                // Gene - Oct 13, 2026: Removed un-important phone number and street address rows from report summary per user request.
              ],
            );
          },
        ),
      ),
    );
  }

  // Gene - Oct 13, 2026: Commented out unused _buildOpticalPowerSection since Optical reading was removed from the report as requested.
  /*
  Widget _buildOpticalPowerSection(ReportSignals rep) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: StepHeader(
                      number: 2, title: 'Optical reading', done: true),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Live Quality Gauge
            SignalBuilder(
              builder: (context) {
                return OpticalPowerGauge(
                    opticalPowerDbm: rep.opticalPower.value);
              },
            ),

            const SizedBox(height: 16),

            // Slider & Manual Text Input Row
            Row(
              children: [
                Expanded(
                  child: SignalBuilder(
                    builder: (context) {
                      final dbm = rep.opticalPower.value;
                      return Slider(
                        value: dbm,
                        min: -35.0,
                        max: -8.0,
                        divisions: 54,
                        activeColor: AppTheme.primary,
                        onChanged: (val) {
                          rep.opticalPower.value =
                              double.parse(val.toStringAsFixed(1));
                          _dbmController.text = val.toStringAsFixed(1);
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    controller: _dbmController,
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      suffixText: 'dBm',
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onChanged: (val) {
                      final parsed = double.tryParse(val);
                      if (parsed != null && parsed >= -40 && parsed <= 0) {
                        rep.opticalPower.value = parsed;
                      }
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
  */

/*
  Widget _buildHardwareSection(ReportSignals rep) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _serialController,
                    builder: (context, serial, _) => StepHeader(
                      number: 2,
                      title: 'Hardware & port',
                      done: serial.text.trim().isNotEmpty,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Router SN
            TextFormField(
              controller: _serialController,
              style: const TextStyle(fontFamily: 'JetBrains Mono'),
              onChanged: (val) {
                widget.reportSignals.routerSerial.value = val;
                unawaited(_checkSerialVanMatch(val));
              },
              decoration: InputDecoration(
                labelText: 'Modem / ONT Serial Number (SN)',
                prefixIcon: const Icon(Icons.qr_code_rounded, size: 20),
                suffixIcon: IconButton(
                  key: const ValueKey('scan_router_serial_button'),
                  tooltip: 'Scan Serial Barcode',
                  icon: const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: AppTheme.primary,
                    size: 22,
                  ),
                  onPressed: _handleScanRouterSerial,
                ),
                hintText: 'e.g. HWTC12345678 or ZTE8839001',
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) {
                  return 'Please enter modem/router serial number';
                }
                return null;
              },
            ),
            if (_matchedSerialUnit != null)
              VanSerialMatchBadge(unit: _matchedSerialUnit!),
            const SizedBox(height: 12),

            // ONT model: the same searchable sheet as the NAP box below,
            // because the approved catalog keeps growing.
            SignalBuilder(
              builder: (context) {
                final model = rep.routerModel.value;
                return PickerField(
                  key: const ValueKey('router_model_field'),
                  label: 'Approved ONT Model',
                  value: model,
                  placeholder: 'Select or filter model...',
                  icon: Icons.router_rounded,
                  onTap: () async {
                    final picked = await RouterModelPicker.show(
                      context,
                      routers: _availableRouters,
                      selected: model,
                    );
                    if (picked != null) {
                      rep.routerModel.value = picked;
                      _markDirtyAndSave();
                    }
                  },
                );
              },
            ),
            const SizedBox(height: 12),

            // NAP Box: searchable sheet, one tap to pick.
            SignalBuilder(
              builder: (context) {
                final selected = rep.nap.value;
                return PickerField(
                  key: const ValueKey('nap_dropdown_field'),
                  label: 'NAP Box',
                  value: selected,
                  placeholder: 'Select or filter NAP (e.g. NAP 001)...',
                  icon: Icons.hub_rounded,
                  onTap: () => _showNapFilterDialog(context, rep, isDark),
                );
              },
            ),
            const SizedBox(height: 14),
            SignalBuilder(
              builder: (context) {
                final port = rep.napPort.value;
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'NAP PORT',
                            style: context.text.labelMedium!.copyWith(
                                color: AppTheme.secondaryInkOf(context)),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            port.isEmpty ? 'Not selected' : port,
                            style: context.text.bodyLarge!.copyWith(
                              fontWeight: FontWeight.w500,
                              color: port.isEmpty
                                   ? AppTheme.secondaryInkOf(context)
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Semantics(
                      button: true,
                      expanded: _portsExpanded,
                      label: _portsExpanded
                          ? 'Close port tiles'
                          : 'Change NAP port',
                      child: TextButton.icon(
                        key: const ValueKey('nap_port_toggle'),
                        onPressed: () =>
                            setState(() => _portsExpanded = !_portsExpanded),
                        icon: Icon(
                          _portsExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                        ),
                        label: Text(_portsExpanded ? 'Done' : 'Change'),
                      ),
                    ),
                  ],
                );
              },
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: _portsExpanded
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SignalBuilder(
                        builder: (context) {
                          final names =
                              _availablePorts.map((p) => p.name).toList();
                          return PortTileGrid(
                            ports: names,
                            selected: rep.napPort.value,
                            onSelected: (port) {
                              rep.napPort.value = port;
                              setState(() => _portsExpanded = false);
                            },
                          );
                        },
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showNapFilterDialog(
      BuildContext context, ReportSignals rep, bool isDark) async {
    final selectedLcpRaw = rep.lcp.value!.trim();
    final lcpVars = PortAvailabilityService.labelVariants(
      selectedLcpRaw,
      'lcp',
    );
    final cabinetLocations = <LcpNapDto>[
      for (final loc in _cachedPlantLocations)
        if (PortAvailabilityService.matchesLabelVariants(
          [loc.lcp],
          lcpVars,
          'lcp',
        ))
          loc,
    ];

    final cabinetNapNames = <String>{
      for (final loc in cabinetLocations)
        if (loc.nap.trim().isNotEmpty) loc.nap.trim().toLowerCase(),
    };
    final cabinetFiltered = <NapDto>[
      for (final n in _availableNaps)
        if (cabinetNapNames.contains(n.name.trim().toLowerCase())) n,
    ];
    for (final loc in cabinetLocations) {
      final napName = loc.nap.trim();
      if (napName.isEmpty) continue;
      final alreadyIncluded = cabinetFiltered.any(
        (n) => n.name.trim().toLowerCase() == napName.toLowerCase(),
      );
      if (!alreadyIncluded) {
        cabinetFiltered.add(
          NapDto(
            id: loc.id,
            name: napName,
            description: loc.lcpNap,
          ),
        );
      }
    }

    final hasCabinetSubset =
        cabinetFiltered.isNotEmpty &&
        cabinetFiltered.length < _availableNaps.length;

    final picked = await SearchablePickerSheet.show<NapDto>(
      context,
      title: 'Select NAP Box',
      icon: Icons.hub_rounded,
      searchHint: 'Filter NAP list (e.g. 001, test)...',
      items: hasCabinetSubset ? cabinetFiltered : _availableNaps,
      allItems: hasCabinetSubset ? _availableNaps : null,
      showAllLabel: 'Show all NAPs',
      showFilteredLabel: 'Show $selectedLcpRaw NAPs only',
      titleOf: (n) => n.name,
      subtitleOf: (n) => n.description,
      matches: (n, q) =>
          n.name.toLowerCase().contains(q) ||
          n.description.toLowerCase().contains(q),
      isSelected: (n) => n.name == rep.nap.value,
      emptyMessage: (q) => 'No NAP matching "$q"',
    );
    if (picked != null) rep.nap.value = picked.name;
  }
*/
  /*
  // Gene - Oct 12, 2026: Calculate ports already in use on this NAP by other subscriber job orders so they are disabled in PortTileGrid.
  Set<String> _getUsedPorts(ReportSignals rep) {
    final used = <String>{};
    final currentJobId = rep.selectedJobOrder.value?.id;
    final currentNap = rep.nap.value;
    if (currentNap == null || currentNap.trim().isEmpty) return used;

    for (final job in widget.jobsSignals.allJobs.value) {
      if (job.id != currentJobId &&
          job.portId != null &&
          job.portId!.trim().isNotEmpty) {
        final jobNap = job.nap?.trim();
        if (jobNap != null &&
            jobNap.toLowerCase() == currentNap.trim().toLowerCase()) {
          used.add(job.portId!.trim());
        }
      }
    }
    return used;
  }
  */
  // Gene - Dec, 13, 2026: match both LCP and NAP labels plus port/portId across active/completed jobs
  Set<String> _getUsedPorts(ReportSignals rep) {
    final used = <String>{};
    final currentJobId = rep.selectedJobOrder.value?.id;
    final currentLcp = rep.lcp.value?.trim() ?? '';
    final currentNap = rep.nap.value?.trim() ?? '';
    if (currentLcp.isEmpty || currentNap.isEmpty) return used;

    final lcpVars = PortAvailabilityService.labelVariants(currentLcp, 'lcp');
    final napVars = PortAvailabilityService.labelVariants(currentNap, 'nap');
    if (lcpVars.isEmpty || napVars.isEmpty) return used;

    for (final job in widget.jobsSignals.allJobs.value) {
      if (job.id == currentJobId) continue;
      if (job.isRescheduledOrder) continue;
      final statusLower = job.status.trim().toLowerCase();
      final onsiteLower = (job.onsiteStatus ?? '').trim().toLowerCase();
      if (statusLower == 'cancelled' ||
          statusLower == 'canceled' ||
          statusLower == 'failed' ||
          onsiteLower == 'cancelled' ||
          onsiteLower == 'canceled' ||
          onsiteLower == 'failed') {
        continue;
      }
      final rawPort = (job.port?.trim().isNotEmpty == true
              ? job.port!.trim()
              : job.portId?.trim()) ??
          '';
      if (rawPort.isEmpty || rawPort == '0') continue;

      final lcpMatched = PortAvailabilityService.matchesLabelVariants(
        [
          job.lcp,
          if (job.lcpId != null && job.lcpId! > 0) 'LCP ${job.lcpId}',
        ],
        lcpVars,
        'lcp',
      );
      if (!lcpMatched) continue;

      final napMatched = PortAvailabilityService.matchesLabelVariants(
        [
          job.nap,
          if (job.napId != null && job.napId! > 0) 'NAP ${job.napId}',
        ],
        napVars,
        'nap',
      );
      if (napMatched) {
        used.add(rawPort);
      }
    }
    return used;
  }

  // Gene - Oct 12, 2026: Show LCP Cabinet selection sheet with search and filter.
  Future<void> _showLcpFilterDialog(
      BuildContext context, ReportSignals rep, bool isDark) async {
    final picked = await SearchablePickerSheet.show<LcpOptionDto>(
      context,
      title: 'Select LCP Cabinet',
      icon: Icons.account_tree_rounded,
      searchHint: 'Filter LCP (e.g. 01, Batingan)...',
      items: _availableLcps,
      titleOf: (l) => l.name,
      subtitleOf: (l) => l.description,
      matches: (l, q) =>
          l.name.toLowerCase().contains(q) ||
          l.description.toLowerCase().contains(q),
      isSelected: (l) => l.name == rep.lcp.value,
      emptyMessage: (q) => 'No LCP matching "$q"',
    );
    if (picked != null) {
      final prev = rep.lcp.value;
      rep.lcp.value = picked.name;
      // Gene - Dec, 13, 2026: clear NAP, selected PORT, and stale occupancy when LCP changes
      if (prev != null &&
          prev.trim().toLowerCase() != picked.name.trim().toLowerCase()) {
        rep.nap.value = null;
        rep.napPort.value = '';
        _availabilityEpoch++;
        if (mounted) {
          setState(() => _boxAvailability = null);
        }
      }
      _markDirtyAndSave();
    }
  }

  // Gene - Oct 12, 2026: Reordered hardware answering flow matching AppSheet:
  // 1. LCP Cabinet (Picker)
  // 2. NAP Box (Picker: requires LCP first; 8 or 16 NAPs)
  // 3. NAP Port (PortTileGrid: used ports disabled)
  // 4. Modem / ONT Serial Number (Text input + Barcode scanner)
  // 5. Approved ONT Model (Picker)
  Widget _buildHardwareSection(ReportSignals rep) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            /*
            Row(
              children: [
                Expanded(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _serialController,
                    builder: (context, serial, _) => StepHeader(
                      number: 2,
                      title: 'Hardware & port',
                      done: serial.text.trim().isNotEmpty,
                    ),
                  ),
                ),
              ],
            ),
            */
            // Gene - Oct 13, 2026: Set StepHeader number to 1 for Hardware & port matching AppSheet workflow.
            Row(
              children: [
                Expanded(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _serialController,
                    builder: (context, serial, _) => StepHeader(
                      number: 1,
                      title: 'Hardware & port',
                      done: serial.text.trim().isNotEmpty,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            if (_nearestNaps.isNotEmpty) ...[
              Container(
                key: const ValueKey('report_nearest_naps_bar'),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.fillOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.hairlineOf(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.near_me_rounded,
                          size: 20,
                          color: AppTheme.successInkOf(context),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'NEAREST LCP / NAP',
                          style: context.text.labelMedium!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                          ),
                        ),
                        if (_nearestNapsFromDeviceGps) ...[
                          const SizedBox(width: 8),
                          Text(
                            '· Using your GPS',
                            style: context.text.labelSmall!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final match in _nearestNaps)
                          ActionChip(
                            key: ValueKey(
                                'nearest_nap_suggestion_${match.nap.id}'),
                            avatar: Icon(
                              Icons.hub_rounded,
                              size: 20,
                              color: AppTheme.successInkOf(context),
                            ),
                            label: Text(
                              '${match.nap.lcpNap} · ${LocationService.instance.formatDistance(match.distanceMeters)}'
                              '${match.freePorts != null ? ' · ${match.freePorts} free' : ''}',
                              style: context.text.labelMedium,
                            ),
                            onPressed: () {
                              rep.lcp.value = match.nap.lcp;
                              rep.nap.value = match.nap.nap;
                              _markDirtyAndSave();
                              unawaited(
                                _refreshBoxPortAvailability(
                                  match.nap.lcp,
                                  match.nap.nap,
                                  resetIfInvalid: true,
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ] else if (rep.selectedJobOrder.value?.latLng == null &&
                LocationService.instance.lastKnownPosition == null) ...[
              Container(
                key: const ValueKey('report_locate_me_bar'),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.fillOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.hairlineOf(context)),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.near_me_rounded,
                      size: 20,
                      color: AppTheme.secondaryInkOf(context),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Find nearby LCP / NAP boxes using GPS',
                        style: context.text.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      key: const ValueKey('report_locate_me_button'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _locatingNearestNaps
                          ? null
                          : _locateMeAndRefreshNearestNaps,
                      icon: _locatingNearestNaps
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location_rounded, size: 20),
                      label: Text(
                        _locatingNearestNaps ? 'Locating…' : 'Locate me',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // 1. LCP Cabinet: Searchable sheet, required before NAP
            SignalBuilder(
              builder: (context) {
                final selectedLcp = rep.lcp.value;
                return PickerField(
                  key: const ValueKey('lcp_dropdown_field'),
                  label: 'LCP Cabinet',
                  value: selectedLcp,
                  placeholder: 'Select or filter LCP (e.g. LCP 01)...',
                  icon: Icons.account_tree_rounded,
                  onTap: () => _showLcpFilterDialog(context, rep, isDark),
                );
              },
            ),
            const SizedBox(height: 12),

            // 2. NAP Box: Searchable sheet, requires LCP selection first (8 or 16 NAPs)
            SignalBuilder(
              builder: (context) {
                final selectedNap = rep.nap.value;
                final lcpSelected =
                    rep.lcp.value != null && rep.lcp.value!.trim().isNotEmpty;
                return PickerField(
                  key: const ValueKey('nap_dropdown_field'),
                  label: 'NAP Box',
                  value: selectedNap,
                  placeholder: lcpSelected
                      ? 'Select or filter NAP (e.g. NAP 001)...'
                      : 'Select LCP Cabinet first...',
                  icon: Icons.hub_rounded,
                  onTap: () => _showNapFilterDialog(context, rep, isDark),
                );
              },
            ),
            const SizedBox(height: 14),

            // 3. NAP Port: 8 or 16 port grid with used ports disabled
            SignalBuilder(
              builder: (context) {
                final port = rep.napPort.value;
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'NAP PORT',
                            style: context.text.labelMedium!.copyWith(
                                color: AppTheme.secondaryInkOf(context)),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            port.isEmpty ? 'Not selected' : port,
                            style: context.text.bodyLarge!.copyWith(
                              fontWeight: FontWeight.w500,
                              color: port.isEmpty
                                  ? AppTheme.secondaryInkOf(context)
                                  : null,
                            ),
                          ),
                          // Gene - Dec, 13, 2026: reconcile box availability summary with ports claimed in local JO reports
                          if (_loadingPortAvailability)
                            Text(
                              'Checking port availability...',
                              style: context.text.bodySmall,
                            )
                          else if (_boxAvailability != null)
                            Builder(
                              builder: (context) {
                                final avail = _boxAvailability!;
                                final localUsed = _getUsedPorts(rep);
                                final effectiveDisabledCount =
                                    avail.ports.isEmpty
                                        ? avail.usedCount
                                        : avail.ports
                                            .where(
                                              (p) =>
                                                  p.disabled ||
                                                  localUsed.any(
                                                    (u) =>
                                                        PortAvailabilityService
                                                            .samePort(
                                                      u,
                                                      p.port,
                                                    ),
                                                  ),
                                            )
                                            .length;
                                final effectiveAvailable =
                                    (avail.portTotal - effectiveDisabledCount)
                                        .clamp(0, avail.portTotal);
                                final isFull = effectiveAvailable == 0;
                                return Text(
                                  isFull
                                      ? 'NAP Full (0 of ${avail.portTotal} ports available)'
                                      : '$effectiveAvailable of ${avail.portTotal} ports available',
                                  style: context.text.bodySmall!.copyWith(
                                    color: isFull
                                        ? AppTheme.dangerInkOf(context)
                                        : AppTheme.secondaryInkOf(context),
                                    fontWeight: isFull ? FontWeight.w600 : null,
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                    Semantics(
                      button: true,
                      expanded: _portsExpanded,
                      label: _portsExpanded
                          ? 'Close port tiles'
                          : 'Change NAP port',
                      child: TextButton.icon(
                        key: const ValueKey('nap_port_toggle'),
                        onPressed: () {
                          final opening = !_portsExpanded;
                          setState(() => _portsExpanded = opening);
                          if (opening) {
                            final lcp = rep.lcp.value?.trim() ?? '';
                            final nap = rep.nap.value?.trim() ?? '';
                            if (lcp.isNotEmpty && nap.isNotEmpty) {
                              unawaited(_portService.refreshUsedPorts());
                              unawaited(_loadNearestNaps());
                              unawaited(
                                _refreshBoxPortAvailability(
                                  lcp,
                                  nap,
                                  resetIfInvalid: false,
                                ),
                              );
                            }
                          }
                        },
                        icon: Icon(
                          _portsExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                        ),
                        label: Text(_portsExpanded ? 'Done' : 'Change'),
                      ),
                    ),
                  ],
                );
              },
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: _portsExpanded
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SignalBuilder(
                        builder: (context) {
                          /*
                          final names =
                              _availablePorts.map((p) => p.name).toList();
                          final usedPorts = _getUsedPorts(rep);
                          */
                          // Gene - Dec, 13, 2026: merge used_ports occupancy into PortTileGrid (no self-exclusion)
                          final avail = _boxAvailability;
                          final names =
                              (avail != null && avail.ports.isNotEmpty)
                                  ? [for (final p in avail.ports) p.port]
                                  : _availablePorts.map((p) => p.name).toList();
                          final usedPorts = <String>{
                            ..._getUsedPorts(rep),
                            if (avail != null) ...avail.disabledPortNames,
                          };
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              PortTileGrid(
                                ports: names,
                                selected: rep.napPort.value,
                                unavailable: usedPorts,
                                onSelected: (port) {
                                  rep.napPort.value = port;
                                  setState(() => _portsExpanded = false);
                                  _markDirtyAndSave();
                                },
                              ),
                              if (usedPorts.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Row(
                                    children: [
                                      // Gene - Oct 12, 2026: Updated icon to 20px and styled label using theme tokens without fontSize literal.
                                      Icon(Icons.info_outline_rounded,
                                          size: 20,
                                          color:
                                              AppTheme.secondaryInkOf(context)),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Occupied ports (${usedPorts.length}) are in use and disabled',
                                          style:
                                              context.text.bodySmall!.copyWith(
                                            color: AppTheme.secondaryInkOf(
                                                context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            const SizedBox(height: 14),

            // Gene - Oct 13, 2026: Added VLAN dropdown selection with default value 1000 as requested.
            SignalBuilder(
              builder: (context) {
                final currentVlan = rep.vlan.value;
                const vlanOptions = ['1000', '100', '200', '300', '400', '500'];
                final items = vlanOptions.contains(currentVlan)
                    ? vlanOptions
                    : [currentVlan, ...vlanOptions];

                /*
                return DropdownButtonFormField<String>(
                  key: const ValueKey('vlan_dropdown_field'),
                  value: currentVlan,
                  decoration: const InputDecoration(
                    labelText: 'VLAN',
                    prefixIcon: Icon(Icons.alt_route_rounded, size: 20),
                  ),
                  items: items
                      .map((v) => DropdownMenuItem(
                            value: v,
                            child: Text(v == '1000' ? '$v (Default)' : v),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      rep.vlan.value = val;
                      _markDirtyAndSave();
                    }
                  },
                );
                */
                /*
                // Gene - Oct 13, 2026: Set isExpanded: true on VLAN dropdown to prevent horizontal overflow on narrow phone screens.
                return DropdownButtonFormField<String>(
                  key: const ValueKey('vlan_dropdown_field'),
                  value: currentVlan,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'VLAN',
                    prefixIcon: Icon(Icons.alt_route_rounded, size: 20),
                  ),
                  items: items
                      .map((v) => DropdownMenuItem(
                            value: v,
                            child: Text(v == '1000' ? '$v (Default)' : v),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      rep.vlan.value = val;
                      _markDirtyAndSave();
                    }
                  },
                );
                */
                /*
                // Gene - Oct 13, 2026: Set isExpanded: true and initialValue on VLAN dropdown to prevent horizontal overflow and avoid deprecated value parameter.
                return DropdownButtonFormField<String>(
                  key: const ValueKey('vlan_dropdown_field'),
                  initialValue: currentVlan,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'VLAN',
                    prefixIcon: Icon(Icons.alt_route_rounded, size: 20),
                  ),
                  items: items
                      .map((v) => DropdownMenuItem(
                            value: v,
                            child: Text(v == '1000' ? '$v (Default)' : v),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      rep.vlan.value = val;
                      _markDirtyAndSave();
                    }
                  },
                );
                */
                // Gene - Nov, 23, 2026: Added Custom VLAN option (1-4094 numeric dialog) to VLAN dropdown.
                return KeyedSubtree(
                  key: ValueKey('vlan_reset_$_vlanResetNonce'),
                  child: DropdownButtonFormField<String>(
                    key: const ValueKey('vlan_dropdown_field'),
                    initialValue: currentVlan,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'VLAN',
                      prefixIcon: Icon(Icons.alt_route_rounded, size: 20),
                    ),
                    items: [
                      ...items.map((v) => DropdownMenuItem(
                            value: v,
                            child: Text(v == '1000' ? '$v (Default)' : v),
                          )),
                      const DropdownMenuItem(
                        value: '__custom__',
                        child: Text('Custom VLAN...'),
                      ),
                    ],
                    onChanged: (val) {
                      if (val == '__custom__') {
                        unawaited(_showCustomVlanDialog(context, rep));
                        return;
                      }
                      if (val != null) {
                        rep.vlan.value = val;
                        _markDirtyAndSave();
                      }
                    },
                  ),
                );
              },
            ),
            const SizedBox(height: 12),

            // Gene - Oct 13, 2026: Added Connection Type dropdown selector (default: Fiber, options: Fiber, Local, Antenna).
            SignalBuilder(
              builder: (context) {
                final currentType = rep.connectionType.value;
                const typeOptions = ['Fiber', 'Local', 'Antenna'];
                final items = typeOptions.contains(currentType)
                    ? typeOptions
                    : [currentType, ...typeOptions];

                return DropdownButtonFormField<String>(
                  key: const ValueKey('connection_type_dropdown_field'),
                  initialValue: currentType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Connection Type',
                    prefixIcon: Icon(Icons.cable_rounded, size: 20),
                  ),
                  items: items
                      .map((t) => DropdownMenuItem(
                            value: t,
                            child: Text(t == 'Fiber' ? '$t (Default)' : t),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      rep.connectionType.value = val;
                      _markDirtyAndSave();
                    }
                  },
                );
              },
            ),
            const SizedBox(height: 12),
            // Gene - Dec, 18, 2026: Usage Type selector (Regular Browsing, Business, Gaming, Streaming)
            SignalBuilder(
              builder: (context) {
                final currentUsage = rep.usageType.value?.trim();
                final hasCurrent =
                    currentUsage != null && currentUsage.isNotEmpty;
                final items = hasCurrent &&
                        !ReportSignals.usageTypeOptions.contains(currentUsage)
                    ? [currentUsage, ...ReportSignals.usageTypeOptions]
                    : ReportSignals.usageTypeOptions;

                return DropdownButtonFormField<String>(
                  key: const ValueKey('usage_type_dropdown_field'),
                  initialValue: hasCurrent ? currentUsage : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Usage Type',
                    hintText: 'Select usage type...',
                    prefixIcon: Icon(Icons.category_outlined, size: 20),
                  ),
                  items: items
                      .map((u) => DropdownMenuItem(
                            value: u,
                            child: Text(u),
                          ))
                      .toList(),
                  onChanged: (val) {
                    rep.usageType.value = val;
                    _markDirtyAndSave();
                  },
                );
              },
            ),
            const SizedBox(height: 12),

            // Gene - Oct 13, 2026: Added Visit By and Visit With dropdown selectors.
            SignalBuilder(
              builder: (context) {
                final currentVisitBy = rep.visitBy.value;
                final techOptions = ['None', ..._availableTechnicians];
                final items = techOptions.contains(currentVisitBy)
                    ? techOptions
                    : [currentVisitBy, ...techOptions];

                return DropdownButtonFormField<String>(
                  key: const ValueKey('visit_by_dropdown_field'),
                  initialValue: currentVisitBy,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Visit By',
                    prefixIcon: Icon(Icons.person_rounded, size: 20),
                  ),
                  items: items
                      .map((t) => DropdownMenuItem(
                            value: t,
                            child: Text(t == 'None' ? '$t (Default)' : t),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      rep.visitBy.value = val;
                      _markDirtyAndSave();
                    }
                  },
                );
              },
            ),
            const SizedBox(height: 12),

            SignalBuilder(
              builder: (context) {
                final currentVisitWith = rep.visitWith.value;
                final techOptions = ['None', ..._availableTechnicians];
                final items = techOptions.contains(currentVisitWith)
                    ? techOptions
                    : [currentVisitWith, ...techOptions];

                return DropdownButtonFormField<String>(
                  key: const ValueKey('visit_with_dropdown_field'),
                  initialValue: currentVisitWith,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Visit With',
                    prefixIcon: Icon(Icons.group_rounded, size: 20),
                  ),
                  items: items
                      .map((t) => DropdownMenuItem(
                            value: t,
                            child: Text(t == 'None' ? '$t (Default)' : t),
                          ))
                      .toList(),
                  /*
                  onChanged: (val) {
                    if (val != null) {
                      rep.visitWith.value = val;
                      _markDirtyAndSave();
                    }
                  },
                  */
                  // Gene - Nov, 23, 2026: Remember selected Visit With partner for same-day reports.
                  onChanged: (val) {
                    if (val != null) {
                      rep.visitWith.value = val;
                      unawaited(_persistVisitWithForToday(val));
                      _markDirtyAndSave();
                    }
                  },
                );
              },
            ),
            const SizedBox(height: 12),

            // 5. Modem / ONT Serial Number: text box with barcode scanner button
            TextFormField(
              controller: _serialController,
              style: const TextStyle(fontFamily: 'JetBrains Mono'),
              onChanged: (val) => widget.reportSignals.routerSerial.value = val,
              decoration: InputDecoration(
                labelText: 'Modem / ONT Serial Number (SN)',
                prefixIcon: const Icon(Icons.qr_code_rounded, size: 20),
                suffixIcon: IconButton(
                  key: const ValueKey('scan_router_serial_button'),
                  tooltip: 'Scan Serial Barcode',
                  icon: const Icon(
                    Icons.qr_code_scanner_rounded,
                    color: AppTheme.primary,
                    size: 22,
                  ),
                  onPressed: _handleScanRouterSerial,
                ),
                hintText: 'e.g. HWTC12345678 or ZTE8839001',
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) {
                  return 'Please enter modem/router serial number';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),

            // 5. Approved ONT Model: searchable picker sheet
            SignalBuilder(
              builder: (context) {
                final model = rep.routerModel.value;
                return PickerField(
                  key: const ValueKey('router_model_field'),
                  label: 'Approved ONT Model',
                  value: model,
                  placeholder: 'Select or filter model...',
                  icon: Icons.router_rounded,
                  onTap: () async {
                    final picked = await RouterModelPicker.show(
                      context,
                      routers: _availableRouters,
                      selected: model,
                    );
                    if (picked != null) {
                      rep.routerModel.value = picked;
                      _markDirtyAndSave();
                    }
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  // Gene - Oct 12, 2026: Enforce LCP selection before allowing NAP Box picker sheet.
  Future<void> _showNapFilterDialog(
      BuildContext context, ReportSignals rep, bool isDark) async {
    if (rep.lcp.value == null || rep.lcp.value!.trim().isEmpty) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.info_outline_rounded, color: Colors.white, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                    'Please select an LCP Cabinet first before choosing a NAP Box.'),
              ),
            ],
          ),
          backgroundColor: AppTheme.brandInkOf(context),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final selectedLcpRaw = rep.lcp.value!.trim();
    final lcpVars = PortAvailabilityService.labelVariants(
      selectedLcpRaw,
      'lcp',
    );
    final cabinetLocations = <LcpNapDto>[
      for (final loc in _cachedPlantLocations)
        if (PortAvailabilityService.matchesLabelVariants(
          [loc.lcp],
          lcpVars,
          'lcp',
        ))
          loc,
    ];

    final cabinetNapNames = <String>{
      for (final loc in cabinetLocations)
        if (loc.nap.trim().isNotEmpty) loc.nap.trim().toLowerCase(),
    };
    final cabinetFiltered = <NapDto>[
      for (final n in _availableNaps)
        if (cabinetNapNames.contains(n.name.trim().toLowerCase())) n,
    ];
    for (final loc in cabinetLocations) {
      final napName = loc.nap.trim();
      if (napName.isEmpty) continue;
      final alreadyIncluded = cabinetFiltered.any(
        (n) => n.name.trim().toLowerCase() == napName.toLowerCase(),
      );
      if (!alreadyIncluded) {
        cabinetFiltered.add(
          NapDto(
            id: loc.id,
            name: napName,
            description: loc.lcpNap,
          ),
        );
      }
    }

    final hasCabinetSubset = cabinetFiltered.isNotEmpty &&
        cabinetFiltered.length < _availableNaps.length;

    final picked = await SearchablePickerSheet.show<NapDto>(
      context,
      title: 'Select NAP Box',
      icon: Icons.hub_rounded,
      searchHint: 'Filter NAP list (e.g. 001, test)...',
      items: hasCabinetSubset ? cabinetFiltered : _availableNaps,
      allItems: hasCabinetSubset ? _availableNaps : null,
      showAllLabel: 'Show all NAPs',
      showFilteredLabel: 'Show $selectedLcpRaw NAPs only',
      titleOf: (n) => n.name,
      subtitleOf: (n) => n.description,
      matches: (n, q) =>
          n.name.toLowerCase().contains(q) ||
          n.description.toLowerCase().contains(q),
      isSelected: (n) => n.name == rep.nap.value,
      emptyMessage: (q) => 'No NAP matching "$q"',
    );
    if (picked != null) {
      rep.nap.value = picked.name;
      _markDirtyAndSave();
      // Gene - Dec, 13, 2026: refresh box occupancy and clear PORT if invalid or disabled in new NAP
      final selectedLcp = rep.lcp.value?.trim() ?? '';
      if (selectedLcp.isNotEmpty) {
        unawaited(_portService.refreshUsedPorts());
        unawaited(_loadNearestNaps());
        unawaited(
          _refreshBoxPortAvailability(
            selectedLcp,
            picked.name,
            resetIfInvalid: true,
          ),
        );
      }
    }
  }

  static IconData _iconFor(JobPhoto photo) => switch (photo) {
        JobPhoto.boxReading => Icons.speed_rounded,
        JobPhoto.routerReading => Icons.router_rounded,
        JobPhoto.setup => Icons.settings_input_antenna_rounded,
        JobPhoto.speedtest => Icons.network_check_rounded,
        JobPhoto.portLabel => Icons.label_rounded,
        JobPhoto.signedContract => Icons.description_rounded,
        JobPhoto.houseFront => Icons.house_rounded,
      };

  /// Step 4, collapsible. Closed: the remark text (or "No remarks") and an
  /// Add / Edit button. Open: the text box and a Done button.
/*
  Widget _buildRemarksSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _remarksController,
          builder: (context, value, _) {
            final text = value.text.trim();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: StepHeader(
                          number: 4, title: 'Remarks', hint: 'optional'),
                    ),
                    Semantics(
                      button: true,
                      expanded: _remarksExpanded,
                      label: _remarksExpanded
                          ? 'Close remarks'
                          : (text.isEmpty ? 'Add remarks' : 'Edit remarks'),
                      child: TextButton.icon(
                        key: const ValueKey('remarks_toggle'),
                        onPressed: () => setState(
                            () => _remarksExpanded = !_remarksExpanded),
                        icon: Icon(
                          _remarksExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                        ),
                        label: Text(_remarksExpanded
                            ? 'Done'
                            : (text.isEmpty ? 'Add' : 'Edit')),
                      ),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: _remarksExpanded
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: TextFormField(
                            controller: _remarksController,
                            maxLines: 4,
                            minLines: 3,
                            decoration: const InputDecoration(
                              hintText:
                                  'Enter fiber splice details, cable distance, speedtest results...',
                            ),
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            text.isEmpty ? 'No remarks' : text,
                            key: const ValueKey('remarks_preview'),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodyMedium!.copyWith(
                              color: text.isEmpty
                                  ? AppTheme.secondaryInkOf(context)
                                  : null,
                            ),
                          ),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
*/
  // Gene - Oct 12, 2026: Added quick-select status remarks chips matching AppSheet options.
  Widget _buildRemarksSection() {
/*
    const quickRemarks = [
      'Office',
      'Customer Not Around',
      'Customer Requested',
      'No Available Port',
      'High Attenuation / Low Signal',
      'Bad Weather',
      'No Materials',
      'Address Not Found',
      'Completed Normal',
    ];
*/
    // Gene - Oct 12, 2026: Updated quick status remarks chips to match 13 AppSheet Status Remarks Categories.
    const quickRemarks = [
      'No pole attachment',
      'No facility',
      'Passing private property',
      'Request by sub',
      'Pole issue',
      'For add nap',
      'No response',
      'House closed',
      'Over span',
      'Wrong address',
      'Duplicate',
      'Full nap',
      'Floating',
      'Office',
      'Completed Normal',
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _remarksController,
          builder: (context, value, _) {
            final text = value.text.trim();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                /*
                Row(
                  children: [
                    const Expanded(
                      child: StepHeader(
                          number: 4, title: 'Remarks', hint: 'optional'),
                    ),
                */
                /*
                // Gene - Oct 13, 2026: Set StepHeader to step 6 (Technician remarks & status) following AppSheet workflow.
                Row(
                  children: [
                    const Expanded(
                      child: StepHeader(
                          number: 6,
                          title: 'Technician remarks & status',
                          hint: 'optional'),
                    ),
                */
                // Gene - Oct 13, 2026: Set StepHeader to step 5 (Technician remarks & status) now that optical reading is removed.
                Row(
                  children: [
                    const Expanded(
                      child: StepHeader(
                          number: 5,
                          title: 'Technician remarks & status',
                          hint: 'optional'),
                    ),
                    Semantics(
                      button: true,
                      expanded: _remarksExpanded,
                      label: _remarksExpanded
                          ? 'Close remarks'
                          : (text.isEmpty ? 'Add remarks' : 'Edit remarks'),
                      child: TextButton.icon(
                        key: const ValueKey('remarks_toggle'),
                        onPressed: () => setState(
                            () => _remarksExpanded = !_remarksExpanded),
                        icon: Icon(
                          _remarksExpanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                        ),
                        label: Text(_remarksExpanded
                            ? 'Done'
                            : (text.isEmpty ? 'Add' : 'Edit')),
                      ),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: _remarksExpanded
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TextFormField(
                                controller: _remarksController,
                                maxLines: 4,
                                minLines: 3,
                                maxLength: 255,
                                decoration: const InputDecoration(
                                  hintText:
                                      'Enter fiber splice details, cable distance, speedtest results...',
                                ),
                              ),
                              const SizedBox(height: 10),
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(
                                  'QUICK STATUS REMARKS',
                                  style: context.text.labelSmall!.copyWith(
                                    color: AppTheme.secondaryInkOf(context),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final remark in quickRemarks)
                                    // Gene - Oct 12, 2026: Removed compact visual density and literal fontSize to obey field standard guidelines.
                                    ActionChip(
                                      key: ValueKey('quick_remark_$remark'),
                                      label: Text(remark,
                                          style: context.text.labelSmall),
                                      padding: EdgeInsets.zero,
                                      onPressed: () {
                                        final cur =
                                            _remarksController.text.trim();
                                        final updated = cur.isEmpty
                                            ? remark
                                            : (cur.contains(remark)
                                                ? cur
                                                : '$cur · $remark');
                                        _remarksController.text = updated;
                                        widget.reportSignals.remarks.value =
                                            updated;
                                      },
                                    ),
                                ],
                              ),
                            ],
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            text.isEmpty ? 'No remarks' : text,
                            key: const ValueKey('remarks_preview'),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodyMedium!.copyWith(
                              color: text.isEmpty
                                  ? AppTheme.secondaryInkOf(context)
                                  : null,
                            ),
                          ),
                        ),
                ),
                // Gene - Oct 13, 2026: Display technician attribution and final Done completion status matching AppSheet report footer.
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 12),
                Row(
                  children: [
                    /*
                    Icon(Icons.badge_outlined,
                        size: 16, color: AppTheme.secondaryInkOf(context)), // map furniture
                    */
                    // Gene - Oct 13, 2026: Set icon size to 20 to meet outdoor readability standard.
                    Icon(Icons.badge_outlined,
                        size: 20, color: AppTheme.secondaryInkOf(context)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.jobsSignals.technicianEmail.value
                                    ?.trim()
                                    .isNotEmpty ==
                                true
                            ? 'Tech: ${widget.jobsSignals.technicianEmail.value!.trim()}'
                            : 'Field Technician',
                        style: context.text.bodySmall!.copyWith(
                          color: AppTheme.secondaryInkOf(context),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppTheme.success.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          /*
                          const Icon(Icons.check_circle_rounded,
                              size: 14, color: AppTheme.success), // map furniture
                          */
                          // Gene - Oct 13, 2026: Set icon size to 20 to meet outdoor readability standard.
                          const Icon(Icons.check_circle_rounded,
                              size: 20, color: AppTheme.success),
                          const SizedBox(width: 4),
                          Text(
                            'Status: Done',
                            style: context.text.labelSmall!.copyWith(
                              fontWeight: FontWeight.w700,
                              color: AppTheme.successInkOf(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /*
  Widget _buildMaterialsSection(ReportSignals rep) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SignalBuilder(
          builder: (context) {
            final materials = rep.materialsUsed.value;
            final dropCable = materials['Drop Cable (m)'] ?? 0;
            final fastConnectors = materials['SC/APC Fast Connector'] ?? 0;
            final sClamps = materials['S-Clamp'] ?? 0;

            // Gene - Oct 13, 2026: Set StepHeader to step 2 for Materials Consumed On-Site now that optical reading is removed.
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: StepHeader(
                        number: 2,
                        title: 'Materials Consumed On-Site',
                        done: materials.values.any((qty) => qty > 0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                MaterialCounterRow(
                  name: 'Drop Cable',
                  unit: 'meters',
                  count: dropCable,
                  minusKey: const ValueKey('counter_minus_drop_cable'),
                  fieldKey: const ValueKey('counter_field_drop_cable'),
                  plusKey: const ValueKey('counter_plus_drop_cable'),
                  onChanged: (v) =>
                      rep.setMaterialQuantity('Drop Cable (m)', v),
                ),
                const Divider(height: 16),
                MaterialCounterRow(
                  name: 'SC/APC Fast Connectors',
                  unit: 'pcs',
                  count: fastConnectors,
                  minusKey: const ValueKey('counter_minus_fast_connectors'),
                  fieldKey: const ValueKey('counter_field_fast_connectors'),
                  plusKey: const ValueKey('counter_plus_fast_connectors'),
                  onChanged: (v) =>
                      rep.setMaterialQuantity('SC/APC Fast Connector', v),
                ),
                const Divider(height: 16),
                MaterialCounterRow(
                  name: 'S-Clamps',
                  unit: 'pcs',
                  count: sClamps,
                  minusKey: const ValueKey('counter_minus_s_clamps'),
                  fieldKey: const ValueKey('counter_field_s_clamps'),
                  plusKey: const ValueKey('counter_plus_s_clamps'),
                  onChanged: (v) => rep.setMaterialQuantity('S-Clamp', v),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
  */

  // Gene - Oct 24, 2026: Commented out kAvailableMaterials as materials are now loaded from CatalogService.getMaterials() using the Inventory API.
  /*
  // Gene - Oct 13, 2026: Hardcoded available materials list copied from AppSheet web dropdown.
  static const List<String> kAvailableMaterials = [
    'APC-SC TO APC-SC (GREEN)',
    'APC-SC TO UPC-SC (GREEN TO BLUE)',
    'BROTHER CASSETTE TAPE',
    'BROTHER LABEL PRINTER',
    'Drop Cable (m)',
    'F-CLAMP',
    'FIBER OPTIC TROLLY',
    'FLAT CABLE CLIP',
    'HOUSE BRACKET',
    'IOO BOX',
    'MID SPAN',
    'OPTI-S',
    'OPTICAL POWER METER',
    'S-Clamp',
    'SC CONNECTOR',
    'SC/APC Fast Connector',
    'SCREW AND TOX',
    'SENKO SC CONNECTOR',
    'ZTE HG260',
  ];
  */

  static String _unitForMaterial(String material) {
    final lower = material.toLowerCase();
    if (lower.contains('cable') || lower.contains('(m)')) {
      return 'meters';
    } else if (lower.contains('tape')) {
      return 'rolls';
    } else if (lower.contains('printer') ||
        lower.contains('meter') ||
        lower.contains('trolly')) {
      return 'units';
    } else if (lower.contains('screw') ||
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

  /*
  Future<void> _showMaterialPickerDialog(
      BuildContext context, bool isDark) async {
    final picked = await SearchablePickerSheet.show<String>(
      context,
      title: 'Select Material',
      icon: Icons.inventory_2_outlined,
      searchHint: 'Filter material list (e.g. F-Clamp, Cable)...',
      items: kAvailableMaterials,
      titleOf: (m) => m,
      subtitleOf: (m) => 'Unit: ${_unitForMaterial(m)}',
      matches: (m, q) => m.toLowerCase().contains(q),
      isSelected: (m) => m == _selectedMaterialToAdd,
      emptyMessage: (q) => 'No material matching "$q"',
    );
  */
  // Gene - Oct 24, 2026: Use dynamic _availableMaterials loaded from Inventory API instead of hardcoded list.
  // Gene - Dec, 17, 2026: Use v16 SKU picker with FTTH/OSP scope & live van balances when inv_items is populated.
  Future<void> _showMaterialPickerDialog(
      BuildContext context, bool isDark) async {
    if (_invConsumableItems.isNotEmpty) {
      final selectedSku = _selectedMaterialToAdd == null
          ? null
          : _selectedSkusByLabel[_selectedMaterialToAdd!];
      final pickedSku = await showSkuMaterialPickerSheet(
        context,
        items: _invConsumableItems,
        teamStockByItemId: _teamStockByItemId,
        categories: _invCategories,
        selectedItemId: selectedSku?.id,
      );
      if (pickedSku != null && mounted) {
        final label = pickedSku.shortDisplayName;
        setState(() {
          _selectedSkusByLabel[label] = pickedSku;
          _selectedMaterialToAdd = label;
        });
      }
      return;
    }

    final picked = await SearchablePickerSheet.show<String>(
      context,
      title: 'Select Material',
      icon: Icons.inventory_2_outlined,
      searchHint: 'Filter material list (e.g. F-Clamp, Cable)...',
      items: _availableMaterials,
      titleOf: (m) => m,
      subtitleOf: (m) => 'Unit: ${_unitForMaterial(m)}',
      matches: (m, q) => m.toLowerCase().contains(q),
      isSelected: (m) => m == _selectedMaterialToAdd,
      emptyMessage: (q) => 'No material matching "$q"',
    );
    if (picked != null) {
      setState(() {
        _selectedMaterialToAdd = picked;
      });
    }
  }

  /*
  void _handleAddMaterial(ReportSignals rep) {
    if (_selectedMaterialToAdd == null ||
        _selectedMaterialToAdd!.trim().isEmpty) {
      return;
    }
    final mat = _selectedMaterialToAdd!.trim();
    final qtyToAdd = int.tryParse(_materialAddQtyController.text) ?? 1;
    final validQty = qtyToAdd > 0 ? qtyToAdd : 1;
    final currentQty = rep.materialsUsed.value[mat] ?? 0;
    rep.setMaterialQuantity(mat, currentQty + validQty);
    setState(() {
      _selectedMaterialToAdd = null;
      _materialAddQtyController.text = '1';
    });
  }
  */
  // Gene - Oct 13, 2026: Material item defaults to 1 when added; if already added, adds 1 more. Qty adjustments are done via fast +/- in the added list below.
  void _handleAddMaterial(ReportSignals rep) {
    if (_selectedMaterialToAdd == null ||
        _selectedMaterialToAdd!.trim().isEmpty) {
      return;
    }
    final mat = _selectedMaterialToAdd!.trim();
    final currentQty = rep.materialsUsed.value[mat] ?? 0;
    rep.setMaterialQuantity(mat, currentQty > 0 ? currentQty + 1 : 1);
    setState(() {
      _selectedMaterialToAdd = null;
    });
    _markDirtyAndSave();
  }

  // Gene - Nov, 23, 2026: Custom numeric VLAN dialog (validates 1..4094), catalog material resolver, Standard FTTH Kit preset, and quick-add chips.
  Future<void> _showCustomVlanDialog(
      BuildContext context, ReportSignals rep) async {
    final initialText = const ['1000', '100', '200', '300', '400', '500']
            .contains(rep.vlan.value)
        ? ''
        : rep.vlan.value;
    final entered = await showAdaptiveDialog<String>(
      context: context,
      builder: (_) => _CustomVlanDialog(initialText: initialText),
    );
    if (!mounted) return;
    if (entered != null) {
      rep.vlan.value = entered;
      setState(() => _vlanResetNonce++);
      _markDirtyAndSave();
    } else {
      setState(() => _vlanResetNonce++);
    }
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

  Future<void> _applyStandardFtthKit(ReportSignals rep) async {
    final repo = _safeInventoryRepo();
    if (repo != null && _invConsumableItems.isNotEmpty) {
      try {
        final kitItems = await repo.getKitItems('FTTH_STD_INSTALL');
        if (!mounted) return;
        if (kitItems.isNotEmpty) {
          for (final ki in kitItems) {
            final item = ki.item;
            if (item == null) continue;
            final label = item.shortDisplayName;
            _selectedSkusByLabel[label] = item;
            final qty = ki.defaultQuantity.round().clamp(1, 99999);
            final current = rep.materialsUsed.value[label] ?? 0;
            if (current <= 0) {
              rep.setMaterialQuantity(label, qty);
            }
          }
          _markDirtyAndSave();
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Standard FTTH kit applied'),
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 2),
            ),
          );
          return;
        }
      } catch (_) {}
    }

    const presets = [
      (name: 'Drop Cable (m)', aliases: ['drop cable'], qty: 50),
      (
        name: 'SC/APC Fast Connector',
        aliases: ['fast connector', 'sc connector'],
        qty: 2
      ),
      (name: 'S-Clamp', aliases: ['s-clamp', 'clamp'], qty: 2),
      (
        name: 'Patch Cord',
        aliases: ['apc-sc to apc-sc (green)', 'patch cord'],
        qty: 1
      ),
    ];
    for (final item in presets) {
      final resolved = _resolveCatalogMaterialName(item.name, item.aliases);
      final current = rep.materialsUsed.value[resolved] ?? 0;
      if (current <= 0) {
        rep.setMaterialQuantity(resolved, item.qty);
      }
    }
    _markDirtyAndSave();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Standard FTTH kit applied'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _quickAddMaterial(
      ReportSignals rep, String preferred, List<String> aliases) {
    final resolved = _resolveCatalogMaterialName(preferred, aliases);
    final currentQty = rep.materialsUsed.value[resolved] ?? 0;
    rep.setMaterialQuantity(resolved, currentQty > 0 ? currentQty + 1 : 1);
    _markDirtyAndSave();
  }

  // Gene - Oct 13, 2026: Dynamic materials consumed section: dropdown selector with search, Add button with custom quantity, and dynamic list of added items with counters and remove buttons.
  Widget _buildMaterialsSection(ReportSignals rep) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const quickMaterials = [
      (label: 'Drop Cable (m)', aliases: ['drop cable']),
      (
        label: 'SC/APC Fast Connector',
        aliases: ['fast connector', 'sc connector']
      ),
      (label: 'S-Clamp', aliases: ['s-clamp', 'clamp']),
      (
        label: 'Patch Cord',
        aliases: ['apc-sc to apc-sc (green)', 'patch cord']
      ),
      (label: 'Fiber Wall Plate', aliases: ['fiber wall plate', 'ioo box']),
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SignalBuilder(
          builder: (context) {
            final materials = rep.materialsUsed.value;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: StepHeader(
                        number: 2,
                        title: 'Materials Consumed On-Site',
                        done: materials.values.any((qty) => qty > 0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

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
                                  size: 20,
                                  color: AppTheme.brandInkOf(context)),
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
                                    size: 20,
                                    color: AppTheme.brandInkOf(context)),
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
                                for (final e in staged.materials.entries) {
                                  final resolved = _resolveCatalogMaterialName(
                                    e.key,
                                    aliasMap[e.key] ?? const [],
                                  );
                                  final existing =
                                      rep.materialsUsed.value[resolved] ?? 0;
                                  rep.setMaterialQuantity(
                                    resolved,
                                    existing + e.value,
                                  );
                                }
                                BomHandoffService.instance.clear();
                                _markDirtyAndSave();
                              },
                              icon:
                                  const Icon(Icons.download_rounded, size: 20),
                              label: const Text('Import'),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),

                // Gene - Nov, 23, 2026: Added 1-tap Standard FTTH Kit button and quick-add material chips.
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    key: const ValueKey('apply_standard_kit_button'),
                    onPressed: () => _applyStandardFtthKit(rep),
                    icon: const Icon(Icons.bolt_rounded, size: 20),
                    label: const Text('Apply Standard FTTH Kit'),
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: quickMaterials
                      .map(
                        (item) => ActionChip(
                          key: ValueKey(
                              'quick_add_material_${_materialKeySlug(item.label)}'),
                          label: Text('+ ${item.label}'),
                          onPressed: () =>
                              _quickAddMaterial(rep, item.label, item.aliases),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),

                // Dynamic Material Selector: Dropdown with search
                PickerField(
                  key: const ValueKey('material_select_field'),
                  label: 'Select Material',
                  value: _selectedMaterialToAdd,
                  placeholder: 'Search or select material to add...',
                  icon: Icons.inventory_2_outlined,
                  onTap: () => _showMaterialPickerDialog(context, isDark),
                ),
                const SizedBox(height: 10),

                /*
                // Quantity and Add Material button row
                Row(
                  children: [
                    SizedBox(
                      width: 90,
                      child: TextFormField(
                        key: const ValueKey('material_add_qty_field'),
                        controller: _materialAddQtyController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontWeight: FontWeight.w700,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Qty',
                          isDense: true,
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: FilledButton.icon(
                          key: const ValueKey('add_material_button'),
                          onPressed: (_selectedMaterialToAdd == null ||
                                  _selectedMaterialToAdd!.trim().isEmpty)
                              ? null
                              : () => _handleAddMaterial(rep),
                          icon: const Icon(Icons.add_rounded, size: 20),
                          label: const Text('Add Material'),
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                */
                // Gene - Oct 13, 2026: Removed qty text field in adding row; full-width Add Material button adds item with default qty = 1.
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    key: const ValueKey('add_material_button'),
                    onPressed: (_selectedMaterialToAdd == null ||
                            _selectedMaterialToAdd!.trim().isEmpty)
                        ? null
                        : () => _handleAddMaterial(rep),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: const Text('Add Material'),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),
                const Divider(height: 1),
                const SizedBox(height: 12),

                // Dynamic Added Materials list at the bottom
                if (materials.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        vertical: 18, horizontal: 16),
                    decoration: BoxDecoration(
                      color: AppTheme.fillOf(context),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color:
                            isDark ? AppTheme.borderDark : AppTheme.borderLight,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        'No materials added yet.\nSelect a material above and tap "Add Material".',
                        textAlign: TextAlign.center,
                        style: context.text.bodySmall!.copyWith(
                          color: AppTheme.secondaryInkOf(context),
                        ),
                      ),
                    ),
                  )
                else
                  ...materials.entries.map((entry) {
                    final slug = _materialKeySlug(entry.key);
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
                      key: ValueKey('material_item_$slug'),
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: MaterialCounterRow(
                              key: ValueKey('material_counter_$slug'),
                              name: entry.key,
                              unit: sku?.consumeUnit ??
                                  _unitForMaterial(entry.key),
                              count: entry.value,
                              vanStockBadge: badge.text,
                              vanStockColor: badge.color,
                              minusKey: ValueKey('counter_minus_$slug'),
                              fieldKey: ValueKey('counter_field_$slug'),
                              plusKey: ValueKey('counter_plus_$slug'),
                              onChanged: (qty) {
                                rep.setMaterialQuantity(entry.key, qty);
                                _markDirtyAndSave();
                              },
                            ),
                          ),
                          IconButton(
                            key: ValueKey('remove_material_$slug'),
                            icon: const Icon(Icons.close_rounded, size: 20),
                            color: AppTheme.secondaryInkOf(context),
                            tooltip: 'Remove ${entry.key}',
                            onPressed: () {
                              rep.setMaterialQuantity(entry.key, 0);
                              _markDirtyAndSave();
                            },
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildPhotoProofSection(ReportSignals rep) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            /*
            Row(
              children: [
                Expanded(
                  child: SignalBuilder(
                    builder: (context) => StepHeader(
                      number: 3,
                      title: 'Photo proofs',
                      done: rep.attachedPhotoCount.value ==
                          JobPhoto.values.length,
                    ),
                  ),
                ),
            */
            /*
            // Gene - Oct 13, 2026: Set StepHeader number to 4 for Photo proofs following Materials in AppSheet workflow.
            Row(
              children: [
                Expanded(
                  child: SignalBuilder(
                    builder: (context) => StepHeader(
                      number: 4,
                      title: 'Photo proofs',
                      done: rep.attachedPhotoCount.value ==
                          JobPhoto.values.length,
                    ),
                  ),
                ),
            */
            // Gene - Oct 13, 2026: Set StepHeader to step 3 for Photo proofs now that optical reading is removed.
            Row(
              children: [
                Expanded(
                  child: SignalBuilder(
                    builder: (context) => StepHeader(
                      number: 3,
                      title: 'Photo proofs',
                      /*
                      done: rep.attachedPhotoCount.value ==
                          JobPhoto.values.length,
                      */
                      /*
                      // Gene - Oct 13, 2026: Done when all 4 report photos are attached.
                      done: rep.attachedPhotoCount.value ==
                          JobPhoto.reportPhotos.length,
                      */
                      // Gene - Dec, 15, 2026: mark step done when all required JO photos are attached
                      done: JobPhoto.requiredReportPhotos.every(
                        (p) => rep.photoFor(p)?.trim().isNotEmpty == true,
                      ),
                    ),
                  ),
                ),
                SignalBuilder(
                  builder: (context) {
                    final job = rep.selectedJobOrder.value;
                    /*
                    final count = JobPhoto.values
                        .where((p) => rep.photoFor(p)?.isNotEmpty == true)
                        .length;
                    final label = '$count / ${JobPhoto.values.length}';
                    */
                    // Gene - Oct 13, 2026: Count only the 4 required report photo proofs.
                    final count = JobPhoto.reportPhotos
                        .where((p) => rep.photoFor(p)?.isNotEmpty == true)
                        .length;
                    final label = '$count / ${JobPhoto.reportPhotos.length}';
                    return Text(
                      job == null ? '' : label,
                      style: context.text.bodySmall!.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Photos are compressed on the phone and saved with the job order.',
              style: context.text.labelSmall,
            ),
            const SizedBox(height: 12),
            SignalBuilder(
              builder: (context) {
                // Read so the grid rebuilds when any photo changes.
                rep.photos.value;
                rep.selectedJobOrder.value;
                /*
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.98,
                  ),
                  itemCount: JobPhoto.values.length,
                  itemBuilder: (context, index) {
                    final photo = JobPhoto.values[index];
                    return PhotoCaptureTile(
                      key: ValueKey(photo),
                      label: photo.label,
                      hint: photo.hint,
                      icon: _iconFor(photo),
                      value: rep.photoFor(photo),
                      pick: _pick,
                      onChanged: (v) => rep.setPhoto(photo, v),
                    );
                  },
                );
                */
                // Gene - Oct 13, 2026: Render only the 4 required report photo proofs (Signed Contract, Set Up, Box Reading, Router Reading).
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    /*
                    childAspectRatio: 0.98,
                    */
                    // Gene - Nov, 30, 2026: Adjust PhotoCaptureTile aspect ratio at >=1.2x text scale to prevent 2.8px bottom RenderFlex overflow matching ServiceOrderDetailScreen.
                    childAspectRatio:
                        (MediaQuery.textScalerOf(context).scale(16) / 16) > 1.2
                            ? 0.72
                            : 0.98,
                  ),
                  itemCount: JobPhoto.reportPhotos.length,
                  itemBuilder: (context, index) {
                    final photo = JobPhoto.reportPhotos[index];
                    return PhotoCaptureTile(
                      key: ValueKey(photo),
                      label: photo.label,
                      hint: photo.hint,
                      icon: _iconFor(photo),
                      value: rep.photoFor(photo),
                      pick: _pick,
                      onChanged: (v) {
                        rep.setPhoto(photo, v);
                        _markDirtyAndSave();
                      },
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomerSignOffSection(ReportSignals rep) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? AppTheme.textSecondaryDark : AppTheme.textMuted;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: ListenableBuilder(
                    listenable: _signatureController,
                    builder: (context, _) => SignalBuilder(
                      /*
                      builder: (context) => StepHeader(
                        number: 5,
                        title: 'Customer sign-off',
                        done: rep.hasSignature.value ||
                            !_signatureController.isEmpty,
                      ),
                      */
                      // Gene - Oct 13, 2026: Set StepHeader to step 4 for Customer sign-off now that optical reading is removed.
                      builder: (context) => StepHeader(
                        number: 4,
                        title: 'Customer sign-off',
                        done: rep.hasSignature.value ||
                            !_signatureController.isEmpty,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Subscriber acknowledges proper optical installation and functional internet connectivity.',
              style: context.text.bodySmall,
            ),
            const SizedBox(height: 12),
            /*
            SignalBuilder(
              builder: (context) {
                final existing = rep.signature.value;
                final existingBytes =
                    PhotoStorageService.instance.resolveBytes(existing) ??
                        DataUrl.decode(existing);
                final padHasInk = !_signatureController.isEmpty;

                // A signature already on the job is shown as-is until the
                // technician chooses to capture a new one.
                if (existingBytes != null && !padHasInk) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: 140,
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
                      Row(
                        children: [
                          const Icon(Icons.verified_rounded,
                              size: 20, color: AppTheme.success),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Signature captured',
                              style: context.text.labelMedium!.copyWith(
                                fontWeight: FontWeight.w700,
                                color: AppTheme.successInkOf(context),
                              ),
                            ),
                          ),
                          // Gene - Oct 13, 2026: Sign again resets signature and unlocks pad into active signing mode.
                          TextButton.icon(
                            onPressed: () {
                              rep.setSignature(null);
                              _signatureController.clear();
                              setState(() => _isSignaturePadActive = true);
                              _markDirtyAndSave();
                            },
                            icon: const Icon(Icons.refresh_rounded, size: 20),
                            label: const Text('Sign again'),
                          ),
                        ],
                      ),
                      // Gene - Oct 13, 2026: Display subscriber name matching AppSheet signature block footer for existing signature.
                      if (rep.selectedJobOrder.value != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Signed by: ${rep.selectedJobOrder.value!.customerName}',
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  );
                }

                // Gene - Oct 13, 2026: Display scroll-safe locked signature card by default to prevent accidental scratch strokes during list scroll.
                if (!_isSignaturePadActive && !padHasInk) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: 160,
                        decoration: BoxDecoration(
                          color: isDark ? AppTheme.darkInput : AppTheme.fillLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark
                                ? AppTheme.borderDark
                                : AppTheme.borderLight,
                            width: 1.5,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: const ValueKey('unlock_signature_pad_button'),
                            onTap: () =>
                                setState(() => _isSignaturePadActive = true),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primary
                                          .withValues(alpha: 0.1),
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
                                      Icon(
                                        Icons.lock_outline_rounded,
                                        size: 20,
                                        color:
                                            AppTheme.secondaryInkOf(context),
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          'Locked to prevent scroll marks',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.text.bodySmall!.copyWith(
                                            color: AppTheme.secondaryInkOf(
                                                context),
                                          ),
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
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.tonalIcon(
                            key: const ValueKey('activate_signature_button'),
                            onPressed: () =>
                                setState(() => _isSignaturePadActive = true),
                            icon: const Icon(Icons.edit_rounded, size: 20),
                            label: const Text('Unlock to sign'),
                          ),
                          TextButton.icon(
                            key: const ValueKey('open_signature_dialog_button'),
                            onPressed: () => _openSignatureDialog(rep),
                            icon: const Icon(Icons.open_in_full_rounded,
                                size: 20),
                            label: const Text('Sign in dialog'),
                          ),
                        ],
                      ),
                      if (rep.selectedJobOrder.value != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Signed by: ${rep.selectedJobOrder.value!.customerName}',
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  );
                }

                // Gene - Oct 13, 2026: Active signature drawing mode with active outline, clear, done lock, and full dialog options.
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.primary,
                          width: 1.5,
                        ),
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
                                      'lock_signature_pad_button'),
                                  // Gene - Oct 13, 2026: Removed custom compact style to satisfy tap target accessibility standards (min 48dp).
                                  onPressed: () {
                                    _onStrokeEnd();
                                    setState(
                                        () => _isSignaturePadActive = false);
                                  },
                                  icon: const Icon(Icons.check_rounded,
                                      size: 20),
                                  label: const Text('Done'),
                                ),
                              ],
                            ),
                          ),
                          SignaturePad(
                            controller: _signatureController,
                            onStrokeEnd: _onStrokeEnd,
                            enabled: true,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          padHasInk
                              ? Icons.check_circle_rounded
                              : Icons.touch_app_rounded,
                          size: 20,
                          color: padHasInk ? AppTheme.success : muted,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            padHasInk
                                ? 'Signature captured'
                                : 'Ask subscriber to sign above',
                            style: context.text.labelMedium!.copyWith(
                              color: padHasInk
                                  ? AppTheme.successInkOf(context)
                                  : AppTheme.secondaryInkOf(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: padHasInk
                              ? () {
                                  _signatureController.clear();
                                  rep.setSignature(null);
                                }
                              : null,
                          icon: const Icon(Icons.backspace_outlined, size: 20),
                          label: const Text('Clear'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonalIcon(
                          onPressed: () {
                            _onStrokeEnd();
                            setState(() => _isSignaturePadActive = false);
                          },
                          icon: const Icon(Icons.lock_rounded, size: 20),
                          label: const Text('Done'),
                        ),
                      ],
                    ),
                    // Gene - Oct 13, 2026: Display subscriber name matching AppSheet signature block footer.
                    if (rep.selectedJobOrder.value != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Signed by: ${rep.selectedJobOrder.value!.customerName}',
                        style: context.text.bodySmall!.copyWith(
                          color: AppTheme.secondaryInkOf(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
            */
            // Gene - Oct 13, 2026: Replaced signature dialog and multi-branch drawing view with a robust locking signature pad:
            // Starts locked to prevent accidental scratch gestures while scrolling.
            // Technician taps "Unlock to sign" to sign. Tapping "Done" / "Save" immediately locks and captures the signature.
            // When locked, static signature is shown and can be unlocked to sign again.
            SignalBuilder(
              builder: (context) {
                final existing = rep.signature.value;
                final existingBytes =
                    PhotoStorageService.instance.resolveBytes(existing) ??
                        DataUrl.decode(existing);

                // State 1: Locked with an existing or saved signature
                if (!_isSignaturePadActive && existingBytes != null) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: 140,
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
                      /*
                      Row(
                        children: [
                          const Icon(Icons.verified_rounded,
                              size: 20, color: AppTheme.success),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Signature saved · Locked',
                              style: context.text.labelMedium!.copyWith(
                                fontWeight: FontWeight.w700,
                                color: AppTheme.successInkOf(context),
                              ),
                            ),
                          ),
                          FilledButton.tonalIcon(
                            key: const ValueKey('unlock_signature_pad_button'),
                            onPressed: () {
                              rep.setSignature(null);
                              _signatureController.clear();
                              setState(() => _isSignaturePadActive = true);
                              _markDirtyAndSave();
                            },
                            icon: const Icon(Icons.lock_open_rounded, size: 20),
                            label: const Text('Unlock to sign'),
                          ),
                        ],
                      ),
                      */
                      // Gene - Dec, 13, 2026: wrap locked signature status row so 360px phones do not overflow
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
                          FilledButton.tonalIcon(
                            key: const ValueKey('unlock_signature_pad_button'),
                            onPressed: () {
                              rep.setSignature(null);
                              _signatureController.clear();
                              setState(() => _isSignaturePadActive = true);
                              _markDirtyAndSave();
                            },
                            icon: const Icon(Icons.lock_open_rounded, size: 20),
                            label: const Text('Unlock to sign'),
                          ),
                        ],
                      ),
                      if (rep.selectedJobOrder.value != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Signed by: ${rep.selectedJobOrder.value!.customerName}',
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  );
                }

                // State 2: Locked without a signature (scroll-safe placeholder)
                if (!_isSignaturePadActive) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: 160,
                        decoration: BoxDecoration(
                          color:
                              isDark ? AppTheme.darkInput : AppTheme.fillLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark
                                ? AppTheme.borderDark
                                : AppTheme.borderLight,
                            width: 1.5,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: const ValueKey('unlock_signature_pad_button'),
                            onTap: () =>
                                setState(() => _isSignaturePadActive = true),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primary
                                          .withValues(alpha: 0.1),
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
                                      Icon(
                                        Icons.lock_outline_rounded,
                                        size: 20,
                                        color: AppTheme.secondaryInkOf(context),
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          'Locked to prevent scroll marks',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style:
                                              context.text.bodySmall!.copyWith(
                                            color: AppTheme.secondaryInkOf(
                                                context),
                                          ),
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
                      /*
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          FilledButton.tonalIcon(
                            key: const ValueKey('activate_signature_button'),
                            onPressed: () =>
                                setState(() => _isSignaturePadActive = true),
                            icon: const Icon(Icons.lock_open_rounded, size: 20),
                            label: const Text('Unlock to sign'),
                          ),
                        ],
                      ),
                      */
                      // Gene - Nov, 30, 2026: Wrap activate signature button in Flexible with ellipsis to avoid 70px right overflow at 1.5x text scale on compact phones.
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Flexible(
                            child: FilledButton.tonalIcon(
                              key: const ValueKey('activate_signature_button'),
                              onPressed: () =>
                                  setState(() => _isSignaturePadActive = true),
                              icon:
                                  const Icon(Icons.lock_open_rounded, size: 20),
                              label: const Text(
                                'Unlock to sign',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (rep.selectedJobOrder.value != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Signed by: ${rep.selectedJobOrder.value!.customerName}',
                          style: context.text.bodySmall!.copyWith(
                            color: AppTheme.secondaryInkOf(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  );
                }

                // State 3: Active signature drawing mode
                return ListenableBuilder(
                  listenable: _signatureController,
                  builder: (context, _) {
                    final padHasInk = !_signatureController.isEmpty;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppTheme.primary,
                              width: 1.5,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color:
                                      AppTheme.primary.withValues(alpha: 0.1),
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
                                        style:
                                            context.text.labelSmall!.copyWith(
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.primary,
                                        ),
                                      ),
                                    ),
                                    TextButton.icon(
                                      key: const ValueKey(
                                          'lock_signature_pad_button'),
                                      onPressed: () =>
                                          _saveAndLockSignature(rep),
                                      icon: const Icon(Icons.check_rounded,
                                          size: 20),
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
                          children: [
                            Icon(
                              padHasInk
                                  ? Icons.check_circle_rounded
                                  : Icons.touch_app_rounded,
                              size: 20,
                              color: padHasInk ? AppTheme.success : muted,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                padHasInk
                                    ? 'Signature drawn · Tap Done to lock'
                                    : 'Ask subscriber to sign above',
                                style: context.text.labelMedium!.copyWith(
                                  color: padHasInk
                                      ? AppTheme.successInkOf(context)
                                      : AppTheme.secondaryInkOf(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton.icon(
                              key: const ValueKey('clear_signature_button'),
                              onPressed: padHasInk
                                  ? () {
                                      _signatureController.clear();
                                      rep.setSignature(null);
                                      _markDirtyAndSave();
                                    }
                                  : null,
                              icon: const Icon(Icons.backspace_outlined,
                                  size: 20),
                              label: const Text('Clear'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              key: const ValueKey('save_signature_pad_button'),
                              onPressed: () => _saveAndLockSignature(rep),
                              icon: const Icon(Icons.lock_rounded, size: 20),
                              label: const Text('Done'),
                            ),
                          ],
                        ),
                        if (rep.selectedJobOrder.value != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Signed by: ${rep.selectedJobOrder.value!.customerName}',
                            style: context.text.bodySmall!.copyWith(
                              color: AppTheme.secondaryInkOf(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

// Gene - Nov, 23, 2026: Stateful dialog wrapper so TextEditingController is disposed only after exit animation finishes.
class _CustomVlanDialog extends StatefulWidget {
  final String initialText;

  const _CustomVlanDialog({required this.initialText});

  @override
  State<_CustomVlanDialog> createState() => _CustomVlanDialogState();
}

class _CustomVlanDialogState extends State<_CustomVlanDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog.adaptive(
      title: const Text('Custom VLAN'),
      content: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextField(
          key: const ValueKey('custom_vlan_input'),
          controller: _controller,
          keyboardType: TextInputType.number,
          autofocus: true,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'VLAN ID (1–4094)',
            hintText: 'e.g. 1250',
            errorText: _errorText,
          ),
        ),
      ),
      actions: [
        adaptiveDialogAction(
          context,
          label: 'Cancel',
          onPressed: () => Navigator.of(context).pop(),
        ),
        adaptiveDialogAction(
          context,
          label: 'Apply',
          isDefault: true,
          onPressed: () {
            final raw = _controller.text.trim();
            final parsed = int.tryParse(raw);
            if (parsed == null || parsed < 1 || parsed > 4094) {
              setState(() {
                _errorText = 'Enter a VLAN ID between 1 and 4094';
              });
              return;
            }
            Navigator.of(context).pop(parsed.toString());
          },
        ),
      ],
    );
  }
}
