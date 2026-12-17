// Gene - Dec, 6, 2026: verify post-switch InitialSyncScreen gate, background fallback banner, phantom-alert guard, and 200% text scale layout
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:powersync/powersync.dart' hide Column;
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_backend_connector.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_schema.dart';
import 'package:swithfiber_tech_ps/core/sync/powersync_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/screens/initial_sync_screen.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
// Gene - Dec, 6, 2026: import JobHistoryView to verify toggling Show done jobs never drops session stream subscriptions
import 'package:swithfiber_tech_ps/features/jobs/widgets/job_history_view.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/repositories/lcp_nap_repository.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/signals/lcp_nap_signals.dart';
import 'package:swithfiber_tech_ps/features/service_orders/models/service_order_model.dart';
import 'package:swithfiber_tech_ps/features/service_orders/services/service_orders_api.dart';
import 'package:swithfiber_tech_ps/features/service_orders/signals/service_orders_signals.dart';
import 'package:swithfiber_tech_ps/main.dart';

class _ThrowingJobsApi extends JobOrdersApi {
  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async {
    throw StateError('REST should not run in replicated mode');
  }

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) async {
    throw StateError('REST should not run in replicated mode');
  }

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async => null;

  @override
  Future<void> update(int id, Map<String, dynamic> body) async {}
}

