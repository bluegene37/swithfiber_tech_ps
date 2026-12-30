// Gene - Nov, 28, 2026: Added dart:async and dart:io for fresh-install marker detection and serialized PowerSync connection transitions.
import 'dart:async';
import 'dart:io';

// Gene - Dec, 5, 2026: expose visibleForTesting for PowerSyncService reset helper
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/daos/local_id_map_dao.dart';
import 'package:swithfiber_tech_ps/core/database/daos/pending_attachments_dao.dart';
import 'package:swithfiber_tech_ps/core/database/daos/sync_conflicts_dao.dart';
import 'package:swithfiber_tech_ps/core/database/daos/sync_error_logs_dao.dart';
// Gene - Dec, 8, 2026: import local caches so sign-out or account switch clears all subscriber PII
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/photo_storage_service.dart';
import 'package:swithfiber_tech_ps/core/services/remote_photo_cache_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
// Gene - Dec, 11, 2026: keep selected environment mode in SQLite across local-only clears
import 'package:swithfiber_tech_ps/core/utils/app_environment.dart';
import 'package:swithfiber_tech_ps/features/auth/services/auth_service.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';

/// Singleton owning the PowerSync client database: the app's only local
/// store. Opens it on [activePowerSyncSchema] and, when a PowerSync endpoint
/// has been configured, joins the self-hosted PowerSync sync connection.
class PowerSyncService {
  PowerSyncService._();
  static final PowerSyncService instance = PowerSyncService._();

  PowerSyncDatabase? _db;
  SwitchFiberBackendConnector? _connector;
  // Gene - Nov, 27, 2026: Track replicated mode, statusStream, upload hooks, and ps_crud counts for live PowerSync sync.
  bool _replicatedMode = false;
  // Gene - Nov, 28, 2026: Serialize connect/reconnect/disconnect transitions and detect fresh installs whose OS Keychain/backup survived uninstall.
  /*
  Future<void>? _pendingConnectionOp;
  */
  // Gene - Dec, 13, 2026: allow serialized connection ops to return a typed result
  Future<dynamic>? _pendingConnectionOp;
  // Gene - Dec, 6, 2026: track active connect requests so connectIfConfigured doesn't tear down a fresh sync isolate before statusStream flips connecting=true
  bool _connectionRequested = false;
  /*
  // Gene - Dec, 6, 2026: keep non-auto-subscribed assigned JO/SO streams open for the whole session so Rescheduled and done items sync without toggling Show done jobs
  static const List<String> assignedOrderStreams = <String>[
    'assigned_job_orders_history',
    'assigned_service_orders_history',
  ];
  final Map<String, SyncStreamSubscription> _sessionStreamSubscriptions =
      <String, SyncStreamSubscription>{};
  */
  /*
  // Gene - Dec, 13, 2026: restore on-demand history streams (15m TTL) instead of always-on session subscriptions
  static const List<String> historyStreamNames = <String>[
    'assigned_job_orders_history',
    'assigned_service_orders_history',
  ];
  */
  // Gene - Dec, 15, 2026: keep assigned JO/SO streams subscribed for the session so older Scheduled and Rescheduled orders load right after login
  static const List<String> assignedOrderStreams = <String>[
    'assigned_job_orders_history',
    'assigned_service_orders_history',
  ];
  final Map<String, SyncStreamSubscription> _sessionStreamSubscriptions =
      <String, SyncStreamSubscription>{};
  static const String installMarkerFilename = '.switchfiber_install_marker';

  /// Clears orphaned iOS Keychain / Android backup credentials on a genuinely fresh install,
  /// while preserving sessions for existing upgrades that already have a local DB file.
  static Future<void> clearStaleCredentialsOnFreshInstall({
    Directory? supportDir,
    SecureStorageService? storage,
  }) async {
    try {
      final dir = supportDir ?? await getApplicationSupportDirectory();
      final marker = File(join(dir.path, installMarkerFilename));
      if (marker.existsSync()) return;

      /*
      final hasLegacyDb =
          File(join(dir.path, 'switchfiber_powersync.db')).existsSync() ||
              File(join(dir.path, 'switchfiber_powersync_v11.db')).existsSync();
      */
      // Gene - Nov, 28, 2026: Preserve sessions across upgrades from v10/v11/v12 local databases while wiping orphaned Keychain credentials on fresh install.
      final hasLegacyDb = File(join(dir.path, 'switchfiber_powersync.db'))
              .existsSync() ||
          File(join(dir.path, 'switchfiber_powersync_v11.db')).existsSync() ||
          File(join(dir.path, 'switchfiber_powersync_v12.db')).existsSync();

      if (!hasLegacyDb) {
        final secureStorage = storage ?? SecureStorageService.instance;
        await secureStorage.clearCredentials();
      }

      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      await marker.writeAsString(DateTime.now().toUtc().toIso8601String());
    } catch (_) {
      // Never block startup on file/keychain housekeeping.
    }
  }

