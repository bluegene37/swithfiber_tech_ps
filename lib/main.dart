/*
import 'dart:async';
*/
// Gene - Nov, 28, 2026: Restored dart:async unawaited and wired v12 LookupsSyncService, SyncConflictsSignals, BackgroundSyncService, and non-destructive 401 reauth.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:tracelet/tracelet.dart' as tl;
import 'core/database/app_database.dart';
import 'core/database/daos/pending_attachments_dao.dart';
import 'core/network/api_client.dart';
import 'core/network/network_connectivity_service.dart';
/*
import 'core/storage/secure_storage_service.dart';
*/
// Gene - Dec, 11, 2026: API base URL is now restored through AppEnvironment
// Gene - Dec, 13, 2026: attach offline used_ports + live availability dependencies to PortAvailabilityService
import 'core/services/port_availability_service.dart';
import 'core/sync/background_sync_service.dart';
import 'core/sync/lookups_sync_service.dart';
import 'core/sync/powersync_service.dart';
import 'core/theme/app_theme.dart';
// Gene - Dec, 11, 2026: import environment detector and staging banner widget
import 'core/utils/app_environment.dart';
import 'core/widgets/staging_environment_banner.dart';
import 'features/auth/screens/login_screen.dart';
// Gene - Dec, 6, 2026: import post-switch sync gate screen and user model for per-account keys
import 'features/auth/models/user_model.dart';
import 'features/auth/screens/initial_sync_screen.dart';
// Gene - Dec, 13, 2026: import AuthService to wire proactive session refresh
import 'features/auth/services/auth_service.dart';
import 'features/auth/signals/auth_signals.dart';
import 'features/catalogs/services/catalog_service.dart';
import 'features/diagnostics/signals/sync_conflicts_signals.dart';
import 'features/gps_tracking/models/gps_models.dart';
import 'features/gps_tracking/services/gps_tracking_service.dart';
import 'features/jobs/repositories/job_repository.dart';
import 'features/jobs/signals/jobs_signals.dart';
import 'features/lcp_nap/repositories/lcp_nap_repository.dart';
import 'features/lcp_nap/signals/lcp_nap_signals.dart';
import 'features/service_orders/signals/service_orders_signals.dart';
import 'features/settings/signals/settings_signals.dart';
import 'features/shell/technician_shell.dart';
import 'features/splash/screens/splash_screen.dart';
// Gene - Dec, 13, 2026: import v14 TeamsSignals for team/work-assignment queries and UI
import 'features/teams/signals/teams_signals.dart';
// Gene - Dec, 13, 2026: import shared v15 WorkClockRepository and WorkClockSignals
import 'features/work_clocks/repositories/work_clock_repository.dart';
import 'features/work_clocks/signals/work_clock_signals.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Open the PowerSync database (the app's only local store) and the
  //    DAOs over it. Cloud sync is joined later, only when a PowerSync token
  //    has been configured; the REST API remains the sync transport until
  //    then (see powersync_schema.dart).
  // Gene - Nov, 28, 2026: Wipe orphaned Keychain/backup credentials on genuine fresh install before initializing PowerSync and session restore.
  await PowerSyncService.clearStaleCredentialsOnFreshInstall();
  final powerSync = PowerSyncService.instance;
  await powerSync.initialize();
  final database = AppDatabase(powerSync.db);
  // Gene - Nov, 27, 2026: Only prune sample seed rows in local-only mode so replicated PowerSync mode never queues deletes against real server IDs.
  if (!powerSync.isReplicatedMode) {
    await database.jobOrdersDao.deleteSampleJobs();
    await database.lcpNapLocationsDao.deleteSampleLocations();
  }
  /*
  final jobRepository =
      JobRepository(database.jobOrdersDao, errorLog: database.syncErrorLogsDao);
  final lcpNapRepository = LcpNapRepository(database.lcpNapLocationsDao);
  // Gene - Nov, 23, 2026: Pass SyncErrorLogsDao into ServiceOrdersSignals so refused repair uploads are logged.
  final serviceOrdersSignals = ServiceOrdersSignals(
    dao: database.serviceOrdersDao,
    errorLog: database.syncErrorLogsDao,
  );
  */
  // Gene - Nov, 28, 2026: Attach SQLite LookupsDao for offline-first catalog reads and wire v12 transactional photo/conflict/ID-map dependencies.
  CatalogService.instance.attachLookupsDao(database.lookupsDao);
  // Gene - Dec, 11, 2026: attach local preferences/lookups DAOs and restore Staging/Live toggle from SQLite
  AppEnvironment.instance.attachDatabase(
    preferencesDao: database.appPreferencesDao,
    lookupsDao: database.lookupsDao,
  );
  await AppEnvironment.instance.restoreMode();
  final authSignals = AuthSignals.instance;
  // Gene - Dec, 13, 2026: share one AuthService instance so proactive <15m refresh stays single-flight across API, PowerSync, and lookups
  final authService = AuthService(
    onSessionRefreshed: (updatedUser) {
      authSignals.applyGatewaySessionMetadata(
        numericUserId: updatedUser.numericUserId,
        teams: updatedUser.teams,
      );
    },
  );
  // Gene - Dec, 13, 2026: create TeamsSignals from v14 teams/team_members/work_assignments/users tables
  final teamsSignals = TeamsSignals(database.teamsDao, authSignals);
  final lookupsSyncService = LookupsSyncService(
    lookupsDao: database.lookupsDao,
    authService: authService,
    onUnauthorized: () {
      authSignals.requireReauth(
        reason: 'Your session expired. Sign in to refresh offline catalogs.',
      );
    },
  );
  // Gene - Dec, 13, 2026: attach SQLite DB and lookups refresh service for offline/online port availability
  PortAvailabilityService.instance.attach(
    database: database,
    lookupsSyncService: lookupsSyncService,
    authService: authService,
  );
  final syncConflictsSignals = SyncConflictsSignals(
    database.syncConflictsDao,
    pendingAttachmentsDao: database.pendingAttachmentsDao,
  );

  /*
  // Gene - Nov, 26, 2026: Wire WorkTimingHistoryDao into JobRepository and ServiceOrdersSignals.
  final jobRepository = JobRepository(
    database.jobOrdersDao,
    errorLog: database.syncErrorLogsDao,
    timingHistory: database.workTimingHistoryDao,
  );
  final lcpNapRepository = LcpNapRepository(database.lcpNapLocationsDao);
  final serviceOrdersSignals = ServiceOrdersSignals(
    dao: database.serviceOrdersDao,
    errorLog: database.syncErrorLogsDao,
    timingHistory: database.workTimingHistoryDao,
  );
  */
  // Gene - Dec, 13, 2026: create shared WorkClockRepository and WorkClockSignals for v15 work_clock_sessions
  final workClockRepository = WorkClockRepository(
    database.workClockSessionsDao,
    authService: authService,
  );
  final workClockSignals = WorkClockSignals(
    workClockRepository,
    authSignals: authSignals,
    onClockEvent: ({
      required bool started,
      required String entityType,
      required int entityId,
      int? serverId,
    }) {
      unawaited(
        GpsTrackingService.instance.recordEventPin(
          activityState:
              started ? GpsActivityState.onSite : GpsActivityState.idle,
          entityType: entityType,
          entityId: entityId,
          workClockServerId: serverId,
        ),
      );
    },
  );
  final jobRepository = JobRepository(
    database.jobOrdersDao,
    errorLog: database.syncErrorLogsDao,
    timingHistory: database.workTimingHistoryDao,
    pendingAttachments: database.pendingAttachmentsDao,
    runInTransaction: database.writeTransaction,
    workClocks: workClockRepository,
  );
  final lcpNapRepository = LcpNapRepository(
    database.lcpNapLocationsDao,
    null,
    null,
    database.pendingAttachmentsDao,
    database.writeTransaction,
  );
  /*
  final serviceOrdersSignals = ServiceOrdersSignals(
    dao: database.serviceOrdersDao,
    errorLog: database.syncErrorLogsDao,
    timingHistory: database.workTimingHistoryDao,
    pendingAttachments: database.pendingAttachmentsDao,
    runInTransaction: database.writeTransaction,
  );
  */
  // Gene - Dec, 13, 2026: pass teamsSignals and workClockSignals into ServiceOrdersSignals for v14/v15 support
  final serviceOrdersSignals = ServiceOrdersSignals(
    dao: database.serviceOrdersDao,
    errorLog: database.syncErrorLogsDao,
    timingHistory: database.workTimingHistoryDao,
    pendingAttachments: database.pendingAttachmentsDao,
    runInTransaction: database.writeTransaction,
    teamsSignals: teamsSignals,
    workClockSignals: workClockSignals,
  );

  // Gene - Nov, 28, 2026: Wire v12 DAOs and non-destructive 401 reauth callback into PowerSync connector.
  powerSync.setUploadHooks(
    errorLog: database.syncErrorLogsDao,
    pendingAttachments: database.pendingAttachmentsDao,
    syncConflicts: database.syncConflictsDao,
    localIdMap: database.localIdMapDao,
    authService: authService,
    onEntityUploaded: (table, entityId) {
      switch (table) {
        case 'job_orders':
          jobRepository.clearImagesCache(entityId);
          break;
        case 'service_orders':
          serviceOrdersSignals.clearImagesCache(entityId);
          break;
        case 'lcp_nap_locations':
          lcpNapRepository.invalidateImagesCache(entityId);
          break;
      }
    },
    onUnauthorized: () {
      authSignals.requireReauth(
        reason:
            'Your sync session expired. Sign in to resume uploading offline changes.',
      );
    },
  );

  // 2. Initialize Signals State Layer
  /*
  final jobsSignals = JobsSignals(jobRepository);
  */
  // Gene - Dec, 13, 2026: pass teamsSignals and workClockSignals into JobsSignals for v14/v15 support
  final jobsSignals = JobsSignals(
    jobRepository,
    teamsSignals: teamsSignals,
    workClockSignals: workClockSignals,
  );
  final lcpNapSignals = LcpNapSignals(lcpNapRepository);

  // 3. Apply the technician's configured API base URL before any request is
  //    made, otherwise a URL saved in Settings is silently ignored after a
  //    restart and the app falls back to the compiled-in default.
  /*
  ApiClient.instance
      .setBaseUrl(await SecureStorageService.instance.getBaseUrl());
  // Gene - Dec, 11, 2026: load saved PowerSync endpoint and gateway overrides for the staging banner
  await AppEnvironment.instance.refreshFromStorage();
  */
  // Gene - Dec, 11, 2026: load saved environment overrides and apply active Staging/Live API URL
  await AppEnvironment.instance.refreshFromStorage();
  ApiClient.instance.setBaseUrl(
    AppEnvironment.instance.activeApiUrl,
    notifyEnvironment: false,
  );

  // 4. Connect API client proactive refresh and 401 callback to non-destructive in-place reauth (never wipe SQLite on 401).
  // Gene - Dec, 13, 2026: wire proactive <15m token refresh before requests and on 401 retry
  ApiClient.instance.onRefreshToken = ({bool force = false}) async {
    if (!authSignals.isAuthenticated.value) return false;
    final result = await authService.refreshSessionIfExpiringSoon(force: force);
    return result != null && result.sessionToken.trim().isNotEmpty;
  };
  ApiClient.instance.onUnauthorized = () {
    /*
    authSignals.logout(
      reason: 'Your session expired. Please sign in again.',
    );
    */
    authSignals.requireReauth(
      reason: 'Your session expired. Sign in to continue syncing.',
    );
  };

  // 5. Restore display preferences and the active technician session
  await SettingsSignals.instance.restore();
  await GpsTrackingService.instance.initialize();
  await authSignals.restoreSession();

  // 6. Initialize OS connectivity monitoring, best-effort background sync, and cached lookups refresh.
  NetworkConnectivityService.instance.initialize();
  NetworkConnectivityService.instance.addOnlineListener(() {
    /*
    if (authSignals.isAuthenticated.value) {
    */
    // Gene - Dec, 20, 2026: skip reconnect refresh when session expired until the user signs in
    if (authSignals.isAuthenticated.value &&
        !authSignals.reauthRequired.value) {
      // Gene - Dec, 13, 2026: proactively refresh session on connectivity restore before syncing lookups
      unawaited(authService.refreshSessionIfExpiringSoon());
      unawaited(lookupsSyncService.sync());
      unawaited(GpsTrackingService.instance.flushQueue());
    }
  });
  if (authSignals.isAuthenticated.value) {
    unawaited(lookupsSyncService.sync());
  }
  unawaited(BackgroundSyncService.initializeAndRegister());
  // Gene - Dec, 19, 2026: register tracelet headless callback so location pings keep queuing with no UI
  if (!kIsWeb &&
      (Platform.isAndroid || Platform.isIOS) &&
      !Platform.environment.containsKey('FLUTTER_TEST')) {
    unawaited(tl.Tracelet.registerHeadlessTask(traceletHeadlessTask));
  }

  runApp(
    SwitchFiberTechApp(
      authSignals: authSignals,
      jobsSignals: jobsSignals,
      lcpNapSignals: lcpNapSignals,
      serviceOrdersSignals: serviceOrdersSignals,
      syncConflictsSignals: syncConflictsSignals,
      lookupsSyncService: lookupsSyncService,
      pendingAttachmentsDao: database.pendingAttachmentsDao,
      teamsSignals: teamsSignals,
      workClockSignals: workClockSignals,
      showSplash: true,
    ),
  );
}