class _ThrowingServiceApi extends ServiceOrdersApi {
  @override
  Future<List<ServiceOrderDto>> fetchServiceOrders() async {
    throw StateError('REST should not run in replicated mode');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const techAEmail = 'tech.alpha@example.com';
  const techBEmail = 'tech.beta@example.com';

  late Directory tempDir;
  var dbSeq = 0;

  setUp(() async {
    ApiClient.blockNetworkForTesting = true;
    FlutterSecureStorage.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('sf_initial_sync_');
    await PowerSyncService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    AuthSignals.instance.clearReauthPrompt();
    AuthSignals.instance.rateLimitUntil.value = null;
  });

  tearDown(() async {
    await PowerSyncService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    AuthSignals.instance.clearReauthPrompt();
    AuthSignals.instance.rateLimitUntil.value = null;
    ApiClient.blockNetworkForTesting = false;
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<PowerSyncDatabase> openReplicatedDb() async {
    final db = PowerSyncDatabase(
      schema: activePowerSyncSchema(replicated: true),
      path: p.join(tempDir.path, 'rep_${++dbSeq}.db'),
    );
    await db.initialize();
    return db;
  }

  group('Post-switch InitialSyncScreen gate', () {
    test('PowerSyncService.waitForFirstSync resolves when hasSynced turns true',
        () async {
      final repDb = await openReplicatedDb();
      final statusController = StreamController<SyncStatus>.broadcast();
      try {
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: SwitchFiberBackendConnector(endpoint: '', gatewayUrl: ''),
          replicatedMode: true,
        );
        final unsynced = repDb.currentStatus.copyWith(
          connected: false,
          connecting: true,
          downloading: false,
        );
        PowerSyncService.instance.statusOverrideForTesting = unsynced;
        PowerSyncService.instance.statusStreamOverrideForTesting =
            statusController.stream;

        var completed = false;
        final waiter = PowerSyncService.instance.waitForFirstSync().then((_) {
          completed = true;
        });

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(completed, isFalse);

        final synced = repDb.currentStatus.copyWith(
          connected: true,
          connecting: false,
          downloading: false,
          lastSyncedAt: DateTime.now().toUtc(),
        );
        PowerSyncService.instance.statusOverrideForTesting = synced;
        statusController.add(synced);

        await waiter.timeout(const Duration(seconds: 2));
        expect(completed, isTrue);
        expect(PowerSyncService.instance.hasSynced, isTrue);
      } finally {
        await statusController.close();
        await PowerSyncService.instance.resetForTesting();
      }
    });

    testWidgets(
        'switching accounts shows InitialSyncScreen until hasSynced is true and suppresses phantom alerts',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late JobsSignals jobsSignals;
      late ServiceOrdersSignals soSignals;
      late LcpNapSignals lcpSignals;
      final statusController = StreamController<SyncStatus>.broadcast();
      final alertedJobs = <JobOrderDto>[];
      final alertedOrders = <ServiceOrderDto>[];

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: SwitchFiberBackendConnector(endpoint: '', gatewayUrl: ''),
          replicatedMode: true,
        );
        PowerSyncService.instance.statusOverrideForTesting =
            repDb.currentStatus.copyWith(
          connected: true,
          downloading: false,
          lastSyncedAt: DateTime.now().toUtc(),
        );
        PowerSyncService.instance.statusStreamOverrideForTesting =
            statusController.stream;

        jobsSignals = JobsSignals(
          JobRepository(
            appDb.jobOrdersDao,
            api: _ThrowingJobsApi(),
            isReplicatedMode: () => true,
          ),
          onNewJobAlert: alertedJobs.add,
        );
        soSignals = ServiceOrdersSignals(
          dao: appDb.serviceOrdersDao,
          api: _ThrowingServiceApi(),
          isReplicatedMode: () => true,
          onNewOrderAlert: alertedOrders.add,
        );
        lcpSignals = LcpNapSignals(
          LcpNapRepository(
            appDb.lcpNapLocationsDao,
            null,
            () => true,
          ),
        );
      });

      // Account A starts already synced -> bypasses InitialSyncScreen straight to shell.
      AuthSignals.instance.currentUser.value = UserModel(
        id: 10,
        username: 'tech_a',
        fname: 'Tech',
        lname: 'Alpha',
        email: techAEmail,
        accessLevelId: 11,
        active: true,
      );

      await tester.pumpWidget(
        SwitchFiberTechApp(
          authSignals: AuthSignals.instance,
          jobsSignals: jobsSignals,
          lcpNapSignals: lcpSignals,
          serviceOrdersSignals: soSignals,
          showSplash: false,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('initial_sync_screen')), findsNothing);
      expect(find.text('Technician Sign In'), findsNothing);

      // Simulate logout + DB clear -> LoginScreen.
      await tester.runAsync(() async {
        await repDb.disconnectAndClear(clearLocal: false);
      });
      PowerSyncService.instance.statusOverrideForTesting =
          repDb.currentStatus.copyWith(
        connected: false,
        connecting: true,
        downloading: false,
      );
      AuthSignals.instance.currentUser.value = null;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Technician Sign In'), findsOneWidget);

      // Account B logs in while PowerSync has not synced yet -> InitialSyncScreen appears.
      AuthSignals.instance.currentUser.value = UserModel(
        id: 24,
        username: 'tech_b',
        fname: 'Tech',
        lname: 'Beta',
        email: techBEmail,
        accessLevelId: 11,
        active: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const ValueKey('initial_sync_screen')), findsOneWidget);
      expect(find.text('Downloading your data'), findsOneWidget);
      expect(find.text(techBEmail), findsOneWidget);

      // Emit downloading status.
      final downloadingStatus = repDb.currentStatus.copyWith(
        connected: true,
        connecting: false,
        downloading: true,
      );
      PowerSyncService.instance.statusOverrideForTesting = downloadingStatus;
      statusController.add(downloadingStatus);
      await tester.pump();
      expect(
        find.text('Downloading jobs, repairs and plant records...'),
        findsOneWidget,
      );

      // Seed Account B's synced job + repair into SQLite right before completing first sync.
      await tester.runAsync(() async {
        await appDb.jobOrdersDao.insertOrUpdateJob(
          JobOrderDto(
            id: 7001,
            ticketNumber: 'JO-7001',
            customerName: 'Maria Santos',
            contactNumber: '09170000001',
            address: '12 Rizal St',
            status: 'Scheduled',
            assignedEmail: techBEmail,
          ),
        );
        await appDb.serviceOrdersDao.insertOrUpdateOrder(
          ServiceOrderDto(
            id: 8001,
            accountNumber: 'SO-8001',
            fullName: 'Juan Cruz',
            contactNumber: '09170000002',
            emailAddress: 'subscriber@example.com',
            address: '45 Mabini Ave',
            supportStatus: 'Scheduled',
            concern: 'LOS Red Light',
            assignedEmail: techBEmail,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });

      // Mark first sync completed -> transitions smoothly to TechnicianShell with data ready.
      final syncedStatus = repDb.currentStatus.copyWith(
        connected: true,
        connecting: false,
        downloading: false,
        lastSyncedAt: DateTime.now().toUtc(),
      );
      PowerSyncService.instance.statusOverrideForTesting = syncedStatus;
      statusController.add(syncedStatus);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const ValueKey('initial_sync_screen')), findsNothing);
      expect(find.text('Maria Santos'), findsOneWidget);
      expect(alertedJobs, isEmpty,
          reason: 'Initial synced jobs should not fire dispatch alert chimes');
      expect(alertedOrders, isEmpty,
          reason: 'Initial synced repairs should not fire dispatch alert chimes');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await statusController.close();
        await lcpSignals.dispose();
        await jobsSignals.dispose();
        soSignals.dispose();
        await PowerSyncService.instance.resetForTesting();
      });
    });

    testWidgets(
        'error recovery allows Continue in background and clears top banner once synced',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late JobsSignals jobsSignals;
      late ServiceOrdersSignals soSignals;
      late LcpNapSignals lcpSignals;
      final statusController = StreamController<SyncStatus>.broadcast();

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: SwitchFiberBackendConnector(endpoint: '', gatewayUrl: ''),
          replicatedMode: true,
        );
        PowerSyncService.instance.statusOverrideForTesting =
            repDb.currentStatus.copyWith(
          connected: false,
          connecting: false,
          downloading: false,
          downloadError: const SocketException(
            'Failed host lookup: sync.example.com',
          ),
        );
        PowerSyncService.instance.statusStreamOverrideForTesting =
            statusController.stream;

        jobsSignals = JobsSignals(
          JobRepository(
            appDb.jobOrdersDao,
            api: _ThrowingJobsApi(),
            isReplicatedMode: () => true,
          ),
        );
        soSignals = ServiceOrdersSignals(
          dao: appDb.serviceOrdersDao,
          api: _ThrowingServiceApi(),
          isReplicatedMode: () => true,
        );
        lcpSignals = LcpNapSignals(
          LcpNapRepository(
            appDb.lcpNapLocationsDao,
            null,
            () => true,
          ),
        );
      });

      AuthSignals.instance.currentUser.value = UserModel(
        id: 24,
        username: 'tech_b',
        fname: 'Tech',
        lname: 'Beta',
        email: techBEmail,
        accessLevelId: 11,
        active: true,
      );

      await tester.pumpWidget(
        SwitchFiberTechApp(
          authSignals: AuthSignals.instance,
          jobsSignals: jobsSignals,
          lcpNapSignals: lcpSignals,
          serviceOrdersSignals: soSignals,
          showSplash: false,
          initialSyncSoftTimeout: const Duration(milliseconds: 100),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('initial_sync_screen')), findsOneWidget);
      expect(
        find.text('Cannot reach sync server. Check your internet connection.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('initial_sync_retry_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('initial_sync_continue_button')),
        findsOneWidget,
      );

      // Tap Continue in background -> shell opens with compact top sync banner.
      await tester
          .tap(find.byKey(const ValueKey('initial_sync_continue_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const ValueKey('initial_sync_screen')), findsNothing);
      expect(
        find.byKey(const ValueKey('initial_sync_background_banner')),
        findsOneWidget,
      );

      // Once PowerSync finishes syncing in the background, the top banner disappears.
      final syncedStatus = repDb.currentStatus.copyWith(
        connected: true,
        connecting: false,
        downloading: false,
        lastSyncedAt: DateTime.now().toUtc(),
      );
      PowerSyncService.instance.statusOverrideForTesting = syncedStatus;
      statusController.add(syncedStatus);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(
        find.byKey(const ValueKey('initial_sync_background_banner')),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await statusController.close();
        await lcpSignals.dispose();
        await jobsSignals.dispose();
        soSignals.dispose();
        await PowerSyncService.instance.resetForTesting();
      });
    });

    testWidgets(
        'InitialSyncScreen renders cleanly at 100%, 130%, and 200% text scale on 402dp width',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late JobsSignals jobsSignals;
      late LcpNapSignals lcpSignals;

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: SwitchFiberBackendConnector(endpoint: '', gatewayUrl: ''),
          replicatedMode: true,
        );
        PowerSyncService.instance.statusOverrideForTesting =
            repDb.currentStatus.copyWith(
          connected: false,
          connecting: false,
          downloading: false,
          downloadError: Exception('Sync timeout'),
        );
        jobsSignals = JobsSignals(
          JobRepository(
            appDb.jobOrdersDao,
            api: _ThrowingJobsApi(),
            isReplicatedMode: () => true,
          ),
        );
        lcpSignals = LcpNapSignals(
          LcpNapRepository(
            appDb.lcpNapLocationsDao,
            null,
            () => true,
          ),
        );
      });

      AuthSignals.instance.currentUser.value = UserModel(
        id: 24,
        username: 'tech_b',
        fname: 'Technician',
        lname: 'Field Crew',
        email: techBEmail,
        accessLevelId: 11,
        active: true,
      );

      tester.view.physicalSize = const Size(402, 874);
      tester.view.devicePixelRatio = 1.0;

      try {
        for (final scale in const [1.0, 1.3, 2.0]) {
          for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
            await tester.pumpWidget(
              MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: MaterialApp(
                  theme: theme,
                  home: InitialSyncScreen(
                    authSignals: AuthSignals.instance,
                    jobsSignals: jobsSignals,
                    lcpNapSignals: lcpSignals,
                    onSyncComplete: () {},
                    onContinueInBackground: () {},
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow or exception at scale=$scale',
            );
            expect(
              find.byKey(const ValueKey('initial_sync_retry_button')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('initial_sync_continue_button')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('initial_sync_sign_out_button')),
              findsOneWidget,
            );
          }
        }
      } finally {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async {
          await lcpSignals.dispose();
          await jobsSignals.dispose();
          await PowerSyncService.instance.resetForTesting();
        });
      }
    });

    testWidgets(
        'soft timeout reveals recovery buttons and Sign out returns cleanly to LoginScreen',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late JobsSignals jobsSignals;
      late LcpNapSignals lcpSignals;
      final statusController = StreamController<SyncStatus>.broadcast();

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: SwitchFiberBackendConnector(endpoint: '', gatewayUrl: ''),
          replicatedMode: true,
        );
        PowerSyncService.instance.statusOverrideForTesting =
            repDb.currentStatus.copyWith(
          connected: false,
          connecting: true,
          downloading: false,
        );
        PowerSyncService.instance.statusStreamOverrideForTesting =
            statusController.stream;

        jobsSignals = JobsSignals(
          JobRepository(
            appDb.jobOrdersDao,
            api: _ThrowingJobsApi(),
            isReplicatedMode: () => true,
          ),
        );
        lcpSignals = LcpNapSignals(
          LcpNapRepository(
            appDb.lcpNapLocationsDao,
            null,
            () => true,
          ),
        );
      });

      AuthSignals.instance.currentUser.value = UserModel(
        id: 25,
        username: 'tech_c',
        fname: 'Tech',
        lname: 'Gamma',
        email: techBEmail,
        accessLevelId: 11,
        active: true,
      );

      await tester.pumpWidget(
        SwitchFiberTechApp(
          authSignals: AuthSignals.instance,
          jobsSignals: jobsSignals,
          lcpNapSignals: lcpSignals,
          showSplash: false,
          initialSyncSoftTimeout: const Duration(milliseconds: 50),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('initial_sync_screen')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('initial_sync_retry_button')),
        findsNothing,
      );

      await tester.pump(const Duration(milliseconds: 80));
      expect(
        find.byKey(const ValueKey('initial_sync_retry_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('initial_sync_continue_button')),
        findsOneWidget,
      );

      // Tap Sign out -> wipes local sync state and returns to LoginScreen.
      final signOutBtn =
          find.byKey(const ValueKey('initial_sync_sign_out_button'));
      await tester.ensureVisible(signOutBtn);
      await tester.pump();
      await tester.tap(signOutBtn);
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (AuthSignals.instance.currentUser.value != null &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const ValueKey('initial_sync_screen')), findsNothing);
      expect(find.text('Technician Sign In'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() async {
        await statusController.close();
        await lcpSignals.dispose();
        await jobsSignals.dispose();
        await PowerSyncService.instance.resetForTesting();
      });
    });

    /*
    // Gene - Dec, 6, 2026: verify connect and reconnect subscribe assigned JO/SO streams up front and keep Rescheduled items synced without toggling Show done jobs
    testWidgets(
        'subscribes assigned JO and SO streams on connect/reconnect and keeps Scheduled + Rescheduled items live after closing history',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late JobsSignals jobsSignals;
      final alertedJobs = <JobOrderDto>[];

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);

        // Connector with gatewayUrl configured so canConnect is true, while
        // returning null credentials so no external socket is opened in test.
        final connector = _NullCredentialsConnector();
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: connector,
          replicatedMode: true,
        );

        await PowerSyncService.instance.connectIfConfigured();

        final streamNames = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(
          streamNames,
          containsAll(<String>[
            'assigned_job_orders_history',
            'assigned_service_orders_history',
          ]),
        );

        // Until those newly subscribed streams complete their first sync,
        // hasSynced stays false even if an older checkpoint existed.
        final partialStatus = repDb.currentStatus.copyWith(
          connected: true,
          downloading: false,
          lastSyncedAt: DateTime.now().toUtc(),
        );
        expect(PowerSyncService.instance.isStatusSynced(partialStatus), isFalse);

        jobsSignals = JobsSignals(
          JobRepository(
            appDb.jobOrdersDao,
            api: _ThrowingJobsApi(),
            isReplicatedMode: () => true,
          ),
          onNewJobAlert: alertedJobs.add,
        );
        jobsSignals.setTechnicianEmail(techAEmail);

        // Both a Scheduled JO and a Rescheduled JO arrive during first sync
        // without needing to toggle Show done jobs, and neither triggers a
        // phantom new-job alert during initial hydration.
        await repDb.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, status_remarks, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?, ?)',
          [
            '9101',
            'JO-9101',
            'Scheduled Sub',
            '10 Rizal St',
            'Scheduled',
            null,
            techAEmail,
            '9102',
            'JO-9102',
            'Rescheduled Sub',
            '20 Mabini St',
            'Rescheduled',
            'House closed',
            techAEmail,
          ],
        );

        final waitDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (jobsSignals.filteredJobs.value.length < 2 &&
            DateTime.now().isBefore(waitDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(
          jobsSignals.filteredJobs.value.map((j) => j.id).toSet(),
          equals(<int>{9101, 9102}),
        );
        expect(jobsSignals.scheduledCount.value, 1);
        expect(jobsSignals.rescheduledCount.value, 1);
        expect(alertedJobs, isEmpty);
      });

      // Mount and dispose JobHistoryView (simulating toggling Show done jobs ON
      // then OFF) and verify the stream subscription remains active with no
      // 15-minute eviction expiry.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: JobHistoryView(jobsSignals: jobsSignals),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      await tester.runAsync(() async {
        final jobHistoryStream = repDb.currentStatus.syncStreams?.firstWhere(
          (s) => s.subscription.name == 'assigned_job_orders_history',
        );
        expect(jobHistoryStream, isNotNull);
        expect(jobHistoryStream!.subscription.hasExplicitSubscription, isTrue);

        // Disconnect & clear on logout unsubscribes cleanly, and reconnect
        // re-subscribes both streams automatically.
        await PowerSyncService.instance.disconnectAndClear();
        await PowerSyncService.instance.reconnect();

        final reconnectedNames = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(
          reconnectedNames,
          containsAll(<String>[
            'assigned_job_orders_history',
            'assigned_service_orders_history',
          ]),
        );

        await jobsSignals.dispose();
        await PowerSyncService.instance.resetForTesting();
      });
    });
    */
    /*
    // Gene - Dec, 13, 2026: verify history streams are subscribed on demand with TTL only when viewing history and unsubscribed on exit
    testWidgets(
        'keeps history streams unsubscribed on connect/reconnect and subscribes on demand with TTL only while viewing history',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late JobsSignals jobsSignals;
      final alertedJobs = <JobOrderDto>[];

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);

        final connector = _NullCredentialsConnector();
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: connector,
          replicatedMode: true,
        );

        await PowerSyncService.instance.connectIfConfigured();

        final streamNames = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(streamNames, isNot(contains('assigned_job_orders_history')));
        expect(streamNames, isNot(contains('assigned_service_orders_history')));

        final syncedStatus = repDb.currentStatus.copyWith(
          connected: true,
          downloading: false,
          lastSyncedAt: DateTime.now().toUtc(),
        );
        expect(PowerSyncService.instance.isStatusSynced(syncedStatus), isTrue);

        jobsSignals = JobsSignals(
          JobRepository(
            appDb.jobOrdersDao,
            api: _ThrowingJobsApi(),
            isReplicatedMode: () => true,
          ),
          onNewJobAlert: alertedJobs.add,
        );
        jobsSignals.setTechnicianEmail(techAEmail);

        await repDb.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, status_remarks, assigned_email) '
          'VALUES (?, ?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?, ?)',
          [
            '9101',
            'JO-9101',
            'Scheduled Sub',
            '10 Rizal St',
            'Scheduled',
            null,
            techAEmail,
            '9102',
            'JO-9102',
            'Rescheduled Sub',
            '20 Mabini St',
            'Rescheduled',
            'House closed',
            techAEmail,
          ],
        );

        final waitDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (jobsSignals.filteredJobs.value.length < 2 &&
            DateTime.now().isBefore(waitDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(
          jobsSignals.filteredJobs.value.map((j) => j.id).toSet(),
          equals(<int>{9101, 9102}),
        );
        expect(jobsSignals.scheduledCount.value, 1);
        expect(jobsSignals.rescheduledCount.value, 1);
        expect(alertedJobs, isEmpty);

        // Stop the offline null-credentials sync loop so subscribe() refreshes
        // repDb.currentStatus.syncStreams immediately when JobHistoryView mounts.
        await PowerSyncService.instance.disconnect();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: JobHistoryView(jobsSignals: jobsSignals),
          ),
        ),
      );
      await tester.pump();

      await tester.runAsync(() async {
        final subDeadline = DateTime.now().add(const Duration(seconds: 2));
        var found = false;
        while (DateTime.now().isBefore(subDeadline)) {
          final match = repDb.currentStatus.syncStreams?.where(
            (s) => s.subscription.name == 'assigned_job_orders_history',
          );
          if (match != null && match.isNotEmpty) {
            found = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(found, isTrue);
        final jobHistoryStream = repDb.currentStatus.syncStreams!.firstWhere(
          (s) => s.subscription.name == 'assigned_job_orders_history',
        );
        expect(jobHistoryStream.subscription.hasExplicitSubscription, isTrue);
        expect(jobHistoryStream.subscription.expiresAt, isNotNull);
        final ttlRemaining =
            jobHistoryStream.subscription.expiresAt!.difference(DateTime.now());
        expect(ttlRemaining.inMinutes, greaterThanOrEqualTo(14));
      });

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      await tester.runAsync(() async {
        await PowerSyncService.instance.disconnectAndClear();
        await PowerSyncService.instance.reconnect();

        final reconnectedNames = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(
            reconnectedNames, isNot(contains('assigned_job_orders_history')));
        expect(reconnectedNames,
            isNot(contains('assigned_service_orders_history')));

        await jobsSignals.dispose();
        await PowerSyncService.instance.resetForTesting();
      });
    });
    */
    // Gene - Dec, 15, 2026: verify session stream subscriptions load older Scheduled and Rescheduled JOs right away and survive toggling Show done jobs
    testWidgets(
        'subscribes assigned JO and SO streams on connect/reconnect so older Scheduled and Rescheduled items load without Show done jobs',
        (tester) async {
      late PowerSyncDatabase repDb;
      late AppDatabase appDb;
      late JobsSignals jobsSignals;
      final alertedJobs = <JobOrderDto>[];

      await tester.runAsync(() async {
        repDb = await openReplicatedDb();
        appDb = AppDatabase(repDb);

        final connector = _NullCredentialsConnector();
        PowerSyncService.instance.attachForTesting(
          repDb,
          connector: connector,
          replicatedMode: true,
        );

        await PowerSyncService.instance.connectIfConfigured();

        final streamNames = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(
          streamNames,
          containsAll(<String>[
            'assigned_job_orders_history',
            'assigned_service_orders_history',
          ]),
        );

        // First sync stays incomplete until both session streams finish.
        final partialStatus = repDb.currentStatus.copyWith(
          connected: true,
          downloading: false,
          lastSyncedAt: DateTime.now().toUtc(),
        );
        expect(PowerSyncService.instance.isStatusSynced(partialStatus), isFalse);

        jobsSignals = JobsSignals(
          JobRepository(
            appDb.jobOrdersDao,
            api: _ThrowingJobsApi(),
            isReplicatedMode: () => true,
          ),
          onNewJobAlert: alertedJobs.add,
        );
        jobsSignals.setTechnicianEmail(techAEmail);

        final sixtyDaysAgo = DateTime.now()
            .toUtc()
            .subtract(const Duration(days: 60))
            .toIso8601String();
        await repDb.execute(
          'INSERT INTO job_orders (id, ticket_number, customer_name, address, status, status_remarks, assigned_email, modified_date) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?, ?, ?)',
          [
            '9101',
            'JO-9101',
            'Old Scheduled Sub',
            '10 Rizal St',
            'Scheduled',
            null,
            techAEmail,
            sixtyDaysAgo,
            '9102',
            'JO-9102',
            'Rescheduled Sub',
            '20 Mabini St',
            'Rescheduled',
            'House closed',
            techAEmail,
            sixtyDaysAgo,
          ],
        );

        final waitDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (jobsSignals.allJobs.value.length < 2 &&
            DateTime.now().isBefore(waitDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(
          jobsSignals.allJobs.value.map((j) => j.id).toSet(),
          equals(<int>{9101, 9102}),
        );
        expect(
          jobsSignals.filteredJobs.value.map((j) => j.id).toSet(),
          equals(<int>{9101}),
        );
        expect(jobsSignals.scheduledCount.value, 1);
        expect(jobsSignals.rescheduledCount.value, 1);
        expect(alertedJobs, isEmpty);

        // Stop the offline retry loop so JobHistoryView updates syncStreams right away.
        await PowerSyncService.instance.disconnect();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: JobHistoryView(jobsSignals: jobsSignals),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      await tester.runAsync(() async {
        final jobHistoryStream = repDb.currentStatus.syncStreams?.firstWhere(
          (s) => s.subscription.name == 'assigned_job_orders_history',
        );
        expect(jobHistoryStream, isNotNull);
        expect(jobHistoryStream!.subscription.hasExplicitSubscription, isTrue);
        final expiresAt = jobHistoryStream.subscription.expiresAt;
        expect(
          expiresAt == null || expiresAt.difference(DateTime.now()).inMinutes > 30,
          isTrue,
        );

        await PowerSyncService.instance.disconnectAndClear();
        await PowerSyncService.instance.reconnect();

        final reconnectedNames = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(
          reconnectedNames,
          containsAll(<String>[
            'assigned_job_orders_history',
            'assigned_service_orders_history',
          ]),
        );

        await PowerSyncService.instance.disconnect();
        final pending =
            await PowerSyncService.instance.disconnectAndClearIfClean();
        expect(pending, 0);
        await PowerSyncService.instance.reconnect();

        final cleanNames = repDb.currentStatus.syncStreams
                ?.where((s) => s.subscription.hasExplicitSubscription)
                .map((s) => s.subscription.name)
                .toSet() ??
            const <String>{};
        expect(
          cleanNames,
          containsAll(<String>[
            'assigned_job_orders_history',
            'assigned_service_orders_history',
          ]),
        );

        await jobsSignals.dispose();
        await PowerSyncService.instance.resetForTesting();
      });
    });
  });
}

class _NullCredentialsConnector extends SwitchFiberBackendConnector {
  _NullCredentialsConnector()
      : super(
          endpoint: 'https://powersync.example.com',
          gatewayUrl: 'https://gateway.example.com',
        );

  @override
  Future<PowerSyncCredentials?> fetchCredentials() async => null;

  @override
  Future<void> uploadData(PowerSyncDatabase database) async {
    while (true) {
      final tx = await database.getNextCrudTransaction();
      if (tx == null) break;
      await tx.complete();
    }
  }
}
