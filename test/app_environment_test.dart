// Gene - Dec, 11, 2026: unit, widget, and responsive layout tests for staging environment indicators
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/database/daos/lcp_nap_dao.dart';
import 'package:swithfiber_tech_ps/core/network/api_client.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/storage/secure_storage_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/app_environment.dart';
import 'package:swithfiber_tech_ps/core/widgets/staging_environment_banner.dart';
import 'package:swithfiber_tech_ps/features/auth/models/user_model.dart';
import 'package:swithfiber_tech_ps/features/auth/screens/login_screen.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/repositories/lcp_nap_repository.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/signals/lcp_nap_signals.dart';
import 'package:swithfiber_tech_ps/features/settings/screens/settings_screen.dart';
import 'package:swithfiber_tech_ps/features/settings/signals/settings_signals.dart';
import 'package:swithfiber_tech_ps/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    DraftStorageService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    SettingsSignals.instance.themeMode.value = ThemeMode.light;
    AppEnvironment.instance.resetForTesting();
  });

  tearDown(() {
    DraftStorageService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    SettingsSignals.instance.themeMode.value = ThemeMode.light;
    AppEnvironment.instance.resetForTesting();
  });

  group('AppEnvironment classification', () {
    test('production API with empty PowerSync stays production (REST mode)', () {
      final status = AppEnvironment.evaluate(
        apiUrl: 'https://admin.switchfiber.ph/api',
      );
      expect(status.isProduction, isTrue);
      expect(status.isNonProduction, isFalse);
      expect(status.apiIsStaging, isFalse);
      expect(status.powerSyncIsStaging, isFalse);
      expect(status.bannerTitle, isEmpty);
    });

    test('production API + explicit port 443 + mixed case is production', () {
      final status = AppEnvironment.evaluate(
        apiUrl: 'HTTPS://ADMIN.SWITCHFIBER.PH:443/api',
        powerSyncEndpoint: 'https://sync.switchfiber.ph',
        powerSyncGatewayUrl: 'https://gateway.switchfiber.ph:8081',
      );
      expect(status.isProduction, isTrue);
      expect(status.apiIsStaging, isFalse);
      expect(status.powerSyncIsStaging, isFalse);
    });

    test('production PowerSync hosts are recognized as production', () {
      for (final url in const [
        'https://sync.switchfiber.ph',
        'https://gateway.switchfiber.ph:8081',
        'https://powersync.switchfiber.ph',
        'wss://sync.switchfiber.ph',
      ]) {
        expect(
          AppEnvironment.isProductionPowerSyncUrl(url),
          isTrue,
          reason: '$url should be treated as production',
        );
      }
    });

    test('non-production API URLs trigger staging API detection', () {
      for (final url in const [
        'http://admin.switchfiber.ph/api',
        'https://admin.switchfiber.ph:8090/api',
        'https://staging.switchfiber.ph/api',
        'https://192.0.2.10:8090/api',
        'http://localhost:5000/api',
        '',
      ]) {
        final status = AppEnvironment.evaluate(apiUrl: url);
        expect(
          status.apiIsStaging,
          isTrue,
          reason: '$url should be flagged as staging API',
        );
        expect(status.powerSyncIsStaging, isFalse);
        expect(status.isNonProduction, isTrue);
        expect(status.bannerTitle, 'STAGING · API SERVER');
      }
    });

    test('non-production PowerSync URLs trigger staging PowerSync detection',
        () {
      for (final url in const [
        'https://staging-sync.switchfiber.ph',
        'https://sync.staging.switchfiber.ph',
        'https://stg2.switchfiber.ph',
        'https://dev-gateway.switchfiber.ph',
        'https://qa.switchfiber.ph',
        'https://uat.switchfiber.ph',
        'https://192.0.2.10:8080',
        'http://sync.switchfiber.ph',
        'http://localhost:8081',
        'https://demo.example.com',
        '192.0.2.10:8080',
        'localhost:8081',
      ]) {
        final status = AppEnvironment.evaluate(
          apiUrl: 'https://admin.switchfiber.ph/api',
          powerSyncEndpoint: url,
        );
        expect(
          status.apiIsStaging,
          isFalse,
          reason: 'API is production for $url',
        );
        expect(
          status.powerSyncIsStaging,
          isTrue,
          reason: '$url should be flagged as staging PowerSync',
        );
        expect(status.isNonProduction, isTrue);
        expect(status.bannerTitle, 'STAGING · POWERSYNC');
      }
    });

    test('both API and PowerSync non-production shows combined banner title',
        () {
      final status = AppEnvironment.evaluate(
        apiUrl: 'https://staging.switchfiber.ph/api',
        powerSyncEndpoint: 'https://sync.switchfiber.ph',
        powerSyncGatewayUrl: 'https://192.0.2.10:8081',
      );
      expect(status.apiIsStaging, isTrue);
      expect(status.powerSyncIsStaging, isTrue);
      expect(status.bannerTitle, 'STAGING · API & POWERSYNC');
      expect(status.displayPowerSyncUrl, 'https://192.0.2.10:8081');
    });

    test('APP_ENV forces staging except for prod/production', () {
      final stagingEnv = AppEnvironment.evaluate(
        apiUrl: 'https://admin.switchfiber.ph/api',
        powerSyncEndpoint: 'https://sync.switchfiber.ph',
        appEnv: 'staging',
      );
      expect(stagingEnv.forcedNonProduction, isTrue);
      expect(stagingEnv.isNonProduction, isTrue);
      expect(stagingEnv.bannerTitle, 'STAGING ENVIRONMENT');

      final devEnv = AppEnvironment.evaluate(
        apiUrl: 'https://admin.switchfiber.ph/api',
        appEnv: 'dev',
      );
      expect(devEnv.forcedNonProduction, isTrue);
      expect(devEnv.bannerTitle, 'STAGING ENVIRONMENT');

      final prodEnvWithStagingUrl = AppEnvironment.evaluate(
        apiUrl: 'https://admin.switchfiber.ph/api',
        powerSyncEndpoint: 'https://192.0.2.10:8080',
        appEnv: 'production',
      );
      expect(prodEnvWithStagingUrl.forcedNonProduction, isFalse);
      expect(prodEnvWithStagingUrl.powerSyncIsStaging, isTrue);
      expect(prodEnvWithStagingUrl.isNonProduction, isTrue);
    });

    test('PRODUCTION_POWERSYNC_HOSTS allowlist supports host and host:port', () {
      final hosts = AppEnvironment.parseProductionHosts(
        'https://sync.example.com/path, gateway.example.com:8443',
      );
      expect(hosts, containsAll(['sync.example.com', 'gateway.example.com:8443']));

      final matched = AppEnvironment.evaluate(
        apiUrl: 'https://admin.switchfiber.ph/api',
        powerSyncEndpoint: 'https://sync.example.com',
        powerSyncGatewayUrl: 'https://gateway.example.com:8443',
        productionPowerSyncHosts:
            'https://sync.example.com/api, gateway.example.com:8443',
      );
      expect(matched.isProduction, isTrue);

      final mismatchedPort = AppEnvironment.evaluate(
        apiUrl: 'https://admin.switchfiber.ph/api',
        powerSyncGatewayUrl: 'https://gateway.example.com:9000',
        productionPowerSyncHosts: 'gateway.example.com:8443',
      );
      expect(mismatchedPort.powerSyncIsStaging, isTrue);
    });

    test('reactive singleton updates from API, PowerSync, and storage helpers',
        () async {
      final env = AppEnvironment.instance;
      expect(env.status.value.isProduction, isTrue);

      env.setApiUrl('https://staging.switchfiber.ph/api');
      expect(env.status.value.apiIsStaging, isTrue);
      expect(env.status.value.bannerTitle, 'STAGING · API SERVER');

      env.setStoredPowerSyncEndpoint('https://192.0.2.10:8080');
      expect(env.status.value.powerSyncIsStaging, isTrue);
      expect(env.status.value.bannerTitle, 'STAGING · API & POWERSYNC');

      env.setApiUrl(AppConstants.defaultBaseUrl);
      expect(env.status.value.apiIsStaging, isFalse);
      expect(env.status.value.powerSyncIsStaging, isTrue);
      expect(env.status.value.bannerTitle, 'STAGING · POWERSYNC');

      env.setStoredPowerSyncEndpoint(null);
      env.setStoredPowerSyncGatewayUrl('https://dev-gw.switchfiber.ph');
      expect(env.status.value.powerSyncIsStaging, isTrue);

      await SecureStorageService.instance.saveBaseUrl(
        'https://192.0.2.20:8090/api',
      );
      expect(env.status.value.apiIsStaging, isTrue);

      await SecureStorageService.instance.savePowerSyncGatewayUrl('');
      expect(env.status.value.powerSyncIsStaging, isFalse);

      ApiClient.instance.setBaseUrl(AppConstants.defaultBaseUrl);
      expect(env.status.value.isProduction, isTrue);
    });
  });

  group('StagingEnvironmentBanner widget', () {
    testWidgets('hidden in production and preserves inner top padding',
        (tester) async {
      double? innerTopPadding;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(padding: EdgeInsets.only(top: 44)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Theme(
              data: AppTheme.lightTheme,
              child: StagingEnvironmentBanner(
                statusOverride: const AppEnvironmentStatus(
                  apiIsStaging: false,
                  powerSyncIsStaging: false,
                  forcedNonProduction: false,
                  apiUrl: 'https://admin.switchfiber.ph/api',
                  powerSyncEndpoint: '',
                  powerSyncGatewayUrl: '',
                  appEnv: '',
                ),
                child: Builder(
                  builder: (context) {
                    innerTopPadding = MediaQuery.paddingOf(context).top;
                    return const Text('Inner content');
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('staging_environment_banner')),
        findsNothing,
      );
      expect(innerTopPadding, 44);
    });

    testWidgets(
        'visible in staging and removes top padding from inner child route',
        (tester) async {
      double? innerTopPadding;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(padding: EdgeInsets.only(top: 44)),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Theme(
              data: AppTheme.lightTheme,
              child: StagingEnvironmentBanner(
                statusOverride: const AppEnvironmentStatus(
                  apiIsStaging: false,
                  powerSyncIsStaging: true,
                  forcedNonProduction: false,
                  apiUrl: 'https://admin.switchfiber.ph/api',
                  powerSyncEndpoint: 'https://192.0.2.10:8080',
                  powerSyncGatewayUrl: '',
                  appEnv: '',
                ),
                child: Builder(
                  builder: (context) {
                    innerTopPadding = MediaQuery.paddingOf(context).top;
                    return const Text('Inner content');
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('staging_environment_banner')),
        findsOneWidget,
      );
      expect(find.text('STAGING · POWERSYNC'), findsOneWidget);
      expect(innerTopPadding, 0);
    });

    testWidgets(
        'SwitchFiberTechApp displays staging banner on Login, Shell, and pushed routes',
        (tester) async {
      final db = AppDatabase.forTesting();
      final jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao));
      final lcpNapSignals =
          LcpNapSignals(LcpNapRepository(LcpNapLocationsDao(db)));
      final authSignals = AuthSignals.instance;
      authSignals.currentUser.value = null;

      addTearDown(() async {
        await tester.runAsync(() async {
          await lcpNapSignals.dispose();
          await jobsSignals.dispose();
          await db.close();
        });
      });

      AppEnvironment.instance.setStatusForTesting(
        const AppEnvironmentStatus(
          apiIsStaging: false,
          powerSyncIsStaging: true,
          forcedNonProduction: false,
          apiUrl: 'https://admin.switchfiber.ph/api',
          powerSyncEndpoint: 'https://192.0.2.10:8080',
          powerSyncGatewayUrl: '',
          appEnv: '',
        ),
      );

      await tester.pumpWidget(
        SwitchFiberTechApp(
          authSignals: authSignals,
          jobsSignals: jobsSignals,
          lcpNapSignals: lcpNapSignals,
          showSplash: false,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey('staging_environment_banner')),
        findsOneWidget,
      );
      expect(find.text('STAGING · POWERSYNC'), findsWidgets);

      // Sign in -> TechnicianShell still shows the top staging banner.
      authSignals.currentUser.value = UserModel(
        id: 101,
        username: 'tech_staging',
        fname: 'Test',
        lname: 'Tech',
        email: 'tech@switchfiber.ph',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byKey(const ValueKey('staging_environment_banner')),
        findsOneWidget,
      );

      // Push a detail-like route -> staging banner remains visible above it.
      final navigatorContext = tester.element(find.byType(Navigator).first);
      Navigator.of(navigatorContext).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Job Details')),
            body: const Center(child: Text('Pushed Detail Body')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Pushed Detail Body'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('staging_environment_banner')),
        findsOneWidget,
      );

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('LoginScreen & SettingsScreen staging details', () {
    testWidgets(
        'LoginScreen renders amber pill with masked hosts in staging and standard pill in production',
        (tester) async {
      AppEnvironment.instance.setStatusForTesting(
        const AppEnvironmentStatus(
          apiIsStaging: true,
          powerSyncIsStaging: true,
          forcedNonProduction: false,
          apiUrl: 'https://192.0.2.10:8090/api',
          powerSyncEndpoint: 'https://staging-sync.switchfiber.ph',
          powerSyncGatewayUrl: '',
          appEnv: '',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const LoginScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('login_environment_pill')), findsOneWidget);
      expect(find.text('STAGING · API & POWERSYNC'), findsOneWidget);
      expect(find.text('Server: 192.***.***.***:8090'), findsOneWidget);
      expect(find.text('PowerSync: st***.ph'), findsOneWidget);
      expect(find.textContaining('192.0.2.10'), findsNothing);
      expect(find.textContaining('staging-sync.switchfiber.ph'), findsNothing);

      // Switch back to production -> staging labels disappear.
      AppEnvironment.instance.setStatusForTesting(
        const AppEnvironmentStatus(
          apiIsStaging: false,
          powerSyncIsStaging: false,
          forcedNonProduction: false,
          apiUrl: 'https://admin.switchfiber.ph/api',
          powerSyncEndpoint: 'https://sync.switchfiber.ph',
          powerSyncGatewayUrl: '',
          appEnv: '',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('STAGING · API & POWERSYNC'), findsNothing);
      expect(find.text('Server: ad***.ph'), findsOneWidget);
      expect(find.textContaining('PowerSync:'), findsNothing);
    });

    testWidgets(
        'SettingsScreen shows Sync Environment, staging notice, and masked PowerSync host when staging',
        (tester) async {
      final db = AppDatabase.forTesting();
      final jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao));
      addTearDown(() async {
        await jobsSignals.dispose();
        await db.close();
      });

      AppEnvironment.instance.setStatusForTesting(
        const AppEnvironmentStatus(
          apiIsStaging: false,
          powerSyncIsStaging: true,
          forcedNonProduction: false,
          apiUrl: 'https://admin.switchfiber.ph/api',
          powerSyncEndpoint: 'https://192.0.2.44:8080',
          powerSyncGatewayUrl: '',
          appEnv: '',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: SettingsScreen(
            authSignals: AuthSignals.instance,
            jobsSignals: jobsSignals,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Sync Environment'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Sync Environment'), findsOneWidget);
      expect(find.text('Staging (non-production)'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings_powersync_masked_host')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('settings_staging_notice')),
        findsOneWidget,
      );
      expect(find.text('STAGING · POWERSYNC'), findsOneWidget);
      expect(
        find.text('Connected to a non-production PowerSync server.'),
        findsOneWidget,
      );
      expect(find.text('PowerSync: 192.***.***.***:8080'), findsOneWidget);
      expect(find.textContaining('192.0.2.44'), findsNothing);

      // Switching back to production hides staging rows/notices.
      AppEnvironment.instance.setStatusForTesting(
        const AppEnvironmentStatus(
          apiIsStaging: false,
          powerSyncIsStaging: false,
          forcedNonProduction: false,
          apiUrl: 'https://admin.switchfiber.ph/api',
          powerSyncEndpoint: 'https://sync.switchfiber.ph',
          powerSyncGatewayUrl: '',
          appEnv: '',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('settings_staging_notice')), findsNothing);
      expect(
        find.byKey(const ValueKey('settings_powersync_masked_host')),
        findsNothing,
      );
      expect(find.text('Sync Environment'), findsNothing);
    });
  });

  group('Phone-width staging UI overflow checks (1.0 / 1.3 / 2.0)', () {
    Future<List<String>> checkOverflows(
      WidgetTester tester, {
      required double width,
      required double scale,
      required ThemeData theme,
      required Widget home,
      Future<void> Function(WidgetTester tester)? interact,
    }) async {
      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = Size(width * 3.0, 840 * 3.0);
      addTearDown(tester.view.reset);

      final errors = <String>[];
      final original = FlutterError.onError;
      FlutterError.onError = (details) => errors.add(details.toString());
      addTearDown(() => FlutterError.onError = original);

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (context, child) {
            if (child == null) return const SizedBox.shrink();
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
              ),
              child: StagingEnvironmentBanner(child: child),
            );
          },
          home: home,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      if (interact != null) {
        await interact(tester);
        await tester.pump(const Duration(milliseconds: 300));
      }
      FlutterError.onError = original;
      expect(tester.takeException(), isNull);
      return errors.where((e) => e.contains('overflowed')).toList();
    }

    for (final width in const [360.0, 402.0]) {
      for (final scale in const [1.0, 1.3, 2.0]) {
        for (final isDark in const [false, true]) {
          final mode = isDark ? 'dark' : 'light';
          final theme = isDark ? AppTheme.darkTheme : AppTheme.lightTheme;

          testWidgets(
              'StagingEnvironmentBanner + LoginScreen fits at ${width}dp scale $scale ($mode)',
              (tester) async {
            AppEnvironment.instance.setStatusForTesting(
              const AppEnvironmentStatus(
                apiIsStaging: true,
                powerSyncIsStaging: true,
                forcedNonProduction: false,
                apiUrl: 'https://192.0.2.10:8090/api',
                powerSyncEndpoint: 'https://staging-sync.switchfiber.ph',
                powerSyncGatewayUrl: '',
                appEnv: '',
              ),
            );

            final overflows = await checkOverflows(
              tester,
              width: width,
              scale: scale,
              theme: theme,
              home: const LoginScreen(),
            );
            expect(overflows, isEmpty, reason: overflows.join('\n'));
            expect(
              find.byKey(const ValueKey('staging_environment_banner')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('login_environment_pill')),
              findsOneWidget,
            );
          });

          testWidgets(
              'StagingEnvironmentBanner + SettingsScreen fits at ${width}dp scale $scale ($mode)',
              (tester) async {
            final db = AppDatabase.forTesting();
            final jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao));
            addTearDown(() async {
              await jobsSignals.dispose();
              await db.close();
            });

            AppEnvironment.instance.setStatusForTesting(
              const AppEnvironmentStatus(
                apiIsStaging: true,
                powerSyncIsStaging: true,
                forcedNonProduction: false,
                apiUrl: 'https://192.0.2.10:8090/api',
                powerSyncEndpoint: 'https://staging-sync.switchfiber.ph',
                powerSyncGatewayUrl: '',
                appEnv: '',
              ),
            );

            final overflows = await checkOverflows(
              tester,
              width: width,
              scale: scale,
              theme: theme,
              home: SettingsScreen(
                authSignals: AuthSignals.instance,
                jobsSignals: jobsSignals,
              ),
              interact: (t) async {
                await t.scrollUntilVisible(
                  find.byKey(const ValueKey('settings_powersync_masked_host')),
                  250,
                  scrollable: find.byType(Scrollable).first,
                );
              },
            );
            expect(overflows, isEmpty, reason: overflows.join('\n'));
            expect(
              find.byKey(const ValueKey('staging_environment_banner')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('settings_staging_notice')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('settings_powersync_masked_host')),
              findsOneWidget,
            );
          });
        }
      }
    }
  });
}
