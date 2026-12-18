import 'package:signals_flutter/signals_flutter.dart';
/*
import '../../../core/utils/data_url.dart';
*/
// Gene - Nov, 30, 2026: Use PhotoStorageService.isCapturedImage so offloaded local photo/signature paths and data URLs count accurately while server-only relative paths are ignored.
import '../../../core/services/photo_storage_service.dart';
import '../../jobs/models/job_order_model.dart';
import '../../jobs/repositories/job_repository.dart';

/// Reactive form state for On-Site Completion Reports.
class ReportSignals {
  final selectedJobOrder = signal<JobOrderDto?>(null);
  final opticalPower = signal<double>(-19.5);
  // Gene - Dec, 2, 2026: track whether an optical power reading came from the job or user input
  final opticalPowerRecorded = signal<bool>(false);
  // Gene - Dec, 18, 2026: canonical Usage Type options matching Admin Portal
  static const List<String> usageTypeOptions = [
    'Regular Browsing',
    'Business',
    'Gaming',
    'Streaming',
  ];

  final routerSerial = signal<String>('');
  // Gene - Dec, 18, 2026: start with blank ONT model so field tech selects actual modem model
  final routerModel = signal<String>('');
  // Gene - Dec, 18, 2026: start with blank NAP Port and LCP Cabinet so field tech selects actual values
  final napPort = signal<String>('');
  final nap = signal<String?>(null);
  final lcp = signal<String?>(null);
  // Gene - Oct 13, 2026: Added vlan signal with default value '1000' as requested.
  final vlan = signal<String>('1000');
  // Gene - Oct 13, 2026: Added plan signals to allow upgrading or changing subscription plan during on-site installation.
  final planName = signal<String?>(null);
  final planId = signal<int?>(null);
  // Gene - Oct 13, 2026: Added connectionType signal (default: Fiber, options: Fiber, Local, Antenna).
  final connectionType = signal<String>('Fiber');
  // Gene - Dec, 18, 2026: added Usage Type signal for Job Order completion report
  final usageType = signal<String?>(null);
  // Gene - Oct 13, 2026: Added visitBy and visitWith signals (defaults: 'None').
  final visitBy = signal<String>('None');
  final visitWith = signal<String>('None');
  final remarks = signal<String>('');

  /// Materials consumed on site (e.g. Drop Cable, SC/APC Fast Connectors, S-Clamps).
  final materialsUsed = signal<Map<String, int>>(const {});

  /// Photo proofs by field, as data URLs. A missing key means untouched (the
  /// server's value stands); an empty string means the technician removed it.
  final photos = signal<Map<JobPhoto, String>>(const {});

  /// The subscriber's signature as a PNG data URL, or null when not captured.
  final signature = signal<String?>(null);

  final isSubmitting = signal<bool>(false);
  final submissionMessage = signal<String?>(null);

  // Computeds
  /*
  late final ReadonlySignal<bool> hasSignature =
      computed(() => DataUrl.isDataUrl(signature.value));
  */
  // Gene - Nov, 30, 2026: Treat both drawn data URLs and persisted local signature files as valid signatures (excluding relative server paths).
  late final ReadonlySignal<bool> hasSignature = computed(
    () => PhotoStorageService.instance.isCapturedImage(signature.value),
  );

/*
  late final ReadonlySignal<int> attachedPhotoCount = computed(
    () => photos.value.values.where((v) => v.trim().isNotEmpty).length,
  );
*/
  // Gene - Oct 13, 2026: Count only the 4 required report photo proofs (Signed Contract, Set Up, Box Reading, Router Reading).
  /*
  late final ReadonlySignal<int> attachedPhotoCount = computed(
    () => JobPhoto.reportPhotos
        .where((p) => (photos.value[p]?.trim().isNotEmpty ?? false))
        .length,
  );
  */
  /*
  // Gene - Nov, 30, 2026: Count both newly captured session photos and existing photos on selectedJobOrder via photoFor(p) so Edit Completion Report reflects accurate progress.
  late final ReadonlySignal<int> attachedPhotoCount = computed(() {
    photos.value;
    selectedJobOrder.value;
    return JobPhoto.reportPhotos
        .where((p) => (photoFor(p)?.trim().isNotEmpty ?? false))
        .length;
  });
  */
  // Gene - Nov, 30, 2026: Count captured data URLs and local photo files across both session captures and existing selectedJobOrder slots (excluding relative server paths).
  late final ReadonlySignal<int> attachedPhotoCount = computed(() {
    photos.value;
    selectedJobOrder.value;
    return JobPhoto.reportPhotos
        .where((p) => PhotoStorageService.instance.isCapturedImage(photoFor(p)))
        .length;
  });

