import 'dart:async';
// Gene - Oct 3, 2026: Commented out unused services.dart import now that sound and haptics are encapsulated in SoundService.
// import 'package:flutter/services.dart';
import 'package:signals_flutter/signals_flutter.dart';
// Gene - Nov, 20, 2026: Added app_constants and secure_storage_service imports for persisting read job IDs.
import '../../../core/constants/app_constants.dart';
// Gene - Nov, 26, 2026: Added WorkTimingHistoryDao and work_timing_bar imports for timing history and user resolution.
import '../../../core/database/daos/work_timing_history_dao.dart';
/*
// Gene - Dec, 13, 2026: import ApiException for 400/403/404 timing error messages
import '../../../core/network/network_exceptions.dart';
*/
import '../../../core/services/sound_service.dart';
import '../../../core/storage/secure_storage_service.dart';
// Gene - Nov, 28, 2026: Import PowerSyncService so manual fetchRemote can trigger a live PowerSync reconnect in replicated mode.
import '../../../core/sync/powersync_service.dart';
import '../../../core/widgets/loading_states.dart';
import '../../../core/widgets/work_timing_bar.dart';
// Gene - Nov, 25, 2026: Added AuthSignals import to resolve technician ID for Start/Finish timing calls.
// Gene - Nov, 26, 2026: Commented out unused AuthSignals import after delegating user ID/name resolution to work_timing_bar.dart.
// import '../../auth/signals/auth_signals.dart';
// Gene - Nov, 28, 2026: Re-enabled AuthSignals import so REST-mode refresh retries fetchProfile when technicianEmail is missing.
import '../../auth/signals/auth_signals.dart';
// Gene - Dec, 13, 2026: import v14 teams models and signals for team-aware scoping and list filter chips
import '../../teams/models/team_models.dart';
import '../../teams/signals/teams_signals.dart';
// Gene - Dec, 13, 2026: import WorkClock v2 models and signals
import '../../../core/database/models/work_clock_session.dart';
import '../../work_clocks/signals/work_clock_signals.dart';
import '../models/job_order_images_model.dart';
import '../models/job_order_model.dart';
import '../repositories/job_repository.dart';
import '../services/sync_worker.dart';

/// Which terminal status of the technician's job history is shown.
/*
enum HistoryStatusFilter {
  all('All'),
  activated('Activated'),
  completed('Completed');

  const HistoryStatusFilter(this.label);

  final String label;
}
*/
// Gene - Dec, 14, 2026: add Failed filter option to job history
enum HistoryStatusFilter {
  all('All'),
  activated('Activated'),
  completed('Completed'),
  failed('Failed');

  const HistoryStatusFilter(this.label);

  final String label;
}

/// The date window applied to the technician's job history.
enum HistoryRange {
  all('All time'),
  today('Today'),
  week('This week'),
  custom('Pick dates');

  const HistoryRange(this.label);

  final String label;
}

/// Signals state layer for Job Orders.
/// Pipes the PowerSync reactive stream into Signals and provides instant UI computations.
class JobsSignals {
  final JobRepository repository;

  /// Source of "now" for the history date windows; injectable for tests.
  final DateTime Function() clock;

  /// Optional notification hook for audio/vibration; injectable for tests.
  final void Function(JobOrderDto job)? onNewJobAlert;

  StreamSubscription<List<JobOrderDto>>? _driftSubscription;
  // Gene - Nov, 20, 2026: Added storage dependency for persisting read job order IDs across restarts.
  final SecureStorageService _storage;
  // Gene - Dec, 13, 2026: optional TeamsSignals and replicated-mode flag for v14 team-aware scoping
  final TeamsSignals? teamsSignals;
  final bool Function() _isReplicatedMode;
  // Gene - Dec, 13, 2026: v15 WorkClockSignals overlay for JOB_ORDER live timing state
  late final WorkClockSignals workClocks;
  final bool _ownsWorkClocks;
  void Function()? _disposeClockOverlayEffect;

  // Gene - Nov, 20, 2026: Added optional storage parameter to constructor for read/unread badge persistence and testing.
  /*
  JobsSignals(
    this.repository, {
    DateTime Function()? clock,
    this.onNewJobAlert,
    SecureStorageService? storage,
  })  : clock = clock ?? DateTime.now,
        _storage = storage ?? SecureStorageService.instance {
    repository.onJobNotAssigned = markJobNotAssigned;
    _initDriftStream();
  }
  */
  JobsSignals(
    this.repository, {
    DateTime Function()? clock,
    this.onNewJobAlert,
    SecureStorageService? storage,
    this.teamsSignals,
    WorkClockSignals? workClockSignals,
    bool Function()? isReplicatedMode,
  })  : clock = clock ?? DateTime.now,
        _storage = storage ?? SecureStorageService.instance,
        _ownsWorkClocks = workClockSignals == null,
        _isReplicatedMode = isReplicatedMode ??
            (() =>
                PowerSyncService.instance.isInitialized &&
                PowerSyncService.instance.isReplicatedMode) {
    workClocks = workClockSignals ?? WorkClockSignals(repository.workClocks);
    repository.onJobNotAssigned = markJobNotAssigned;
    _initClockOverlayEffect();
    _initDriftStream();
  }

  // Raw State Signals
  final allJobs = signal<List<JobOrderDto>>([]);
  // Gene - Nov, 28, 2026: Track 403 NOT_ASSIGNED job IDs reactively and expose paginated local history query.
  final notAssignedJobIds = signal<Set<int>>(<int>{});

  bool isJobNotAssigned(int jobId) =>
      notAssignedJobIds.value.contains(jobId) ||
      repository.isJobNotAssigned(jobId);

  void markJobNotAssigned(int jobId) {
    if (notAssignedJobIds.peek().contains(jobId)) return;
    notAssignedJobIds.value = {...notAssignedJobIds.peek(), jobId};
  }

  Future<JobOrderDto?> fetchRemoteJobById(int jobId) =>
      repository.fetchRemoteJobById(jobId);

  /*
  Future<List<JobOrderDto>> getHistoryJobsPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
    String? statusFilter,
    String? city,
    String? search,
  }) =>
      repository.getHistoryJobsPage(
        limit: limit,
        offset: offset,
        technicianEmail: technicianEmail ?? this.technicianEmail.value,
        statusFilter: statusFilter,
        city: city,
        search: search,
      );
  */
  // Gene - Dec, 13, 2026: keep replicated history unfiltered by email and scope local-only history via _matchesScope
  Future<List<JobOrderDto>> getHistoryJobsPage({
    int limit = 50,
    int offset = 0,
    String? technicianEmail,
    String? statusFilter,
    String? city,
    String? search,
  }) async {
    final rows = await repository.getHistoryJobsPage(
      limit: limit,
      offset: offset,
      technicianEmail: technicianEmail ?? this.technicianEmail.value,
      statusFilter: statusFilter,
      city: city,
      search: search,
    );
    final overlaid = _applyClockOverlays(rows);
    if (_isReplicatedMode()) return overlaid;
    return overlaid.where(_matchesScope).toList();
  }
  // Defaults to 'scheduled' so technicians immediately see their scheduled work orders.
  final activeFilter = signal<String>(JobStatus.scheduled.name);
  final searchQuery = signal<String>('');
  final selectedJob = signal<JobOrderDto?>(null);
  final isRefreshing = signal<bool>(false);