  PowerSyncDatabase get db {
    final database = _db;
    if (database == null) {
      throw StateError(
        'PowerSyncDatabase has not been initialized. Call initialize() first.',
      );
    }
    return database;
  }

  bool get isInitialized => _db != null;

  bool get isReplicatedMode => _replicatedMode;

  /// Whether the cloud sync connection is currently open.
  bool get isConnected => _db?.connected ?? false;

  // Gene - Dec, 5, 2026: optional test status override so SettingsScreen diagnostic UI can be pumped without starting live sync
  @visibleForTesting
  SyncStatus? statusOverrideForTesting;

  /*
  Stream<SyncStatus>? get statusStream => _db?.statusStream;

  SyncStatus? get currentStatus => statusOverrideForTesting ?? _db?.currentStatus;
  */
  // Gene - Dec, 6, 2026: expose hasSynced, waitForFirstSync, and a test status stream override for the post-switch download gate
  @visibleForTesting
  Stream<SyncStatus>? statusStreamOverrideForTesting;

  Stream<SyncStatus>? get statusStream =>
      statusStreamOverrideForTesting ?? _db?.statusStream;

  SyncStatus? get currentStatus =>
      statusOverrideForTesting ?? _db?.currentStatus;

  /*
  bool get hasSynced => currentStatus?.hasSynced == true;

  Future<void> waitForFirstSync({StreamPriority? priority}) async {
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return;

    bool matches(SyncStatus status) {
      if (priority == null) {
        return status.hasSynced == true;
      }
      return status.statusForPriority(priority).hasSynced == true;
    }

    final current = currentStatus;
    if (current != null && matches(current)) return;

    final overrideStream = statusStreamOverrideForTesting;
    if (overrideStream != null) {
      await overrideStream.firstWhere(matches);
      return;
    }

    await database.waitForFirstSync(priority: priority);
  }
  */
  /*
  // Gene - Dec, 6, 2026: require subscribed assigned JO/SO streams to finish their first sync before marking account sync ready
  bool isStatusSynced(SyncStatus? status) {
    if (status == null || status.hasSynced != true) return false;
    if (statusOverrideForTesting != null ||
        statusStreamOverrideForTesting != null) {
      return true;
    }
    if (_replicatedMode && (_connector?.canConnect ?? false)) {
      if (_sessionStreamSubscriptions.length < assignedOrderStreams.length) {
        return false;
      }
      for (final sub in _sessionStreamSubscriptions.values) {
        final streamStatus = status.forStream(sub);
        if (streamStatus != null && !streamStatus.subscription.hasSynced) {
          return false;
        }
      }
    }
    return true;
  }

  bool get hasSynced => isStatusSynced(currentStatus);

  Future<void> waitForFirstSync({StreamPriority? priority}) async {
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return;

    bool matches(SyncStatus status) {
      if (priority == null) {
        return isStatusSynced(status);
      }
      return status.statusForPriority(priority).hasSynced == true;
    }

    final current = currentStatus;
    if (current != null && matches(current)) return;

    final overrideStream = statusStreamOverrideForTesting;
    if (overrideStream != null) {
      await overrideStream.firstWhere(matches);
      return;
    }

    await database.waitForFirstSync(priority: priority);
    if (priority == null) {
      for (final sub in _sessionStreamSubscriptions.values.toList()) {
        await sub.waitForFirstSync();
      }
    }
  }
  */
  /*
  // Gene - Dec, 13, 2026: check core default stream sync without waiting on on-demand history streams
  bool isStatusSynced(SyncStatus? status) => status?.hasSynced == true;

  bool get hasSynced => isStatusSynced(currentStatus);

  Future<void> waitForFirstSync({StreamPriority? priority}) async {
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return;

    bool matches(SyncStatus status) {
      if (priority == null) {
        return isStatusSynced(status);
      }
      return status.statusForPriority(priority).hasSynced == true;
    }

    final current = currentStatus;
    if (current != null && matches(current)) return;

    final overrideStream = statusStreamOverrideForTesting;
    if (overrideStream != null) {
      await overrideStream.firstWhere(matches);
      return;
    }

    await database.waitForFirstSync(priority: priority);
  }
  */
  // Gene - Dec, 15, 2026: wait for subscribed assigned JO/SO streams before marking initial sync done
  bool isStatusSynced(SyncStatus? status) {
    if (status == null || status.hasSynced != true) return false;
    if (statusOverrideForTesting != null ||
        statusStreamOverrideForTesting != null) {
      return true;
    }
    if (_replicatedMode && (_connector?.canConnect ?? false)) {
      if (_sessionStreamSubscriptions.length < assignedOrderStreams.length) {
        return false;
      }
      for (final sub in _sessionStreamSubscriptions.values) {
        final streamStatus = status.forStream(sub);
        if (streamStatus != null && !streamStatus.subscription.hasSynced) {
          return false;
        }
      }
    }
    return true;
  }

  bool get hasSynced => isStatusSynced(currentStatus);