  /*
  late final ReadonlySignal<bool> isFormValid = computed(() {
    return selectedJobOrder.value != null &&
        routerSerial.value.trim().isNotEmpty &&
        hasSignature.value;
  });
  */
  // Gene - Dec, 14, 2026: require all plant, hardware, photo proof, and signature fields before valid
  List<String> missingRequiredFields({
    String? serialOverride,
    bool hasLiveSignature = false,
  }) {
    final serial = (serialOverride ?? routerSerial.value).trim();
    final hasSig = hasSignature.value || hasLiveSignature;
    return <String>[
      if (lcp.value?.trim().isNotEmpty != true) 'LCP Cabinet',
      if (nap.value?.trim().isNotEmpty != true) 'NAP Box',
      if (napPort.value.trim().isEmpty) 'NAP Port',
      if (vlan.value.trim().isEmpty) 'VLAN',
      if (connectionType.value.trim().isEmpty) 'Connection Type',
      if (serial.isEmpty) 'Modem / ONT Serial Number',
      if (routerModel.value.trim().isEmpty) 'Approved ONT Model',
      /*
      for (final photo in JobPhoto.reportPhotos)
        if (photoFor(photo)?.trim().isNotEmpty != true) '${photo.label} photo',
      */
      // Gene - Dec, 15, 2026: validate requiredReportPhotos so Speed Test stays optional
      for (final photo in JobPhoto.requiredReportPhotos)
        if (photoFor(photo)?.trim().isNotEmpty != true) '${photo.label} photo',
      if (!hasSig) 'Customer Signature',
    ];
  }

  late final ReadonlySignal<bool> isFormValid = computed(
    () => selectedJobOrder.value != null && missingRequiredFields().isEmpty,
  );

  /// The photo currently held for [photo]: this session's capture, else what
  /// the job already carries.
  String? photoFor(JobPhoto photo) {
    final session = photos.value[photo];
    if (session != null) return session.isEmpty ? null : session;
    return selectedJobOrder.value?.imageFor(photo);
  }

  void setPhoto(JobPhoto photo, String? dataUrl) {
    photos.value = {...photos.value, photo: dataUrl ?? ''};
  }

  void setSignature(String? dataUrl) {
    signature.value = dataUrl;
  }

  void setMaterialQuantity(String material, int quantity) {
    final current = Map<String, int>.from(materialsUsed.value);
    if (quantity <= 0) {
      current.remove(material);
    } else {
      current[material] = quantity;
    }
    materialsUsed.value = current;
  }

  /// Pre-fill report form with selected Job Order data
  void setJobOrder(JobOrderDto job) {
    selectedJobOrder.value = job;
    // Gene - Dec, 2, 2026: only mark opticalPowerRecorded true when the job already has a saved reading
    opticalPowerRecorded.value = job.opticalPower != null;
    opticalPower.value = job.opticalPower ?? -19.5;
    routerSerial.value = job.modemRouterSN ?? '';
    if (job.routerModel != null && job.routerModel!.trim().isNotEmpty) {
      routerModel.value = job.routerModel!.trim();
    } else {
      routerModel.value = '';
    }
    /*
    if (job.portId != null && job.portId!.isNotEmpty) {
      napPort.value = job.portId!;
    } else {
      napPort.value = 'PORT 001';
    }
    */
    // Gene - Nov, 28, 2026: Prefer editable v13 port/lcp/vlan fields on JobOrderDto when pre-filling report form.
    // Gene - Dec, 18, 2026: leave napPort blank unless job carries an explicit port value
    if (job.port != null && job.port!.trim().isNotEmpty) {
      napPort.value = job.port!.trim();
    } else if (job.portId != null && job.portId!.isNotEmpty) {
      napPort.value = job.portId!;
    } else {
      napPort.value = '';
    }
    if (job.nap != null && job.nap!.isNotEmpty) {
      nap.value = job.nap;
    } else if (job.napId != null) {
      nap.value = 'NAP-${job.napId}';
    } else {
      nap.value = null;
    }
    // Gene - Dec, 18, 2026: leave lcp null unless job carries an explicit LCP value
    if (job.lcp != null && job.lcp!.trim().isNotEmpty) {
      lcp.value = job.lcp!.trim();
    } else if (job.lcpId != null && job.lcpId! > 0) {
      lcp.value = 'LCP 0${job.lcpId}';
    } else {
      lcp.value = null;
    }
    // Gene - Oct 13, 2026: Set vlan from job order if present, otherwise default to '1000'.
    if (job.vlan != null && job.vlan!.trim().isNotEmpty) {
      vlan.value = job.vlan!.trim();
    } else if (job.vlanId != null && job.vlanId! > 0) {
      vlan.value = job.vlanId.toString();
    } else {
      vlan.value = '1000';
    }
    // Gene - Oct 13, 2026: Pre-fill plan from job order.
    planName.value = job.planName;
    planId.value = job.planId;
    // Gene - Oct 13, 2026: Pre-fill connectionType from job order.
    connectionType.value = job.connectionType;
    usageType.value =
        (job.usageType != null && job.usageType!.trim().isNotEmpty)
            ? job.usageType!.trim()
            : null;
    // Gene - Oct 13, 2026: Pre-fill visitBy and visitWith from job order.
    visitBy.value = job.visitBy;
    visitWith.value = job.visitWith;
    remarks.value = job.onsiteRemarks ?? '';
    materialsUsed.value = Map<String, int>.from(job.materialsUsed);
    // Start from what the job already carries; a fresh capture replaces it.
    photos.value = const {};
    signature.value = job.hasSignature ? job.clientSignature : null;
  }