  // Gene - Nov 5, 2026: Fetches site photo proofs and subscriber signature for a Job Order with optional force refresh.
  Future<JobOrderImagesDto?> getJobOrderImages(int jobId,
          {bool forceRefresh = false}) =>
      repository.getJobOrderImages(jobId, forceRefresh: forceRefresh);
  // First-load presentation: downloading -> skeleton -> ready. Stays ready for
  // pull-to-refresh and manual syncs so existing data is never hidden.
  final loadPhase = signal<DataLoadPhase>(DataLoadPhase.ready);
  // Gene - Nov, 29, 2026: Track disposal and cancellable skeleton-phase timer so disposing JobsSignals cancels any pending 900ms first-load timer.
  bool _isDisposed = false;
  Timer? _skeletonPhaseTimer;
  Completer<void>? _skeletonPhaseCompleter;

  Future<void> _waitForSkeletonPhase() {
    _cancelSkeletonPhaseTimer();
    if (_isDisposed) return Future<void>.value();
    final completer = Completer<void>();
    _skeletonPhaseCompleter = completer;
    _skeletonPhaseTimer = Timer(const Duration(milliseconds: 900), () {
      if (_skeletonPhaseCompleter == completer) {
        _skeletonPhaseTimer = null;
        _skeletonPhaseCompleter = null;
      }
      if (!completer.isCompleted) {
        completer.complete();
      }
    });
    return completer.future;
  }