class SwitchFiberTechApp extends StatelessWidget {
  final AuthSignals authSignals;
  final JobsSignals jobsSignals;
  final LcpNapSignals lcpNapSignals;
  final ServiceOrdersSignals? serviceOrdersSignals;
  final SyncConflictsSignals? syncConflictsSignals;
  final LookupsSyncService? lookupsSyncService;
  final PendingAttachmentsDao? pendingAttachmentsDao;
  final TeamsSignals? teamsSignals;
  final WorkClockSignals? workClockSignals;
  final bool showSplash;
  // Gene - Dec, 6, 2026: allow tests to shorten the initial sync gate timeout
  final Duration initialSyncSoftTimeout;

  const SwitchFiberTechApp({
    super.key,
    required this.authSignals,
    required this.jobsSignals,
    required this.lcpNapSignals,
    this.serviceOrdersSignals,
    this.syncConflictsSignals,
    this.lookupsSyncService,
    this.pendingAttachmentsDao,
    this.teamsSignals,
    this.workClockSignals,
    this.showSplash = true,
    this.initialSyncSoftTimeout = const Duration(seconds: 20),
  });

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        /*
        return MaterialApp(
          // Gene - Oct 08, 2026: Updated MaterialApp title from 'Switch Fiber Tech' to 'SwitchFiber Tech'
          // title: 'Switch Fiber Tech',
          // Gene - Oct 09, 2026: Updated MaterialApp title to 'SF Tech' to match installed app label
          // title: 'SwitchFiber Tech',
          title: 'SF Tech',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: SettingsSignals.instance.themeMode.value,
          home: _RootView(
            authSignals: authSignals,
            jobsSignals: jobsSignals,
            lcpNapSignals: lcpNapSignals,
            serviceOrdersSignals: serviceOrdersSignals,
            syncConflictsSignals: syncConflictsSignals,
            lookupsSyncService: lookupsSyncService,
            pendingAttachmentsDao: pendingAttachmentsDao,
            showSplash: showSplash,
            initialSyncSoftTimeout: initialSyncSoftTimeout,
          ),
        );
        */
        // Gene - Dec, 11, 2026: wrap MaterialApp routes with StagingEnvironmentBanner when pointing at non-production hosts
        return MaterialApp(
          title: 'SF Tech',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: SettingsSignals.instance.themeMode.value,
          builder: (context, child) {
            if (child == null) return const SizedBox.shrink();
            return StagingEnvironmentBanner(child: child);
          },
          home: _RootView(
            authSignals: authSignals,
            jobsSignals: jobsSignals,
            lcpNapSignals: lcpNapSignals,
            serviceOrdersSignals: serviceOrdersSignals,
            syncConflictsSignals: syncConflictsSignals,
            lookupsSyncService: lookupsSyncService,
            pendingAttachmentsDao: pendingAttachmentsDao,
            teamsSignals: teamsSignals,
            workClockSignals: workClockSignals,
            showSplash: showSplash,
            initialSyncSoftTimeout: initialSyncSoftTimeout,
          ),
        );
      },
    );
  }
}