  Future<void> waitForFirstSync({StreamPriority? priority}) async {
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return;

    bool matches(SyncStatus status) {
      if (priority == null) {
        return isStatusSynced(status);
      }
      return status.statusForPriority(priority).hasSynced == true;
    }

    final current = currentStatus;
    if (current != null && matches(current)) return;

    final overrideStream = statusStreamOverrideForTesting;
    if (overrideStream != null) {
      await overrideStream.firstWhere(matches);
      return;
    }

    await database.waitForFirstSync(priority: priority);
    if (priority == null) {
      for (final sub in _sessionStreamSubscriptions.values.toList()) {
        await sub.waitForFirstSync();
      }
    }
  }

  /// Opens the local database. Idempotent.
  /*
  Future<void> initialize({
    String dbFilename = 'switchfiber_powersync.db',
    SwitchFiberBackendConnector? connector,
  }) async {
    if (_db != null) return;

    final dir = await getApplicationSupportDirectory();
    final database = PowerSyncDatabase(
      schema: powerSyncSchema,
      path: join(dir.path, dbFilename),
    );
    await database.initialize();

    _connector = connector ??
        SwitchFiberBackendConnector(
          onUpload: (tx) async {
            // In hybrid REST mode, downstream changes flow via PowerSync, while
            // REST sync operations or local writes are acknowledged so ps_crud
            // does not throw StateError or stall replication streaming.
          },
        );
    _db = database;
  }
  */
  /*
  Future<void> initialize({
    String? dbFilename,
    SwitchFiberBackendConnector? connector,
    bool? replicated,
    SyncErrorLogsDao? errorLog,
    void Function(String table, int entityId)? onEntityUploaded,
  }) async {
  */
  // Gene - Nov, 28, 2026: Support registering onUnauthorized, v12 DAOs, and AuthService during initialize and setUploadHooks, and connect whenever Gateway or Endpoint is configured.
  Future<void> initialize({
    String? dbFilename,
    SwitchFiberBackendConnector? connector,
    bool? replicated,
    SyncErrorLogsDao? errorLog,
    PendingAttachmentsDao? pendingAttachments,
    SyncConflictsDao? syncConflicts,
    LocalIdMapDao? localIdMap,
    AuthService? authService,
    void Function(String table, int entityId)? onEntityUploaded,
    void Function()? onUnauthorized,
  }) async {
    if (_db != null) return;

    // Gene - Nov, 28, 2026: Ensure replicated mode with a connector allows dynamic Gateway endpoints via connector.canConnect.
    final useReplicated = replicated ??
        (connector != null
            ? (connector.canConnect &&
                (connector.hasGateway ||
                    connector.onUpload != null ||
                    connector.onEntryUpload != null))
            : AppConstants.isPowerSyncConfigured);
    // Gene - Nov, 28, 2026: Upgrade replicated PowerSync database filename to switchfiber_powersync_v12.db for schema v12.
    final resolvedFilename = dbFilename ??
        (useReplicated
            ? 'switchfiber_powersync_v12.db'
            : 'switchfiber_powersync.db');

    final dir = await getApplicationSupportDirectory();
    final database = PowerSyncDatabase(
      schema: activePowerSyncSchema(replicated: useReplicated),
      path: join(dir.path, resolvedFilename),
    );
    await database.initialize();

    _replicatedMode = useReplicated;
    if (connector != null) {
      if (errorLog != null) connector.errorLog = errorLog;
      if (pendingAttachments != null) {
        connector.pendingAttachments = pendingAttachments;
      }
      if (syncConflicts != null) connector.syncConflicts = syncConflicts;
      if (localIdMap != null) connector.localIdMap = localIdMap;
      if (authService != null) connector.authService = authService;
      if (onEntityUploaded != null) {
        connector.onEntityUploaded = onEntityUploaded;
      }
      if (onUnauthorized != null) {
        connector.onUnauthorized = onUnauthorized;
      }
      _connector = connector;
    } else if (useReplicated) {
      _connector = SwitchFiberBackendConnector(
        errorLog: errorLog,
        pendingAttachments: pendingAttachments,
        syncConflicts: syncConflicts,
        localIdMap: localIdMap,
        authService: authService,
        onEntityUploaded: onEntityUploaded,
        onUnauthorized: onUnauthorized,
      );
    } else {
      _connector = SwitchFiberBackendConnector(
        onUpload: (tx) async {
          // In local-only / REST mode, local writes are acknowledged so
          // ps_crud never stalls.
        },
      );
    }
    _db = database;
    /*
    // Gene - Dec, 6, 2026: subscribe assigned JO/SO streams up front when opening a configured replicated DB
    if (useReplicated && (_connector?.canConnect ?? false)) {
      await _ensureAssignedStreamsSubscribed(database);
    }
    */
    // Gene - Dec, 15, 2026: subscribe assigned JO/SO streams on startup so older open orders load right away
    if (useReplicated && (_connector?.canConnect ?? false)) {
      await _ensureAssignedStreamsSubscribed(database);
    }
  }