  void _cancelSkeletonPhaseTimer() {
    _skeletonPhaseTimer?.cancel();
    _skeletonPhaseTimer = null;
    final completer = _skeletonPhaseCompleter;
    _skeletonPhaseCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  /// Surfaced when a new open Job Order is synced or assigned to the technician.
  final newJobAlert = signal<JobOrderDto?>(null);

  bool _hasInitialSnapshot = false;
  final Set<int> _knownJobIds = <int>{};
  final Set<int> _myAssignedJobIds = <int>{};

  // Gene - Nov, 20, 2026: Track read job IDs per technician session so navigation bubbles only count unread dispatches.
  final readJobIds = signal<Set<int>>(<int>{});
  int _readLoadEpoch = 0;

  // Gene - Nov, 25, 2026: Track in-flight Start/Finish timing requests per Job Order ID.
  final busyTimingJobIds = signal<Set<int>>(<int>{});

  /*
  // Gene - Nov, 26, 2026: Expose currently started (in-progress) Job Order so other Job Orders and Service Orders hide Start.
  late final ReadonlySignal<JobOrderDto?> activeStartedJob = computed(() {
    final email = technicianEmail.value?.trim() ?? '';
    for (final job in allJobs.value) {
      if (!job.canActivate || !job.isTimingInProgress) continue;
      if (email.isNotEmpty &&
          (job.assignedEmail?.trim().isNotEmpty ?? false) &&
          !job.isAssignedTo(email)) {
        continue;
      }
      return job;
    }
    return null;
  });
  */
  /*
  // Gene - Nov, 28, 2026: Restrict activeStartedJob to visible open non-rescheduled Today jobs so hidden Inprogress rows cannot lock Start across other orders.
  late final ReadonlySignal<JobOrderDto?> activeStartedJob = computed(() {
    final email = technicianEmail.value?.trim() ?? '';
    for (final job in allJobs.value) {
      if (!job.isOpen ||
          !job.canActivate ||
          job.siteException == SiteException.reschedule ||
          !job.isTimingInProgress) {
        continue;
      }
      if (email.isNotEmpty &&
          (job.assignedEmail?.trim().isNotEmpty ?? false) &&
          !job.isAssignedTo(email)) {
        continue;
      }
      return job;
    }
    return null;
  });
  */
  /*
  // Gene - Nov, 28, 2026: Also ignore SiteException.failed (Failed/Cancelled onsiteStatus) so failed jobs never ghost-lock Start across orders.
  late final ReadonlySignal<JobOrderDto?> activeStartedJob = computed(() {
    final email = technicianEmail.value?.trim() ?? '';
    for (final job in allJobs.value) {
      if (!job.isOpen ||
          !job.canActivate ||
          job.siteException != null ||
          !job.isTimingInProgress) {
        continue;
      }
      if (email.isNotEmpty &&
          (job.assignedEmail?.trim().isNotEmpty ?? false) &&
          !job.isAssignedTo(email)) {
        continue;
      }
      return job;
    }
    return null;
  });
  */
  // Gene - Dec, 5, 2026: scope active started job check strictly to technicianEmail so unassigned or other-tech rows cannot leak
  late final ReadonlySignal<JobOrderDto?> activeStartedJob = computed(() {
    for (final job in allJobs.value) {
      if (!job.isOpen ||
          !job.canActivate ||
          job.siteException != null ||
          !job.isTimingInProgress) {
        continue;
      }
      if (!_matchesScope(job)) {
        continue;
      }
      return job;
    }
    return null;
  });

  // Technician history: activated jobs whose assignedEmail matches the
  // signed-in technician, with their own date, area and search filters so the
  // history and the scheduled queue never fight over one query box.
  final technicianEmail = signal<String?>(null);
  // Gene - Dec, 13, 2026: assignment filter bar selection (All / Direct / Team / specific team)
  final assignmentFilter = signal<AssignmentFilter>(const AssignmentFilter.all());
  final historyStatus = signal<HistoryStatusFilter>(HistoryStatusFilter.all);
  final historyRange = signal<HistoryRange>(HistoryRange.all);
  final historyRangeStart = signal<DateTime?>(null);
  final historyRangeEnd = signal<DateTime?>(null);
  final historyCity = signal<String?>(null);
  final historySearch = signal<String>('');

  void setAssignmentFilter(AssignmentFilter filter) {
    assignmentFilter.value = filter;
  }

  /*
  // Gene - Dec, 5, 2026: match open jobs and counters against the signed-in technician email
  bool _matchesScope(JobOrderDto job) {
    final email = technicianEmail.value?.trim() ?? '';
    if (email.isEmpty) return true;
    return job.isAssignedTo(email);
  }
  */
  // Gene - Dec, 13, 2026: trust PowerSync server scoping in replicated mode and include team/work_assignments locally
  bool _matchesScope(JobOrderDto job) {
    if (_isReplicatedMode()) return true;
    final email = technicianEmail.value?.trim() ?? '';
    if (email.isEmpty) return true;
    if (job.isAssignedTo(email)) return true;

    final ts = teamsSignals;
    if (ts != null) {
      return ts.isOrderAssignedToCurrentUser(
        entityType: 'JOB_ORDER',
        entityId: job.id,
        assignedTeamId: job.assignedTeamId,
        assignedEmail: job.assignedEmail,
        userEmail: email,
        numericUserId:
            AuthSignals.instance.currentUser.value?.effectiveNumericUserId,
      );
    }

    final userTeams = AuthSignals.instance.currentUser.value?.teams ?? const [];
    if (job.assignedTeamId != null &&
        job.assignedTeamId! > 0 &&
        userTeams.any((t) => t.id == job.assignedTeamId)) {
      return true;
    }
    final assignedLower = job.assignedEmail?.trim().toLowerCase() ?? '';
    if (assignedLower.isNotEmpty &&
        userTeams.any(
          (t) => (t.email?.trim().toLowerCase() ?? '') == assignedLower,
        )) {
      return true;
    }
    return false;
  }

  OrderAssignmentSummary resolveAssignment(JobOrderDto job) {
    final ts = teamsSignals;
    if (ts != null) {
      return ts.resolveOrderAssignment(
        entityType: 'JOB_ORDER',
        entityId: job.id,
        assignedTeamId: job.assignedTeamId,
        assignedEmail: job.assignedEmail,
      );
    }
    return _fallbackAssignmentSummary(
      assignedTeamId: job.assignedTeamId,
      assignedEmail: job.assignedEmail,
    );
  }

  OrderAssignmentSummary _fallbackAssignmentSummary({
    int? assignedTeamId,
    String? assignedEmail,
  }) {
    final user = AuthSignals.instance.currentUser.value;
    final teams = user?.teams ?? const <UserTeamSummary>[];
    if (assignedTeamId != null && assignedTeamId > 0) {
      final matched = teams.where((t) => t.id == assignedTeamId).firstOrNull;
      return OrderAssignmentSummary(
        assignees: [
          ResolvedAssignee(
            assigneeType: 'TEAM',
            isPrimary: true,
            teamId: assignedTeamId,
            teamCode: matched?.code,
            teamName: matched?.displayName ?? 'Team #$assignedTeamId',
            teamType: matched?.teamType,
            teamColor: matched?.color,
            teamEmail: matched?.email,
            isFallback: true,
          ),
        ],
      );
    }
    final cleanEmail = assignedEmail?.trim() ?? '';
    final lowerEmail = cleanEmail.toLowerCase();
    if (lowerEmail.isEmpty) return const OrderAssignmentSummary();
    final matchedTeam = teams
        .where((t) => (t.email?.trim().toLowerCase() ?? '') == lowerEmail)
        .firstOrNull;
    if (matchedTeam != null) {
      return OrderAssignmentSummary(
        assignees: [
          ResolvedAssignee(
            assigneeType: 'TEAM',
            isPrimary: true,
            teamId: matchedTeam.id,
            teamCode: matchedTeam.code,
            teamName: matchedTeam.displayName,
            teamType: matchedTeam.teamType,
            teamColor: matchedTeam.color,
            teamEmail: matchedTeam.email,
            isFallback: true,
          ),
        ],
      );
    }
    final myEmail =
        (technicianEmail.value ?? user?.email ?? '').trim().toLowerCase();
    final isMe = myEmail.isNotEmpty && lowerEmail == myEmail;
    return OrderAssignmentSummary(
      assignees: [
        ResolvedAssignee(
          assigneeType: 'USER',
          isPrimary: true,
          userId: isMe ? user?.effectiveNumericUserId : null,
          userName: isMe ? (user?.fullName ?? cleanEmail) : cleanEmail,
          userEmail: cleanEmail,
          isCurrentUser: isMe,
          isFallback: true,
        ),
      ],
    );
  }

  // Computeds
  /*
  late final ReadonlySignal<List<JobOrderDto>> filteredJobs = computed(() {
    final jobs = allJobs.value;
    final query = searchQuery.value.trim().toLowerCase();

    return jobs.where((job) {
      // Only open work: Scheduled, or Rescheduled and waiting for a new
      // visit. Finished jobs live in the history.
      if (!job.isOpen) {
        return false;
      }

      // Search Query (Ticket #, Customer Name, Address, Barangay)
      if (query.isNotEmpty) {
        final matchesTicket = job.ticketNumber.toLowerCase().contains(query);
        final matchesCustomer = job.customerName.toLowerCase().contains(query);
        final matchesAddress = job.address.toLowerCase().contains(query);
        final matchesBarangay =
            (job.barangay ?? '').toLowerCase().contains(query);
        return matchesTicket ||
            matchesCustomer ||
            matchesAddress ||
            matchesBarangay;
      }

      return true;
    }).toList();
  });

  late final ReadonlySignal<int> totalCount =
      computed(() => allJobs.value.length);

  int _countOf(JobStatus s) =>
      allJobs.value.where((j) => j.jobStatus == s).length;
  */
  // Gene - Dec, 5, 2026: filter Today queue and job counts by technicianEmail so another account's rows never show
  late final ReadonlySignal<List<JobOrderDto>> filteredJobs = computed(() {
    final jobs = allJobs.value;
    final query = searchQuery.value.trim().toLowerCase();
    final filter = assignmentFilter.value;

    return jobs.where((job) {
      if (!job.isOpen || !_matchesScope(job)) {
        return false;
      }

      // Gene - Dec, 13, 2026: apply All / Direct / Team / specific team chip filter
      if (filter.kind != AssignmentFilterKind.all &&
          !filter.matches(resolveAssignment(job))) {
        return false;
      }

      // Search Query (Ticket #, Customer Name, Address, Barangay)
      if (query.isNotEmpty) {
        final matchesTicket = job.ticketNumber.toLowerCase().contains(query);
        final matchesCustomer = job.customerName.toLowerCase().contains(query);
        final matchesAddress = job.address.toLowerCase().contains(query);
        final matchesBarangay =
            (job.barangay ?? '').toLowerCase().contains(query);
        return matchesTicket ||
            matchesCustomer ||
            matchesAddress ||
            matchesBarangay;
      }

      return true;
    }).toList();
  });

  late final ReadonlySignal<int> totalCount =
      computed(() => allJobs.value.where(_matchesScope).length);

  int _countOf(JobStatus s) =>
      allJobs.value.where((j) => j.jobStatus == s && _matchesScope(j)).length;

  /// Jobs marked Rescheduled and waiting for a new visit.
  late final ReadonlySignal<int> rescheduledCount =
      computed(() => _countOf(JobStatus.rescheduled));

  /*
  // Gene - Oct 3, 2026: Include inProgress in scheduledCount so the Today queue badge and summary line accurately reflect all open dispatch work.
  late final ReadonlySignal<int> scheduledCount = computed(
      () => _countOf(JobStatus.scheduled) + _countOf(JobStatus.inProgress));
  */
  // Gene - Oct 3, 2026: Exclude inProgress from scheduledCount per user request so only strictly scheduled jobs are counted in Today queue badge and summary.
  late final ReadonlySignal<int> scheduledCount =
      computed(() => _countOf(JobStatus.scheduled));

  // Gene - Nov, 20, 2026: Count only unread scheduled jobs for the Today navigation bubble and app launcher badge.
  /*
  late final ReadonlySignal<int> unreadScheduledCount = computed(() {
    final read = readJobIds.value;
    return allJobs.value
        .where(
            (j) => j.jobStatus == JobStatus.scheduled && !read.contains(j.id))
        .length;
  });
  */
  // Gene - Dec, 5, 2026: keep unread Today badge scoped to signed-in technicianEmail
  late final ReadonlySignal<int> unreadScheduledCount = computed(() {
    final read = readJobIds.value;
    return allJobs.value
        .where((j) =>
            j.jobStatus == JobStatus.scheduled &&
            !read.contains(j.id) &&
            _matchesScope(j))
        .length;
  });

  // Gene - Nov, 20, 2026: Helpers to inspect, mutate, and persist read/unread status for scheduled job orders.
  String _readStorageKey([String? email]) {
    final normalized = (email ?? technicianEmail.value)?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) {
      return AppConstants.keyReadJobIds;
    }
    return '${AppConstants.keyReadJobIds}_$normalized';
  }