/// Root view that keeps authentication state as the single source of truth for
/// which screen is shown.
///
/// The splash is a one-shot gate in front of this; once it completes, the tree
/// below reacts to [AuthSignals.isAuthenticated], so signing in or signing out
/// swaps the screen without any imperative navigation.
class _RootView extends StatefulWidget {
  final AuthSignals authSignals;
  final JobsSignals jobsSignals;
  final LcpNapSignals lcpNapSignals;
  final ServiceOrdersSignals? serviceOrdersSignals;
  final SyncConflictsSignals? syncConflictsSignals;
  final LookupsSyncService? lookupsSyncService;
  final PendingAttachmentsDao? pendingAttachmentsDao;
  final TeamsSignals? teamsSignals;
  final WorkClockSignals? workClockSignals;
  final bool showSplash;
  final Duration initialSyncSoftTimeout;

  const _RootView({
    required this.authSignals,
    required this.jobsSignals,
    required this.lcpNapSignals,
    this.serviceOrdersSignals,
    this.syncConflictsSignals,
    this.lookupsSyncService,
    this.pendingAttachmentsDao,
    this.teamsSignals,
    this.workClockSignals,
    required this.showSplash,
    required this.initialSyncSoftTimeout,
  });

  @override
  State<_RootView> createState() => _RootViewState();
}