  // Gene - Oct 13, 2026: Set updated plan when customer upgrades or changes plan during on-site installation.
  void setPlan(int? id, String? name) {
    planId.value = id;
    planName.value = name;
  }

  // Gene - Dec, 2, 2026: mark opticalPowerRecorded when user explicitly sets an optical reading
  void setOpticalPower(double value) {
    opticalPower.value = value;
    opticalPowerRecorded.value = true;
  }

  /// Submit report locally into the PowerSync database and initiate background sync.
  ///
  /// Saves on-site measurements, photos and signature without automatically
  /// updating the Job Order status. The job is marked Completed by the
  /// technician via the "Complete" action on the Job Order details screen.
  Future<bool> submitReport(JobRepository repository,
      {String? technicianEmail}) async {
    final job = selectedJobOrder.value;
    if (job == null) return false;
    // Gene - Dec, 8, 2026: reject submitting reports for rescheduled or completed job orders
    if (job.isViewOnlyOrder) {
      submissionMessage.value =
          'This job order is view-only and cannot be modified.';
      return false;
    }

    isSubmitting.value = true;
    submissionMessage.value = null;

    try {
      await repository.saveCompletionReport(
        id: job.id,
        onsiteStatus: 'Done',
        onsiteRemarks: remarks.value.trim(),
        /*
        opticalPower: opticalPower.value,
        */
        // Gene - Dec, 2, 2026: leave opticalPower null when no reading was recorded
        opticalPower:
            opticalPowerRecorded.value ? opticalPower.value : job.opticalPower,
        modemRouterSN: routerSerial.value.trim(),
        routerModel: routerModel.value.trim(),
        nap: nap.value?.trim(),
        // Gene - Nov, 28, 2026: Pass editable lcp, port, vlan strings alongside vlanId per PowerSync v13.
        lcp: lcp.value?.trim(),
        port: napPort.value.trim(),
        vlan: vlan.value.trim(),
        // Gene - Oct 13, 2026: Pass selected VLAN ID (default 1000).
        vlanId: int.tryParse(vlan.value) ?? 1000,
        // Gene - Oct 13, 2026: Pass upgraded or changed plan to persist in database & sync to API.
        planId: planId.value,
        planName: planName.value,
        // Gene - Oct 13, 2026: Pass selected connection type (Fiber, Local, Antenna).
        connectionType: connectionType.value,
        usageType: usageType.value?.trim(),
        // Gene - Oct 13, 2026: Pass visitBy and visitWith for technician attendance tracking.
        visitBy: visitBy.value,
        visitWith: visitWith.value,
        boxReadingImage: _finalPhoto(job, JobPhoto.boxReading),
        routerReadingImage: _finalPhoto(job, JobPhoto.routerReading),
        setupImage: _finalPhoto(job, JobPhoto.setup),
        speedtestImage: _finalPhoto(job, JobPhoto.speedtest),
        portLabelImage: _finalPhoto(job, JobPhoto.portLabel),
        signedContractImage: _finalPhoto(job, JobPhoto.signedContract),
        houseFront: _finalPhoto(job, JobPhoto.houseFront),
        clientSignature: signature.value ?? job.clientSignature,
        /*
        assignedEmail: (technicianEmail?.trim().isEmpty ?? true)
            ? null
            : technicianEmail!.trim(),
        */
        // Gene - Dec, 13, 2026: pass modifiedBy instead of overwriting assignedEmail
        modifiedBy: (technicianEmail?.trim().isEmpty ?? true)
            ? null
            : technicianEmail!.trim(),
        materialsUsed: materialsUsed.value,
      );

      submissionMessage.value =
          'Completion report saved locally & queued for sync!';
      return true;
    } catch (e) {
      submissionMessage.value = 'Failed to save report: $e';
      return false;
    } finally {
      isSubmitting.value = false;
    }
  }

  /// What gets written for [photo]: the session's capture or removal when
  /// there is one, otherwise the job's existing value untouched.
  String? _finalPhoto(JobOrderDto job, JobPhoto photo) =>
      photos.value[photo] ?? job.imageFor(photo);

  /// Reset form state
  void reset() {
    selectedJobOrder.value = null;
    // Gene - Dec, 2, 2026: clear opticalPowerRecorded on reset
    opticalPowerRecorded.value = false;
    opticalPower.value = -19.5;
    routerSerial.value = '';
    routerModel.value = '';
    napPort.value = '';
    lcp.value = null;
    // Gene - Oct 13, 2026: Reset vlan to default '1000'.
    vlan.value = '1000';
    // Gene - Oct 13, 2026: Reset plan signals.
    planName.value = null;
    planId.value = null;
    // Gene - Oct 13, 2026: Reset connectionType, visitBy, and visitWith.
    connectionType.value = 'Fiber';
    usageType.value = null;
    visitBy.value = 'None';
    visitWith.value = 'None';
    remarks.value = '';
    nap.value = null;
    signature.value = null;
    photos.value = const {};
    submissionMessage.value = null;
  }
}