  bool isJobRead(int jobId) => readJobIds.value.contains(jobId);

  bool isJobReadPeek(int jobId) => readJobIds.peek().contains(jobId);

  bool isJobUnread(JobOrderDto job) =>
      job.jobStatus == JobStatus.scheduled &&
      !readJobIds.value.contains(job.id);

  void markJobAsRead(int jobId) {
    final current = readJobIds.peek();
    if (current.contains(jobId)) return;
    final updated = {...current, jobId};
    readJobIds.value = updated;
    unawaited(_storage.writeIntSet(_readStorageKey(), updated));
  }

  void markJobAsUnread(int jobId) {
    final current = readJobIds.peek();
    if (!current.contains(jobId)) return;
    final updated = {...current}..remove(jobId);
    readJobIds.value = updated;
    unawaited(_storage.writeIntSet(_readStorageKey(), updated));
  }

  Future<void> restoreReadIds() async {
    final epoch = ++_readLoadEpoch;
    final key = _readStorageKey();
    final stored = await _storage.readIntSet(key);
    if (epoch != _readLoadEpoch) return;
    if (stored.isEmpty) return;
    final current = readJobIds.peek();
    final merged = {...stored, ...current};
    if (merged.length != current.length) {
      readJobIds.value = merged;
    }
    if (current.any((id) => !stored.contains(id))) {
      unawaited(_storage.writeIntSet(key, merged));
    }
  }

  late final ReadonlySignal<int> activatedCount =
      computed(() => _countOf(JobStatus.activated));

  /// Jobs whose on-site visit failed or needs rescheduling. Not a tab, but
  /// surfaced so these stay visible rather than hiding under "All".
  /*
  late final ReadonlySignal<int> siteExceptionCount = computed(
    () => allJobs.value.where((j) => j.siteException != null).length,
  );

  late final ReadonlySignal<int> unsyncedCount = computed(
    () => allJobs.value.where((j) => !j.isSynced).length,
  );
  */
  // Gene - Dec, 5, 2026: scope site exception and unsynced counts to signed-in technicianEmail
  late final ReadonlySignal<int> siteExceptionCount = computed(
    () => allJobs.value
        .where((j) => j.siteException != null && _matchesScope(j))
        .length,
  );

  /*
  late final ReadonlySignal<int> unsyncedCount = computed(
    () => allJobs.value.where((j) => !j.isSynced && _matchesScope(j)).length,
  );
  */
  // Gene - Dec, 13, 2026: include offline edits stamped with this technician's modifiedBy even before teams sync
  late final ReadonlySignal<int> unsyncedCount = computed(() {
    final email = technicianEmail.value?.trim().toLowerCase() ?? '';
    return allJobs.value.where((j) {
      if (j.isSynced) return false;
      if (_matchesScope(j)) return true;
      return email.isNotEmpty &&
          (j.modifiedBy?.trim().toLowerCase() ?? '') == email;
    }).length;
  });

  /// Every finished job (Activated or Completed) assigned to the signed-in
  /// technician, newest first.
  ///
  /// Once the email is known the list is scoped to it here as well as on the
  /// server, so rows another technician's pull left in the cache never show.
  /// While it is unknown everything cached is shown rather than nothing.
  late final ReadonlySignal<List<JobOrderDto>> assignedJobs = computed(() {
    /*
    final email = technicianEmail.value?.trim() ?? '';
    final history = allJobs.value
        .where((j) =>
            (j.isActivated || j.isCompleted) &&
            (email.isEmpty || j.isAssignedTo(email)))
        .toList();
    */
    // Gene - Dec, 13, 2026: use team-aware _matchesScope for history jobs too
    /*
    final history = allJobs.value
        .where((j) => (j.isActivated || j.isCompleted) && _matchesScope(j))
        .toList();
    */
    // Gene - Dec, 14, 2026: use isHistory so Failed jobs show in history
    final history = allJobs.value
        .where((j) => j.isHistory && _matchesScope(j))
        .toList();

    history.sort((a, b) {
      final ad = a.historyDate;
      final bd = b.historyDate;
      if (ad == null && bd == null) return b.id.compareTo(a.id);
      if (ad == null) return 1;
      if (bd == null) return -1;
      final byDate = bd.compareTo(ad);
      return byDate != 0 ? byDate : b.id.compareTo(a.id);
    });
    return history;
  });