class _RootViewState extends State<_RootView> {
  late bool _splashComplete = !widget.showSplash;
  // Gene - Dec, 6, 2026: remember if the technician chose to continue in background or completed initial sync for the current account
  String? _dismissedInitialSyncUserKey;
  String? _completedInitialSyncUserKey;

  String _accountKey(UserModel user) {
    if (user.id > 0) return 'id:${user.id}';
    return 'email:${user.email.trim().toLowerCase()}';
  }

  /*
  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 400),
      child: !_splashComplete
          ? SplashScreen(
              onComplete: () {
                if (mounted) setState(() => _splashComplete = true);
              },
            )
          : SignalBuilder(
              builder: (context) {
                final authenticated = widget.authSignals.isAuthenticated.value;
                if (!authenticated) {
                  return const LoginScreen();
                }
                return TechnicianShell(
                  authSignals: widget.authSignals,
                  jobsSignals: widget.jobsSignals,
                  lcpNapSignals: widget.lcpNapSignals,
                  serviceOrdersSignals: widget.serviceOrdersSignals,
                  syncConflictsSignals: widget.syncConflictsSignals,
                  lookupsSyncService: widget.lookupsSyncService,
                  pendingAttachmentsDao: widget.pendingAttachmentsDao,
                );
              },
            ),
    );
  }
  */
  // Gene - Dec, 6, 2026: wait for PowerSync initial download after login or account switch before entering TechnicianShell
  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      child: !_splashComplete
          ? SplashScreen(
              onComplete: () {
                if (mounted) setState(() => _splashComplete = true);
              },
            )
          : SignalBuilder(
              builder: (context) {
                final user = widget.authSignals.currentUser.value;
                if (user == null) {
                  _dismissedInitialSyncUserKey = null;
                  _completedInitialSyncUserKey = null;
                  return const LoginScreen();
                }

                final accountKey = _accountKey(user);
                final powerSync = PowerSyncService.instance;
                final needsInitialSync = powerSync.isInitialized &&
                    powerSync.isReplicatedMode &&
                    !powerSync.hasSynced &&
                    _dismissedInitialSyncUserKey != accountKey &&
                    _completedInitialSyncUserKey != accountKey;

                if (needsInitialSync) {
                  return InitialSyncScreen(
                    key: ValueKey('initial_sync_$accountKey'),
                    authSignals: widget.authSignals,
                    jobsSignals: widget.jobsSignals,
                    lcpNapSignals: widget.lcpNapSignals,
                    serviceOrdersSignals: widget.serviceOrdersSignals,
                    lookupsSyncService: widget.lookupsSyncService,
                    softTimeout: widget.initialSyncSoftTimeout,
                    onSyncComplete: () {
                      if (mounted) {
                        setState(() {
                          _completedInitialSyncUserKey = accountKey;
                        });
                      }
                    },
                    onContinueInBackground: () {
                      if (mounted) {
                        setState(() {
                          _dismissedInitialSyncUserKey = accountKey;
                        });
                      }
                    },
                  );
                }

                return TechnicianShell(
                  key: ValueKey('tech_shell_$accountKey'),
                  authSignals: widget.authSignals,
                  jobsSignals: widget.jobsSignals,
                  lcpNapSignals: widget.lcpNapSignals,
                  serviceOrdersSignals: widget.serviceOrdersSignals,
                  syncConflictsSignals: widget.syncConflictsSignals,
                  lookupsSyncService: widget.lookupsSyncService,
                  pendingAttachmentsDao: widget.pendingAttachmentsDao,
                  teamsSignals: widget.teamsSignals,
                  workClockSignals: widget.workClockSignals,
                );
              },
            ),
    );
  }
}
