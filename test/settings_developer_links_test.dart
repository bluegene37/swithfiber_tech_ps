import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/constants/app_constants.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/services/draft_storage_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/auth/signals/auth_signals.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/services/job_orders_api.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/settings/screens/settings_screen.dart';
import 'package:swithfiber_tech_ps/features/settings/signals/settings_signals.dart';

class _QuietJobsApi extends JobOrdersApi {
  @override
  Future<List<Map<String, dynamic>>> fetchByStatus(String status) async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusAssigned({
    required String status,
    String? assignedEmail,
  }) async =>
      [];

  @override
  Future<List<Map<String, dynamic>>> fetchByStatusDate({
    String? status,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async =>
      [];

  @override
  Future<Map<String, dynamic>?> fetchById(int id) async => null;

  @override
  Future<void> update(int id, Map<String, dynamic> body) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const urlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');
  const secureStorageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  late AppDatabase db;
  late JobsSignals jobsSignals;
  late List<String> launchedUrls;
  late bool launchResult;

  setUp(() {
    DraftStorageService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    SettingsSignals.instance.themeMode.value = ThemeMode.light;
    db = AppDatabase.forTesting();
    jobsSignals =
        JobsSignals(JobRepository(db.jobOrdersDao, api: _QuietJobsApi()));
    launchedUrls = <String>[];
    launchResult = true;

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(urlLauncherChannel, (call) async {
      if (call.method == 'launch' || call.method == 'launchUrl') {
        final args = call.arguments;
        final url = args is Map ? args['url']?.toString() : args?.toString();
        if (url != null) launchedUrls.add(url);
        return launchResult;
      }
      if (call.method == 'canLaunch') return true;
      return launchResult;
    });
    messenger.setMockMethodCallHandler(secureStorageChannel, (_) async => null);
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(urlLauncherChannel, null);
    messenger.setMockMethodCallHandler(secureStorageChannel, null);
    DraftStorageService.instance.resetForTesting();
    AuthSignals.instance.currentUser.value = null;
    SettingsSignals.instance.themeMode.value = ThemeMode.light;
    await jobsSignals.dispose();
    await db.close();
  });

  testWidgets(
      'SettingsScreen renders Developer links with >=48dp targets and opens URLs',
      (tester) async {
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

    final genexisRow =
        find.byKey(const ValueKey('settings_developer_genexis_row'));
    final harmonyRow =
        find.byKey(const ValueKey('settings_developer_harmony_row'));

    await tester.scrollUntilVisible(
      find.text('DEVELOPER'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('DEVELOPER'), findsOneWidget);

    await tester.scrollUntilVisible(
      genexisRow,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(genexisRow, findsOneWidget);
    expect(find.text(AppConstants.developerPrimaryName), findsOneWidget);
    expect(find.text(AppConstants.developerPrimaryDisplayUrl), findsOneWidget);
    expect(tester.getSize(genexisRow).height, greaterThanOrEqualTo(48));

    await tester.scrollUntilVisible(
      harmonyRow,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(harmonyRow, findsOneWidget);
    expect(find.text(AppConstants.developerSecondaryName), findsOneWidget);
    expect(
      find.text(AppConstants.developerSecondaryDisplayUrl),
      findsOneWidget,
    );
    expect(tester.getSize(harmonyRow).height, greaterThanOrEqualTo(48));

    await tester.tap(genexisRow);
    await tester.pumpAndSettle();
    await tester.tap(harmonyRow);
    await tester.pumpAndSettle();

    expect(
      launchedUrls,
      [
        AppConstants.developerPrimaryUrl,
        AppConstants.developerSecondaryUrl,
      ],
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('SettingsScreen shows snackbar when developer URL launch fails',
      (tester) async {
    launchResult = false;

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

    final genexisRow =
        find.byKey(const ValueKey('settings_developer_genexis_row'));
    await tester.scrollUntilVisible(
      genexisRow,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(genexisRow);
    await tester.pumpAndSettle();

    expect(
      find.text('Could not open ${AppConstants.developerPrimaryUrl}'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
      'Developer section renders cleanly in dark mode at 200% text scale',
      (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final errors = <String>[];
    final originalOnError = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details.toString());
    addTearDown(() => FlutterError.onError = originalOnError);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: SettingsScreen(
            authSignals: AuthSignals.instance,
            jobsSignals: jobsSignals,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final genexisRow =
        find.byKey(const ValueKey('settings_developer_genexis_row'));
    final harmonyRow =
        find.byKey(const ValueKey('settings_developer_harmony_row'));

    await tester.scrollUntilVisible(
      genexisRow,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text(AppConstants.developerPrimaryName), findsOneWidget);
    expect(find.text(AppConstants.developerPrimaryDisplayUrl), findsOneWidget);

    await tester.scrollUntilVisible(
      harmonyRow,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    FlutterError.onError = originalOnError;
    tester.takeException();
    expect(errors, isEmpty, reason: errors.join('\n'));
    expect(find.text(AppConstants.developerSecondaryName), findsOneWidget);
    expect(
      find.text(AppConstants.developerSecondaryDisplayUrl),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