  /// Registers error logging, v12 DAOs, cache-invalidation, and unauthorized callbacks on the active connector.
  // Gene - Nov, 28, 2026: Accept v12 DAOs, authService, and onUnauthorized callback alongside upload/error hooks.
  void setUploadHooks({
    SyncErrorLogsDao? errorLog,
    PendingAttachmentsDao? pendingAttachments,
    SyncConflictsDao? syncConflicts,
    LocalIdMapDao? localIdMap,
    AuthService? authService,
    void Function(String table, int entityId)? onEntityUploaded,
    void Function()? onUnauthorized,
  }) {
    final connector = _connector;
    if (connector == null) return;
    if (errorLog != null) connector.errorLog = errorLog;
    if (pendingAttachments != null) {
      connector.pendingAttachments = pendingAttachments;
    }
    if (syncConflicts != null) connector.syncConflicts = syncConflicts;
    if (localIdMap != null) connector.localIdMap = localIdMap;
    if (authService != null) connector.authService = authService;
    if (onEntityUploaded != null) {
      connector.onEntityUploaded = onEntityUploaded;
    }
    if (onUnauthorized != null) {
      connector.onUnauthorized = onUnauthorized;
    }
  }

  /// Returns the count of pending local mutations queued in `ps_crud`.
  /*
  Future<int> countPendingCrud() async {
    final database = _db;
    if (database == null || !_replicatedMode) return 0;
    try {
      final row =
          await database.getOptional('SELECT count(*) AS c FROM ps_crud');
      final val = row?['c'];
      if (val is int) return val;
      if (val is num) return val.toInt();
      return int.tryParse(val?.toString() ?? '0') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  // Gene - Nov, 28, 2026: Expose total pending uploads (ps_crud + pending_attachments) and on-demand history stream helper for PowerSync v12.
  Future<int> countPendingUploads() async {
    final crud = await countPendingCrud();
    final database = _db;
    if (database == null) return crud;
    try {
      final row = await database.getOptional(
        "SELECT count(*) AS c FROM pending_attachments WHERE status = 'PENDING'",
      );
      final val = row?['c'];
      final att = val is int
          ? val
          : (val is num
              ? val.toInt()
              : int.tryParse(val?.toString() ?? '0') ?? 0);
      return crud + att;
    } catch (_) {
      return crud;
    }
  }
  */
  // Gene - Dec, 5, 2026: run count queries on the root event loop so sqlite_async locks never stall widget tests
  int _readIntCount(Map<String, Object?>? row) {
    final val = row?['c'];
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val?.toString() ?? '0') ?? 0;
  }

  Future<Map<String, Object?>?> _safeRootGetOptional(
    PowerSyncDatabase database,
    String sql,
  ) {
    return Zone.root.run(() async {
      try {
        if (database.closed) return null;
        return await database.getOptional(sql);
      } catch (_) {
        return null;
      }
    });
  }

  Future<int> countPendingCrud() async {
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return 0;
    final row = await _safeRootGetOptional(
      database,
      'SELECT count(*) AS c FROM ps_crud',
    );
    return _readIntCount(row);
  }

  Future<int> countPendingUploads() async {
    final crud = await countPendingCrud();
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return crud;
    final row = await _safeRootGetOptional(
      database,
      "SELECT count(*) AS c FROM pending_attachments WHERE status = 'PENDING'",
    );
    return crud + _readIntCount(row);
  }

  /*
  Future<SyncStreamSubscription?> subscribeHistoryStream(
    String streamName, {
    Duration ttl = const Duration(minutes: 15),
  }) async {
    final database = _db;
    if (database == null || !_replicatedMode) return null;
    try {
      return await database.syncStream(streamName).subscribe(ttl: ttl);
    } catch (_) {
      return null;
    }
  }
  */
  /*
  // Gene - Dec, 6, 2026: subscribe assigned JO/SO streams for the session and keep their default cache TTL when opening or closing history views
  Future<void> _ensureAssignedStreamsSubscribed(
    PowerSyncDatabase database,
  ) async {
    if (!_replicatedMode || database.closed) return;
    for (final streamName in assignedOrderStreams) {
      if (_sessionStreamSubscriptions.containsKey(streamName)) continue;
      try {
        final sub = await Zone.root.run(
          () => database.syncStream(streamName).subscribe(),
        );
        _sessionStreamSubscriptions[streamName] = sub;
      } catch (_) {}
    }
  }

  void _unsubscribeSessionStreams() {
    if (_sessionStreamSubscriptions.isEmpty) return;
    final active = _sessionStreamSubscriptions.values.toList(growable: false);
    _sessionStreamSubscriptions.clear();
    for (final sub in active) {
      try {
        sub.unsubscribe();
      } catch (_) {}
    }
  }

  Future<SyncStreamSubscription?> subscribeHistoryStream(
    String streamName, {
    Duration ttl = const Duration(minutes: 15),
  }) async {
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return null;
    try {
      final keepForSession = assignedOrderStreams.contains(streamName);
      if (keepForSession &&
          !_sessionStreamSubscriptions.containsKey(streamName)) {
        await _ensureAssignedStreamsSubscribed(database);
      }
      return await Zone.root.run(
        () => database
            .syncStream(streamName)
            .subscribe(ttl: keepForSession ? null : ttl),
      );
    } catch (_) {
      return null;
    }
  }
  */
  /*
  // Gene - Dec, 13, 2026: subscribe history streams on demand with TTL and unsubscribe when leaving history views
  Future<SyncStreamSubscription?> subscribeHistoryStream(
    String streamName, {
    Duration ttl = const Duration(minutes: 15),
  }) async {
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return null;
    try {
      return await Zone.root.run(
        () => database.syncStream(streamName).subscribe(ttl: ttl),
      );
    } catch (_) {
      return null;
    }
  }
  */
  // Gene - Dec, 15, 2026: keep session handles for assigned JO/SO streams so toggling Show done jobs does not shorten their TTL
  Future<void> _ensureAssignedStreamsSubscribed(
    PowerSyncDatabase database,
  ) async {
    if (!_replicatedMode || database.closed) return;
    for (final streamName in assignedOrderStreams) {
      if (_sessionStreamSubscriptions.containsKey(streamName)) continue;
      try {
        final sub = await Zone.root.run(
          () => database.syncStream(streamName).subscribe(),
        );
        _sessionStreamSubscriptions[streamName] = sub;
      } catch (_) {}
    }
  }

  void _unsubscribeSessionStreams() {
    if (_sessionStreamSubscriptions.isEmpty) return;
    final active = _sessionStreamSubscriptions.values.toList(growable: false);
    _sessionStreamSubscriptions.clear();
    for (final sub in active) {
      try {
        sub.unsubscribe();
      } catch (_) {}
    }
  }

  Future<SyncStreamSubscription?> subscribeHistoryStream(
    String streamName, {
    Duration ttl = const Duration(minutes: 15),
  }) async {
    final database = _db;
    if (database == null || !_replicatedMode || database.closed) return null;
    try {
      final keepForSession = assignedOrderStreams.contains(streamName);
      if (keepForSession &&
          !_sessionStreamSubscriptions.containsKey(streamName)) {
        await _ensureAssignedStreamsSubscribed(database);
      }
      return await Zone.root.run(
        () => database
            .syncStream(streamName)
            .subscribe(ttl: keepForSession ? null : ttl),
      );
    } catch (_) {
      return null;
    }
  }

  /*
  Future<void> _serializeConnectionOp(Future<void> Function() action) {
    final previous = _pendingConnectionOp;
    final completer = Completer<void>();
    _pendingConnectionOp = completer.future;

    () async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      try {
        await action();
      } finally {
        completer.complete();
        if (identical(_pendingConnectionOp, completer.future)) {
          _pendingConnectionOp = null;
        }
      }
    }();

    return completer.future;
  }
  */
  // Gene - Dec, 13, 2026: support typed return values and error propagation in _serializeConnectionOp
  Future<T> _serializeConnectionOp<T>(Future<T> Function() action) {
    final previous = _pendingConnectionOp;
    final completer = Completer<T>();
    _pendingConnectionOp = completer.future;

    () async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        if (identical(_pendingConnectionOp, completer.future)) {
          _pendingConnectionOp = null;
        }
      }
    }();

    return completer.future;
  }

  /// Connects to the PowerSync service using the configured connector.
  /*
  Future<void> connectIfConfigured({SecureStorageService? storage}) async {
    final database = _db;
    final connector = _connector;
    // Gene - Nov, 23, 2026: Stay cleanly in local-only mode when POWERSYNC_ENDPOINT is not configured.
    if (database == null ||
        connector == null ||
        !connector.hasEndpoint ||
        database.connected) {
      return;
    }
    try {
      await database.connect(connector: connector);
    } catch (_) {
      // Offline or initial network failure: PowerSync client retries automatically.
    }
  }

  /// Forces a fresh credentials fetch and reconnects to PowerSync with the current user.
  Future<void> reconnect() async {
    final database = _db;
    final connector = _connector;
    if (database == null || connector == null || !connector.hasEndpoint) return;
    try {
      if (database.connected) {
        await database.disconnect();
      }
      await database.connect(connector: connector);
    } catch (_) {
      // Offline or initial network failure: PowerSync retries automatically.
    }
  }
  */
  /*
  // Gene - Nov, 28, 2026: Serialize PowerSync connect/reconnect transitions and connect whenever dynamic Gateway endpoint or explicit endpoint is available.
  Future<void> connectIfConfigured({SecureStorageService? storage}) {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      // Gene - Nov, 23, 2026: Stay cleanly in local-only mode when POWERSYNC_ENDPOINT is not configured.
      if (database == null ||
          connector == null ||
          !connector.canConnect ||
          database.connected) {
        return;
      }
      try {
        await database.connect(connector: connector);
      } catch (_) {
        // Offline or initial network failure: PowerSync client retries automatically.
      }
    });
  }
  */
  /*
  // Gene - Dec, 5, 2026: skip connectIfConfigured when already connected or connecting so startup doesn't churn the stream
  Future<void> connectIfConfigured({SecureStorageService? storage}) {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      if (database == null ||
          connector == null ||
          !connector.canConnect ||
          database.connected ||
          database.currentStatus.connecting) {
        return;
      }
      try {
        await database.connect(connector: connector);
      } catch (_) {
        // Offline or initial network failure: PowerSync client retries automatically.
      }
    });
  }
  */
  /*
  // Gene - Dec, 6, 2026: bind connect to Zone.root and skip duplicate connects while a live attempt is already requested
  Future<void> connectIfConfigured({SecureStorageService? storage}) {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      if (database == null ||
          connector == null ||
          !connector.canConnect ||
          database.connected ||
          database.currentStatus.connecting ||
          (_connectionRequested &&
              database.currentStatus.downloadError == null)) {
        return;
      }
      try {
        await Zone.root.run(() => database.connect(connector: connector));
        _connectionRequested = true;
      } catch (_) {
        // Offline or initial network failure: PowerSync client retries automatically.
      }
    });
  }
  */
  // Gene - Dec, 6, 2026: register assigned JO/SO stream subscriptions before connecting so Scheduled and Rescheduled items sync in one pass
  Future<void> connectIfConfigured({SecureStorageService? storage}) {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      if (database == null || connector == null || !connector.canConnect) {
        return;
      }
      /*
      await _ensureAssignedStreamsSubscribed(database);
      */
      // Gene - Dec, 15, 2026: subscribe assigned JO/SO streams before connecting
      await _ensureAssignedStreamsSubscribed(database);
      if (database.connected ||
          database.currentStatus.connecting ||
          (_connectionRequested &&
              database.currentStatus.downloadError == null)) {
        return;
      }
      try {
        await Zone.root.run(() => database.connect(connector: connector));
        _connectionRequested = true;
        SwitchFiberBackendConnector.registerForegroundSyncMarker();
      } catch (_) {
        // Offline or initial network failure: PowerSync client retries automatically.
      }
    });
  }

  /// Forces a fresh credentials fetch and reconnects to PowerSync with the current user.
  /*
  Future<void> reconnect() {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      if (database == null || connector == null || !connector.canConnect) {
        return;
      }
      try {
        if (database.connected) {
          await database.disconnect();
        }
        await database.connect(connector: connector);
      } catch (_) {
        // Offline or initial network failure: PowerSync retries automatically.
      }
    });
  }
  */
  /*
  // Gene - Dec, 6, 2026: also disconnect when stuck connecting so manual retry drops stale backoff
  Future<void> reconnect() {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      if (database == null || connector == null || !connector.canConnect) {
        return;
      }
      try {
        if (database.connected || database.currentStatus.connecting) {
          await database.disconnect();
        }
        await database.connect(connector: connector);
      } catch (_) {
        // Offline or initial network failure: PowerSync retries automatically.
      }
    });
  }
  */
  /*
  // Gene - Dec, 6, 2026: run disconnect and connect on Zone.root and update _connectionRequested on reconnect
  Future<void> reconnect() {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      if (database == null || connector == null || !connector.canConnect) {
        return;
      }
      try {
        if (database.connected ||
            database.currentStatus.connecting ||
            _connectionRequested) {
          await Zone.root.run(() => database.disconnect());
          _connectionRequested = false;
        }
        await Zone.root.run(() => database.connect(connector: connector));
        _connectionRequested = true;
      } catch (_) {
        // Offline or initial network failure: PowerSync retries automatically.
      }
    });
  }
  */
  /*
  // Gene - Dec, 6, 2026: drop cached connector credentials on reconnect so account switches never reuse the previous user's token
  Future<void> reconnect() {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      if (database == null || connector == null || !connector.canConnect) {
        return;
      }
      try {
        if (database.connected ||
            database.currentStatus.connecting ||
            _connectionRequested) {
          await Zone.root.run(() => database.disconnect());
          _connectionRequested = false;
        }
        connector.invalidateCredentials();
        await Zone.root.run(() => database.connect(connector: connector));
        _connectionRequested = true;
      } catch (_) {
        // Offline or initial network failure: PowerSync retries automatically.
      }
    });
  }
  */
  // Gene - Dec, 6, 2026: re-verify assigned JO/SO stream subscriptions on reconnect so manual refresh pulls both Scheduled and Rescheduled items
  Future<void> reconnect() {
    return _serializeConnectionOp(() async {
      final database = _db;
      final connector = _connector;
      if (database == null || connector == null || !connector.canConnect) {
        return;
      }
      try {
        if (database.connected ||
            database.currentStatus.connecting ||
            _connectionRequested) {
          await Zone.root.run(() => database.disconnect());
          _connectionRequested = false;
        }
        connector.invalidateCredentials();
        /*
        await _ensureAssignedStreamsSubscribed(database);
        */
        // Gene - Dec, 15, 2026: re-subscribe assigned JO/SO streams on reconnect after login or switch
        await _ensureAssignedStreamsSubscribed(database);
        await Zone.root.run(() => database.connect(connector: connector));
        _connectionRequested = true;
        SwitchFiberBackendConnector.registerForegroundSyncMarker();
      } catch (_) {
        // Offline or initial network failure: PowerSync retries automatically.
      }
    });
  }

  /// Disconnects from PowerSync and clears local database storage (e.g. on logout).
  /*
  Future<void> disconnectAndClear() async {
    if (_db != null) {
      await _db!.disconnectAndClear();
      _db = null;
      _connector = null;
    }
    _replicatedMode = false;
  }
  */
  /*
  // Gene - Nov, 27, 2026: Keep _db and _connector open across logout->login transitions so AppDatabase and reconnect() remain valid without app restart.
  Future<void> disconnectAndClear() async {
    if (_db != null) {
      await _db!.disconnectAndClear();
    }
  }
  */
  /*
  // Gene - Nov, 28, 2026: Serialize disconnectAndClear and preserve local-only timing history in replicated mode while clearing synced rows.
  Future<void> disconnectAndClear() {
    return _serializeConnectionOp(() async {
      if (_db != null) {
        await _db!.disconnectAndClear(clearLocal: !_replicatedMode);
      }
    });
  }
  */
  /*
  // Gene - Dec, 5, 2026: wipe per-user operational tables and synced-owner key on sign-out or account switch
  Future<void> disconnectAndClear({SecureStorageService? storage}) {
    return _serializeConnectionOp(() async {
      final database = _db;
      if (database != null) {
        await database.disconnectAndClear(clearLocal: !_replicatedMode);
        if (_replicatedMode) {
          for (final localTable in const [
            'pending_attachments',
            'sync_conflicts',
            'local_id_map',
            'sync_error_logs',
          ]) {
            try {
              await database.execute('DELETE FROM $localTable');
            } catch (_) {}
          }
        }
      }
      try {
        final secureStorage = storage ?? SecureStorageService.instance;
        await secureStorage.delete(AppConstants.keyLastSyncedUserEmail);
      } catch (_) {}
    });
  }
  */
  /*
  // Gene - Dec, 6, 2026: run SQLite wipe on the root zone and clear cached connector credentials on sign-out or switch
  Future<void> disconnectAndClear({SecureStorageService? storage}) {
    return _serializeConnectionOp(() async {
      final database = _db;
      _connectionRequested = false;
      _connector?.invalidateCredentials();
      if (database != null && !database.closed) {
        await Zone.root.run(() async {
          await database.disconnectAndClear(clearLocal: !_replicatedMode);
          if (_replicatedMode) {
            for (final localTable in const [
              'pending_attachments',
              'sync_conflicts',
              'local_id_map',
              'sync_error_logs',
            ]) {
              try {
                await database.execute('DELETE FROM $localTable');
              } catch (_) {}
            }
          }
        });
        // Gene - Dec, 11, 2026: restore Staging/Live preference row if local-only wipe cleared all tables
        if (!_replicatedMode) {
          await AppEnvironment.instance.persistModeToLocalDb();
        }
      }
      try {
        final secureStorage = storage ?? SecureStorageService.instance;
        await secureStorage.delete(AppConstants.keyLastSyncedUserEmail);
      } catch (_) {}
    });
  }
  */
  /*
  // Gene - Dec, 6, 2026: release session stream handles before wiping local SQLite on sign-out or account switch
  Future<void> disconnectAndClear({SecureStorageService? storage}) {
    return _serializeConnectionOp(() async {
      final database = _db;
      _connectionRequested = false;
      _connector?.invalidateCredentials();
      if (database != null && !database.closed) {
        await Zone.root.run(() async {
          await database.disconnectAndClear(clearLocal: !_replicatedMode);
          if (_replicatedMode) {
            for (final localTable in const [
              'pending_attachments',
              'sync_conflicts',
              'local_id_map',
              'sync_error_logs',
            ]) {
              try {
                await database.execute('DELETE FROM $localTable');
              } catch (_) {}
            }
          }
        });
        // Gene - Dec, 11, 2026: restore Staging/Live preference row if local-only wipe cleared all tables
        if (!_replicatedMode) {
          await AppEnvironment.instance.persistModeToLocalDb();
        }
      }
      /*
      _unsubscribeSessionStreams();
      */
      try {
        final secureStorage = storage ?? SecureStorageService.instance;
        await secureStorage.delete(AppConstants.keyLastSyncedUserEmail);
      } catch (_) {}
    });
  }
  */
  // Gene - Dec, 8, 2026: also wipe static subscriber PII caches, saved drafts, cached remote photos, and local photos on sign-out or account switch
  Future<void> disconnectAndClear({SecureStorageService? storage}) {
    return _serializeConnectionOp<void>(
      () => _disconnectAndClearLocked(storage: storage),
    );
  }

  // Gene - Dec, 13, 2026: check pending uploads and clear local DB in one serialized root-zone step
  Future<int> disconnectAndClearIfClean({SecureStorageService? storage}) {
    return _serializeConnectionOp<int>(() async {
      final database = _db;
      var pending = 0;
      if (_replicatedMode && database != null && !database.closed) {
        pending = await Zone.root.run(() async {
          if (database.closed) return 0;
          var count = 0;
          try {
            final crudRow = await database.getOptional(
              'SELECT count(*) AS c FROM ps_crud',
            );
            count += _readIntCount(crudRow);
            if (count == 0) {
              final attRow = await database.getOptional(
                "SELECT count(*) AS c FROM pending_attachments WHERE status = 'PENDING'",
              );
              count += _readIntCount(attRow);
            }
          } catch (_) {}
          if (count > 0) return count;
          await _wipeDatabaseLocked(database);
          return 0;
        });
        if (pending > 0) return pending;
        await _wipeSideCachesAndOwner(storage: storage, wipeDbInZone: false);
        return 0;
      }
      await _disconnectAndClearLocked(storage: storage);
      return 0;
    });
  }

  Future<void> _wipeDatabaseLocked(PowerSyncDatabase database) async {
    await database.disconnectAndClear(clearLocal: !_replicatedMode);
    if (_replicatedMode) {
      for (final localTable in const [
        'pending_attachments',
        'sync_conflicts',
        'local_id_map',
        'sync_error_logs',
      ]) {
        try {
          await database.execute('DELETE FROM $localTable');
        } catch (_) {}
      }
    }
  }

  Future<void> _wipeSideCachesAndOwner({
    SecureStorageService? storage,
    bool wipeDbInZone = true,
  }) async {
    final database = _db;
    _connectionRequested = false;
    _connector?.invalidateCredentials();
    JobOrderDto.clearMemoryCaches();
    try {
      await DraftStorageService.instance.clearAllDrafts();
    } catch (_) {}
    try {
      await RemotePhotoCacheService.instance.invalidateAll();
    } catch (_) {}
    try {
      await PhotoStorageService.instance.clearLocalPhotos();
    } catch (_) {}
    if (wipeDbInZone && database != null && !database.closed) {
      await Zone.root.run(() => _wipeDatabaseLocked(database));
    }
    // Gene - Dec, 15, 2026: drop session stream handles after wiping local sync state
    _unsubscribeSessionStreams();
    if (database != null && !database.closed && !_replicatedMode) {
      await AppEnvironment.instance.persistModeToLocalDb();
    }
    try {
      final secureStorage = storage ?? SecureStorageService.instance;
      await secureStorage.delete(AppConstants.keyLastSyncedUserEmail);
    } catch (_) {}
  }

  Future<void> _disconnectAndClearLocked({SecureStorageService? storage}) {
    SwitchFiberBackendConnector.unregisterForegroundSyncMarker();
    return _wipeSideCachesAndOwner(storage: storage, wipeDbInZone: true);
  }

  // Gene - Dec, 5, 2026: test helpers to attach an in-memory/temp DB and reset singleton state between tests
  @visibleForTesting
  void attachForTesting(
    PowerSyncDatabase database, {
    SwitchFiberBackendConnector? connector,
    bool replicatedMode = false,
  }) {
    /*
    // Gene - Dec, 6, 2026: clear leftover stream handles when reattaching a test DB
    _unsubscribeSessionStreams();
    */
    // Gene - Dec, 15, 2026: drop stale session stream handles before attaching a test database
    _unsubscribeSessionStreams();
    _db = database;
    _connector = connector;
    _replicatedMode = replicatedMode;
    _pendingConnectionOp = null;
    _connectionRequested = false;
  }

  @visibleForTesting
  Future<void> resetForTesting({bool closeDb = true}) async {
    SwitchFiberBackendConnector.unregisterForegroundSyncMarker();
    final pending = _pendingConnectionOp;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    final database = _db;
    _db = null;
    _connector = null;
    _replicatedMode = false;
    _pendingConnectionOp = null;
    _connectionRequested = false;
    statusOverrideForTesting = null;
    // Gene - Dec, 6, 2026: clear test status stream override between tests
    statusStreamOverrideForTesting = null;
    if (database != null && !database.closed) {
      try {
        await Zone.root.run(() => database.disconnect());
      } catch (_) {}
    }
    /*
    // Gene - Dec, 6, 2026: release session stream handles after disconnect so closing sync isolates receive no trailing events
    _unsubscribeSessionStreams();
    */
    // Gene - Dec, 15, 2026: clear session stream handles after disconnect so closing sync isolates get no trailing events
    _unsubscribeSessionStreams();
    if (closeDb && database != null && !database.closed) {
      await database.close();
    }
  }

  /// Disconnects sync connection without clearing cached records.
  /*
  Future<void> disconnect() async {
    if (_db != null) {
      await _db!.disconnect();
    }
  }
  */
  // Gene - Dec, 6, 2026: serialize disconnect on Zone.root and clear cached connector credentials
  Future<void> disconnect() {
    return _serializeConnectionOp(() async {
      _connectionRequested = false;
      SwitchFiberBackendConnector.unregisterForegroundSyncMarker();
      _connector?.invalidateCredentials();
      final database = _db;
      if (database != null && !database.closed) {
        await Zone.root.run(() => database.disconnect());
      }
    });
  }
}