  /// Distinct cities across the technician's history, for the area filter.
  late final ReadonlySignal<List<String>> historyCities = computed(() {
    final cities = <String>{
      for (final j in assignedJobs.value)
        if (j.city?.trim().isNotEmpty == true) j.city!.trim(),
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return cities;
  });

  /// Half-open [start, end) window for [range], or nulls for all time.
  (DateTime?, DateTime?) _windowFor(HistoryRange range) {
    final now = clock();
    final today = DateTime(now.year, now.month, now.day);
    return switch (range) {
      HistoryRange.all => (null, null),
      HistoryRange.today => (today, today.add(const Duration(days: 1))),
      HistoryRange.week => (
          today.subtract(Duration(days: today.weekday - DateTime.monday)),
          today.add(const Duration(days: 1)),
        ),
      HistoryRange.custom => (
          historyRangeStart.value,
          historyRangeEnd.value?.add(const Duration(days: 1)),
        ),
    };
  }

  bool _inWindow(JobOrderDto job, (DateTime?, DateTime?) window) {
    final (start, end) = window;
    if (start == null && end == null) return true;
    final d = job.historyDate;
    if (d == null) return false;
    if (start != null && d.isBefore(start)) return false;
    if (end != null && !d.isBefore(end)) return false;
    return true;
  }

  /// [assignedJobs] narrowed by the status filter, date window, city and search box.
  late final ReadonlySignal<List<JobOrderDto>> historyJobs = computed(() {
    final status = historyStatus.value;
    final window = _windowFor(historyRange.value);
    final city = historyCity.value?.trim().toLowerCase();
    final query = historySearch.value.trim().toLowerCase();

    return assignedJobs.value.where((job) {
      if (status == HistoryStatusFilter.activated && !job.isActivated) {
        return false;
      }
      if (status == HistoryStatusFilter.completed && !job.isCompleted) {
        return false;
      }
      // Gene - Dec, 14, 2026: filter Failed jobs in history
      if (status == HistoryStatusFilter.failed && !job.isFailed) {
        return false;
      }
      if (!_inWindow(job, window)) return false;
      if (city != null &&
          city.isNotEmpty &&
          (job.city ?? '').trim().toLowerCase() != city) {
        return false;
      }
      if (query.isEmpty) return true;
      return job.ticketNumber.toLowerCase().contains(query) ||
          job.customerName.toLowerCase().contains(query) ||
          job.address.toLowerCase().contains(query) ||
          (job.barangay ?? '').toLowerCase().contains(query) ||
          (job.city ?? '').toLowerCase().contains(query);
    }).toList();
  });

  late final ReadonlySignal<int> historyTotalCount =
      computed(() => assignedJobs.value.length);

  late final ReadonlySignal<int> historyActivatedCount = computed(
    () => assignedJobs.value.where((j) => j.isActivated).length,
  );

  late final ReadonlySignal<int> historyCompletedCount = computed(
    () => assignedJobs.value.where((j) => j.isCompleted).length,
  );
  // Gene - Dec, 14, 2026: count Failed jobs in history
  late final ReadonlySignal<int> historyFailedCount = computed(
    () => assignedJobs.value.where((j) => j.isFailed).length,
  );

  int _historyCountIn(HistoryRange range) {
    final window = _windowFor(range);
    return assignedJobs.value.where((j) => _inWindow(j, window)).length;
  }

  late final ReadonlySignal<int> historyThisWeekCount =
      computed(() => _historyCountIn(HistoryRange.week));

  /*
  /// Pipe the PowerSync reactive stream into allJobs signal
  void _initDriftStream() {
    _driftSubscription?.cancel();
    _driftSubscription = repository.watchJobs().listen((jobs) {
      /*
      final email = technicianEmail.value?.trim();
      */

      /*
      // Prune cached IDs if jobs were removed from local cache
      _knownJobIds.retainAll(jobs.map((j) => j.id));
      _myAssignedJobIds.retainAll(jobs.map((j) => j.id));
      */
      // Gene - Oct 3, 2026: Retain _knownJobIds cumulatively to eliminate phantom alert storms and haptic triggers when cached jobs re-emit.
      _myAssignedJobIds.retainAll(jobs.map((j) => j.id));

      /*
      if (!_hasInitialSnapshot ||
          loadPhase.value == DataLoadPhase.downloading ||
          loadPhase.value == DataLoadPhase.skeleton) {
        if (jobs.isNotEmpty || loadPhase.value == DataLoadPhase.ready) {
          _hasInitialSnapshot = true;
        }
      */
      // Gene - Dec, 6, 2026: hold initial snapshot open while PowerSync finishes its first account sync so existing jobs don't fire new-dispatch alerts
      final waitingForFirstSync = PowerSyncService.instance.isInitialized &&
          PowerSyncService.instance.isReplicatedMode &&
          !PowerSyncService.instance.hasSynced;
      if (!_hasInitialSnapshot ||
          waitingForFirstSync ||
          loadPhase.value == DataLoadPhase.downloading ||
          loadPhase.value == DataLoadPhase.skeleton) {
        if (!waitingForFirstSync &&
            (jobs.isNotEmpty || loadPhase.value == DataLoadPhase.ready)) {
          _hasInitialSnapshot = true;
        }
        _knownJobIds.addAll(jobs.map((j) => j.id));
        for (final job in jobs) {
          /*
          final matchesTech =
              email == null || email.isEmpty || job.isAssignedTo(email);
          */
          // Gene - Dec, 13, 2026: match team and work_assignments jobs on initial snapshot
          final matchesTech = _matchesScope(job);
          if (matchesTech) {
            _myAssignedJobIds.add(job.id);
          }
        }
        allJobs.value = jobs;
        return;
      }

      // Check for newly added open jobs or newly assigned jobs
      final newOpenJobs = <JobOrderDto>[];
      for (final job in jobs) {
        /*
        final matchesTech =
            email == null || email.isEmpty || job.isAssignedTo(email);
        */
        // Gene - Dec, 13, 2026: include team-assigned jobs in new job alerts
        final matchesTech = _matchesScope(job);
        final isNewSynced = !_knownJobIds.contains(job.id);
        final isNewlyAssigned = _knownJobIds.contains(job.id) &&
            !_myAssignedJobIds.contains(job.id) &&
            matchesTech;

        /*
        if (job.isOpen && matchesTech && (isNewSynced || isNewlyAssigned)) {
          newOpenJobs.add(job);
        }
        */
        // Gene - Nov, 20, 2026: Ensure newly reassigned open jobs reset back to unread (NEW) when re-entering the technician queue.
        if (job.isOpen && matchesTech && (isNewSynced || isNewlyAssigned)) {
          if (isNewlyAssigned) {
            markJobAsUnread(job.id);
          }
          newOpenJobs.add(job);
        }

        _knownJobIds.add(job.id);
        if (matchesTech) {
          _myAssignedJobIds.add(job.id);
        } else {
          _myAssignedJobIds.remove(job.id);
        }
      }

      allJobs.value = jobs;

      if (newOpenJobs.isNotEmpty) {
        _triggerAlert(newOpenJobs.last);
      }
    });
  }
  */
  // Gene - Dec, 13, 2026: project v15 work_clock_sessions state onto JobOrderDto list without mutating DB columns
  List<JobOrderDto> _applyClockOverlays(List<JobOrderDto> jobs) {
    if (jobs.isEmpty) return jobs;
    return [
      for (final job in jobs)
        () {
          final overlay =
              workClocks.overlayForOrder(WorkClockEntityType.jobOrder, job.id);
          if (overlay.statusOverride == null) {
            return job.withClockOverlay(clear: true);
          }
          return job.withClockOverlay(
            statusOverride: overlay.statusOverride,
            startedAtUtc: overlay.startedAt,
            stoppedAtUtc: overlay.stoppedAt,
            sessionCount: overlay.sessionCount,
          );
        }(),
    ];
  }

  void _initClockOverlayEffect() {
    _disposeClockOverlayEffect?.call();
    _disposeClockOverlayEffect = effect(() {
      workClocks.allSessions.value;
      AuthSignals.instance.currentUser.value;
      if (_isDisposed) return;
      final current = allJobs.peek();
      if (current.isEmpty) return;
      final next = _applyClockOverlays(current);
      var changed = false;
      for (var i = 0; i < current.length; i++) {
        if (!identical(current[i], next[i])) {
          changed = true;
          break;
        }
      }
      if (changed) {
        allJobs.value = next;
      }
    });
  }

  void _refreshClockOverlaysNow() {
    if (_isDisposed) return;
    final current = allJobs.peek();
    if (current.isEmpty) return;
    allJobs.value = _applyClockOverlays(current);
  }

  // Gene - Dec, 13, 2026: extract snapshot handler with reloadFromLocal and stream onError recovery
  void _applyJobsSnapshot(List<JobOrderDto> jobs) {
    if (_isDisposed) return;
    final nextJobs = _applyClockOverlays(jobs);
    _myAssignedJobIds.retainAll(nextJobs.map((j) => j.id));

    final waitingForFirstSync = PowerSyncService.instance.isInitialized &&
        PowerSyncService.instance.isReplicatedMode &&
        !PowerSyncService.instance.hasSynced;
    if (!_hasInitialSnapshot ||
        waitingForFirstSync ||
        loadPhase.value == DataLoadPhase.downloading ||
        loadPhase.value == DataLoadPhase.skeleton) {
      if (!waitingForFirstSync &&
          (nextJobs.isNotEmpty || loadPhase.value == DataLoadPhase.ready)) {
        _hasInitialSnapshot = true;
      }
      _knownJobIds.addAll(nextJobs.map((j) => j.id));
      for (final job in nextJobs) {
        final matchesTech = _matchesScope(job);
        if (matchesTech) {
          _myAssignedJobIds.add(job.id);
        }
      }
      allJobs.value = nextJobs;
      return;
    }

    final newOpenJobs = <JobOrderDto>[];
    for (final job in nextJobs) {
      final matchesTech = _matchesScope(job);
      final isNewSynced = !_knownJobIds.contains(job.id);
      final isNewlyAssigned = _knownJobIds.contains(job.id) &&
          !_myAssignedJobIds.contains(job.id) &&
          matchesTech;

      if (job.isOpen && matchesTech && (isNewSynced || isNewlyAssigned)) {
        if (isNewlyAssigned) {
          markJobAsUnread(job.id);
        }
        newOpenJobs.add(job);
      }

      _knownJobIds.add(job.id);
      if (matchesTech) {
        _myAssignedJobIds.add(job.id);
      } else {
        _myAssignedJobIds.remove(job.id);
      }
    }

    allJobs.value = nextJobs;

    if (newOpenJobs.isNotEmpty) {
      _triggerAlert(newOpenJobs.last);
    }
  }

  /// Reads all job orders directly from SQLite and updates [allJobs] immediately.
  Future<void> reloadFromLocal() async {
    if (_isDisposed) return;
    try {
      final jobs = await repository.getAllJobs();
      _applyJobsSnapshot(jobs);
    } catch (_) {}
  }

  /// Pipe the PowerSync reactive stream into allJobs signal
  void _initDriftStream() {
    _driftSubscription?.cancel();
    _driftSubscription = repository.watchJobs().listen(
      _applyJobsSnapshot,
      onError: (_, __) {
        if (!_isDisposed) {
          unawaited(reloadFromLocal());
        }
      },
    );
  }

  void _triggerAlert(JobOrderDto job) {
    newJobAlert.value = job;
    if (onNewJobAlert != null) {
      onNewJobAlert!(job);
    } else {
      /*
      try {
        SystemSound.play(SystemSoundType.alert);
        HapticFeedback.heavyImpact();
      } catch (_) {
        // Ignored when platform channels are unavailable (e.g. headless tests)
      }
      */
      /*
      // Gene - Oct 3, 2026: Added .catchError to unawaited SystemSound and HapticFeedback calls to prevent unhandled async exceptions in headless test environments.
      try {
        SystemSound.play(SystemSoundType.alert).catchError((_) {});
        HapticFeedback.heavyImpact().catchError((_) {});
      } catch (_) {
        // Ignored when platform channels are unavailable (e.g. headless tests)
      }
      */
      // Gene - Oct 3, 2026: Trigger audible chime alert and haptics via SoundService for newly added or assigned job orders.
      SoundService.instance.playAlertSound().catchError((_) {});
    }
  }

  /// Dismisses active top banner alert
  void dismissAlert() {
    newJobAlert.value = null;
  }

  /// Pull scheduled jobs and the technician's activated history from the
  /// server and refresh the cache.
  ///
  /// With [initial] set, and only when the local database holds nothing yet, the screen is
  /// walked through the download indicator and a brief skeleton pass before
  /// the hydrated local rows are revealed.
  /*
  Future<void> fetchRemote({bool initial = false}) async {
    final showPhases = initial && allJobs.value.isEmpty;
    if (showPhases) loadPhase.value = DataLoadPhase.downloading;
    isRefreshing.value = true;
    try {
      // Gene - Nov, 28, 2026: In replicated mode, manual refresh reconnects PowerSync to force an immediate credential & stream pull; in REST mode, retry profile lookup if email is missing.
      if (PowerSyncService.instance.isInitialized &&
          PowerSyncService.instance.isReplicatedMode) {
        await PowerSyncService.instance.reconnect();
      } else {
        if ((technicianEmail.value?.trim().isEmpty ?? true)) {
          await AuthSignals.instance.refreshProfile();
          final refreshedEmail =
              AuthSignals.instance.currentUser.value?.email.trim() ?? '';
          if (refreshedEmail.isNotEmpty) {
            setTechnicianEmail(refreshedEmail);
          }
        }
        if (repository.syncWorker.pendingCount.value > 0) {
          await repository.syncWorker.syncPendingJobs();
        }
      }
      await repository.fetchRemoteJobs(technicianEmail: technicianEmail.value);
    } finally {
      isRefreshing.value = false;
      if (showPhases) {
        loadPhase.value = DataLoadPhase.skeleton;
        await Future<void>.delayed(const Duration(milliseconds: 900));
        loadPhase.value = DataLoadPhase.ready;
      }
    }
  }
  */
  // Gene - Nov, 29, 2026: Guard initial skeleton delay with a cancellable Timer and disposal check so pending 900ms timers cannot leak after dispose().
  Future<void> fetchRemote({bool initial = false}) async {
    if (_isDisposed) return;
    /*
    final showPhases = initial && allJobs.value.isEmpty;
    */
    // Gene - Dec, 6, 2026: skip the redundant downloading/skeleton pass when InitialSyncScreen already completed the first PowerSync sync
    final alreadySyncedReplicated = PowerSyncService.instance.isInitialized &&
        PowerSyncService.instance.isReplicatedMode &&
        PowerSyncService.instance.hasSynced;
    final showPhases =
        initial && allJobs.value.isEmpty && !alreadySyncedReplicated;
    if (showPhases) loadPhase.value = DataLoadPhase.downloading;
    isRefreshing.value = true;
    try {
      // Gene - Nov, 28, 2026: In replicated mode, manual refresh reconnects PowerSync to force an immediate credential & stream pull; in REST mode, retry profile lookup if email is missing.
      // Gene - Dec, 5, 2026: avoid tearing down the initial PowerSync connect already started by login/restore
      /*
      if (PowerSyncService.instance.isInitialized &&
          PowerSyncService.instance.isReplicatedMode) {
        await PowerSyncService.instance.reconnect();
      } else {
      */
      if (PowerSyncService.instance.isInitialized &&
          PowerSyncService.instance.isReplicatedMode) {
        if (initial) {
          await PowerSyncService.instance.connectIfConfigured();
        } else {
          await PowerSyncService.instance.reconnect();
        }
      } else {
        if ((technicianEmail.value?.trim().isEmpty ?? true)) {
          await AuthSignals.instance.refreshProfile();
          final refreshedEmail =
              AuthSignals.instance.currentUser.value?.email.trim() ?? '';
          if (refreshedEmail.isNotEmpty) {
            setTechnicianEmail(refreshedEmail);
          }
        }
        /*
        if (repository.syncWorker.pendingCount.value > 0) {
          await repository.syncWorker.syncPendingJobs();
        }
        */
        // Gene - Nov, 30, 2026: Refresh pendingCount from SQLite when a technician session is active so offline-queued job orders auto-flush on cold-start/sign-in without delaying unauthenticated fetch phases.
        if (technicianEmail.value?.trim().isNotEmpty == true) {
          await repository.syncWorker.refreshPendingCount();
        }
        if (repository.syncWorker.pendingCount.value > 0) {
          await repository.syncWorker.syncPendingJobs();
        }
      }
      await repository.fetchRemoteJobs(technicianEmail: technicianEmail.value);
    } catch (_) {
      if (!_isDisposed) rethrow;
    } finally {
      isRefreshing.value = false;
      if (showPhases) {
        if (_isDisposed) {
          loadPhase.value = DataLoadPhase.ready;
        } else {
          loadPhase.value = DataLoadPhase.skeleton;
          await _waitForSkeletonPhase();
          loadPhase.value = DataLoadPhase.ready;
        }
      }
    }
  }

  /// Mark a job Completed, stamping it with the signed-in technician so it
  /// appears in history. Already-completed jobs are left alone.
  /*
  Future<SyncResult?> completeJob(JobOrderDto job) async {
    if (job.isCompleted) return null;
    return repository.completeJob(job.id,
        technicianEmail: technicianEmail.value);
  }
  */
  // Gene - Nov, 30, 2026: Forward technician ID and name to repository.completeJob so active Start/Finish work timing is finalized and logged cleanly.
  Future<SyncResult?> completeJob(JobOrderDto job) async {
    /*
    if (job.isCompleted) return null;
    */
    // Gene - Dec, 8, 2026: skip completion for rescheduled or already-finished job orders
    if (job.isViewOnlyOrder) return null;
    // Gene - Dec, 14, 2026: reject JO completion when required fields are still missing
    final missing = job.missingCompletionFields();
    if (missing.isNotEmpty) {
      return SyncResult(
        success: false,
        message: 'Cannot complete job order. Missing: ${missing.join(', ')}.',
      );
    }
    return repository.completeJob(
      job.id,
      technicianEmail: technicianEmail.value,
      techId: _resolveTechId(),
      userName: _resolveTechName(),
    );
  }

  /// Mark a job Activated, stamping it with the signed-in technician so it
  /// appears in their history. Already-activated jobs are left alone.
  Future<void> activateJob(JobOrderDto job) async {
    /*
    if (job.isActivated) return;
    */
    // Gene - Dec, 8, 2026: skip activation for rescheduled or already-finished job orders
    if (job.isViewOnlyOrder) return;
    await repository.activateJob(job.id,
        technicianEmail: technicianEmail.value);
  }

  // Gene - Dec, 14, 2026: change job status with tech context and reload clock overlays
  Future<void> changeJobStatus(
    JobOrderDto job, {
    required JobStatus status,
    String? statusRemarks,
    String? techId,
  }) async {
    await repository.changeStatus(
      job.id,
      status: status,
      statusRemarks: statusRemarks,
      techId: _resolveTechId(techId),
      userName: _resolveTechName(),
      technicianEmail: technicianEmail.value,
    );
    _refreshClockOverlaysNow();
    await reloadFromLocal();
  }

  // Gene - Nov, 25, 2026: Start/Finish work timing actions on Job Orders; returns null when synced or a short warning when saved locally offline.
  // Gene - Nov, 26, 2026: Expose timingHistory DAO and resolve technician ID/name via shared helpers.
  WorkTimingHistoryDao? get timingHistory => repository.timingHistory;

  /*
  String _resolveTechId([String? override]) {
    final explicit = override?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final user = AuthSignals.instance.currentUser.value;
    if (user != null) {
      if (user.id > 0) return user.id.toString();
      if (user.email.trim().isNotEmpty) return user.email.trim();
    }
    final email = technicianEmail.value?.trim();
    if (email != null && email.isNotEmpty) return email;
    return '0';
  }
  */
  String _resolveTechId([String? override]) => resolveTimingUserId(
        override: override,
        fallbackEmail: technicianEmail.value,
      );

  String? _resolveTechName() =>
      resolveTimingUserName(fallbackEmail: technicianEmail.value);

  /*
  // Gene - Dec, 13, 2026: format 400, 403 NOT_ASSIGNED, and 404 timing API errors cleanly
  String _timingErrorMessage(
    ApiException e, {
    required String fallbackPrefix,
  }) {
    if (e.isNotAssigned) {
      return 'This job order is no longer assigned to your account.';
    }
    if (e.statusCode == 404) {
      return 'Job order was not found on the server.';
    }
    if (e.statusCode == 400) {
      return 'Could not sync timing: ${e.message}';
    }
    return '$fallbackPrefix · sync pending ($e)';
  }
  */

  // Gene - Dec, 13, 2026: delegate JO start, finish, and cancel timing to v15 work_clock_sessions
  Future<String?> startJob(
    JobOrderDto job, {
    String? techId,
    bool hasOtherActiveOrder = false,
    String? startNotes,
  }) async {
    if (!job.canActivate) {
      /*
      return job.isRescheduledOrder
          ? 'Rescheduled job orders are view-only.'
          : 'Completed job orders cannot be started.';
      */
      // Gene - Dec, 14, 2026: show specific message when trying to start a Failed job
      return job.isRescheduledOrder
          ? 'Rescheduled job orders are view-only.'
          : (job.isFailed
              ? 'Failed job orders cannot be started.'
              : 'Completed job orders cannot be started.');
    }
    if (job.id <= 0) {
      return 'Could not start clock: invalid job order ID.';
    }
    if (busyTimingJobIds.value.contains(job.id)) return null;
    final currentActive = activeStartedJob.value;
    final hasOtherBusyStart = busyTimingJobIds.value.any((id) => id != job.id);
    if (hasOtherActiveOrder ||
        hasOtherBusyStart ||
        (currentActive != null && currentActive.id != job.id)) {
      return 'Finish the active order before starting another.';
    }
    busyTimingJobIds.value = {...busyTimingJobIds.value, job.id};
    try {
      final parsedExplicitUid = int.tryParse(techId?.trim() ?? '');
      final res = await workClocks.startClock(
        entityType: WorkClockEntityType.jobOrder,
        entityId: job.id,
        startNotes: startNotes,
        userId: parsedExplicitUid,
        orderReference: job.ticketNumber,
        customerName: job.customerName,
      );
      if (res.isNotAssigned) {
        markJobNotAssigned(job.id);
      }
      _refreshClockOverlaysNow();
      return res.error;
    } finally {
      busyTimingJobIds.value = {...busyTimingJobIds.value}..remove(job.id);
    }
  }

  Future<String?> finishJob(
    JobOrderDto job, {
    String? techId,
    String? stopNotes,
    String? pauseReason,
  }) async {
    if (job.id <= 0) {
      return 'Could not stop clock: invalid job order ID.';
    }
    if (busyTimingJobIds.value.contains(job.id)) return null;
    busyTimingJobIds.value = {...busyTimingJobIds.value, job.id};
    try {
      final parsedExplicitUid = int.tryParse(techId?.trim() ?? '');
      final res = await workClocks.stopActiveClockForOrder(
        entityType: WorkClockEntityType.jobOrder,
        entityId: job.id,
        stopNotes: stopNotes,
        pauseReason: pauseReason,
        userId: parsedExplicitUid,
      );
      if (res.isNotAssigned) {
        markJobNotAssigned(job.id);
      }
      _refreshClockOverlaysNow();
      return res.error;
    } finally {
      busyTimingJobIds.value = {...busyTimingJobIds.value}..remove(job.id);
    }
  }

  Future<String?> cancelJobClock(
    JobOrderDto job, {
    required String sessionUid,
    String? stopNotes,
    String? pauseReason,
  }) async {
    if (busyTimingJobIds.value.contains(job.id)) return null;
    busyTimingJobIds.value = {...busyTimingJobIds.value, job.id};
    try {
      final res = await workClocks.cancelClock(
        sessionUid: sessionUid,
        entityType: WorkClockEntityType.jobOrder,
        entityId: job.id,
        stopNotes: stopNotes,
        pauseReason: pauseReason,
      );
      _refreshClockOverlaysNow();
      return res.error;
    } finally {
      busyTimingJobIds.value = {...busyTimingJobIds.value}..remove(job.id);
    }
  }
  /*
  // Gene - Nov, 26, 2026: Guard startJob against starting a second Job Order while another Job Order or Service Order is already active.
  Future<String?> startJob(
    JobOrderDto job, {
    String? techId,
    bool hasOtherActiveOrder = false,
  }) async {
    // Gene - Dec, 8, 2026: block starting rescheduled or completed jobs at the signal layer
    if (!job.canActivate) {
      /*
      return job.isRescheduledOrder
          ? 'Rescheduled job orders are view-only.'
          : 'Completed job orders cannot be started.';
      */
      // Gene - Dec, 14, 2026: show specific message when trying to start a Failed job
      return job.isRescheduledOrder
          ? 'Rescheduled job orders are view-only.'
          : (job.isFailed
              ? 'Failed job orders cannot be started.'
              : 'Completed job orders cannot be started.');
    }
    if (busyTimingJobIds.value.contains(job.id)) return null;
    final currentActive = activeStartedJob.value;
    /*
    if (hasOtherActiveOrder ||
        (currentActive != null && currentActive.id != job.id)) {
      return 'Finish the active order before starting another.';
    }
    */
    // Gene - Nov, 28, 2026: Also block rapid concurrent Start taps on another Job Order while an in-flight startJob DAO write is still pending.
    final hasOtherBusyStart = busyTimingJobIds.value.any((id) => id != job.id);
    if (hasOtherActiveOrder ||
        hasOtherBusyStart ||
        (currentActive != null && currentActive.id != job.id)) {
      return 'Finish the active order before starting another.';
    }
    busyTimingJobIds.value = {...busyTimingJobIds.value, job.id};
    try {
      /*
      await repository.startJobTiming(job.id, techId: _resolveTechId(techId));
      */
      // Gene - Nov, 26, 2026: Forward userName to startJobTiming for timing history attribution.
      await repository.startJobTiming(
        job.id,
        techId: _resolveTechId(techId),
        userName: _resolveTechName(),
      );
      return null;
    } on ApiException catch (e) {
      return _timingErrorMessage(e, fallbackPrefix: 'Started locally');
    } catch (e) {
      return 'Started locally · sync pending ($e)';
    } finally {
      busyTimingJobIds.value = {...busyTimingJobIds.value}..remove(job.id);
    }
  }

  Future<String?> finishJob(JobOrderDto job, {String? techId}) async {
    if (busyTimingJobIds.value.contains(job.id)) return null;
    busyTimingJobIds.value = {...busyTimingJobIds.value, job.id};
    try {
      /*
      await repository.finishJobTiming(job, techId: _resolveTechId(techId));
      */
      // Gene - Nov, 26, 2026: Forward userName to finishJobTiming for timing history attribution.
      await repository.finishJobTiming(
        job,
        techId: _resolveTechId(techId),
        userName: _resolveTechName(),
      );
      return null;
    } on ApiException catch (e) {
      return _timingErrorMessage(e, fallbackPrefix: 'Finished locally');
    } catch (e) {
      return 'Finished locally · sync pending ($e)';
    } finally {
      busyTimingJobIds.value = {...busyTimingJobIds.value}..remove(job.id);
    }
  }
  */

  /// Update tab filter
  void setFilter(String filter) {
    activeFilter.value = filter;
  }

  /// Update search keyword
  void setSearch(String query) {
    searchQuery.value = query;
  }

  /// The signed-in technician's email, which scopes the job history.
  /*
  void setTechnicianEmail(String? email) {
    if (technicianEmail.value != email) {
      _hasInitialSnapshot = false;
      _knownJobIds.clear();
      _myAssignedJobIds.clear();
      newJobAlert.value = null;
    }
    technicianEmail.value = email;
  }
  */
  // Gene - Nov, 20, 2026: Restore and scope persisted read job IDs whenever the normalized technician email changes.
  void setTechnicianEmail(String? email) {
    final previousNormalized = technicianEmail.value?.trim().toLowerCase();
    final nextNormalized = email?.trim().toLowerCase();
    if (technicianEmail.value != email) {
      _hasInitialSnapshot = false;
      _knownJobIds.clear();
      _myAssignedJobIds.clear();
      newJobAlert.value = null;
    }
    technicianEmail.value = email;
    if (previousNormalized != nextNormalized) {
      if (previousNormalized != null && previousNormalized.isNotEmpty) {
        readJobIds.value = <int>{};
      }
      if (nextNormalized == null || nextNormalized.isEmpty) {
        _readLoadEpoch++;
      } else {
        unawaited(restoreReadIds());
      }
    }
  }

  /// Apply a date window. [start] and [end] (inclusive dates) are only used
  /// for [HistoryRange.custom].
  void setHistoryRange(HistoryRange range, {DateTime? start, DateTime? end}) {
    if (range == HistoryRange.custom) {
      historyRangeStart.value =
          start == null ? null : DateTime(start.year, start.month, start.day);
      historyRangeEnd.value =
          end == null ? null : DateTime(end.year, end.month, end.day);
    }
    historyRange.value = range;
  }

  /// Restrict the history to one city, or null for every area.
  void setHistoryCity(String? city) {
    historyCity.value = (city == null || city.trim().isEmpty) ? null : city;
  }

  /// Restrict the history to one status, or all history.
  void setHistoryStatus(HistoryStatusFilter status) {
    historyStatus.value = status;
  }

  void clearHistoryFilters() {
    historyStatus.value = HistoryStatusFilter.all;
    historyRange.value = HistoryRange.all;
    historyRangeStart.value = null;
    historyRangeEnd.value = null;
    historyCity.value = null;
    historySearch.value = '';
  }

  void setHistorySearch(String query) {
    historySearch.value = query;
  }

  /// Must be awaited: the database stream subscription has to be fully torn down
  /// before the database can be closed, otherwise close() blocks forever.
  /*
  Future<void> dispose() async {
    await _driftSubscription?.cancel();
    _driftSubscription = null;
  }
  */
  // Gene - Nov, 29, 2026: Mark disposed and cancel any pending skeleton-phase timer during teardown.
  Future<void> dispose() async {
    _isDisposed = true;
    _cancelSkeletonPhaseTimer();
    _disposeClockOverlayEffect?.call();
    _disposeClockOverlayEffect = null;
    if (_ownsWorkClocks) {
      await workClocks.dispose();
    }
    await _driftSubscription?.cancel();
    _driftSubscription = null;
  }
}
