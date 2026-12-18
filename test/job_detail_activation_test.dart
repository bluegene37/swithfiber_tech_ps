import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/core/utils/data_url.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/screens/job_order_detail_screen.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';

final _signature = DataUrl.encode(Uint8List.fromList([1, 2, 3]));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late JobsSignals jobsSignals;

  // Gene - Dec, 18, 2026: wait for the async DB stream before rendering JobOrderDetailScreen
  Future<void> waitForJob(WidgetTester tester, int jobId) async {
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (!jobsSignals.allJobs.value.any((j) => j.id == jobId) &&
        DateTime.now().isBefore(deadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(
      jobsSignals.allJobs.value.any((j) => j.id == jobId),
      isTrue,
      reason: 'Timed out waiting for job $jobId in JobsSignals',
    );
  }

  Future<void> pumpDetail(
    WidgetTester tester, {
    required JobOrderDto job,
    void Function(JobOrderDto job)? onOpenReport,
  }) async {
    await tester.runAsync(() async {
      db = AppDatabase.forTesting();
      jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao));
      await db.jobOrdersDao.insertOrUpdateJob(job);
      /*
      await Future<void>.delayed(const Duration(milliseconds: 100));
      */
    });
    await waitForJob(tester, job.id);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: JobOrderDetailScreen(
        jobId: job.id,
        jobsSignals: jobsSignals,
        onOpenReport: onOpenReport,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final uiDeadline = DateTime.now().add(const Duration(seconds: 6));
    while (find.text(job.customerName).evaluate().isEmpty &&
        DateTime.now().isBefore(uiDeadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
  }

  tearDown(() async {
    await jobsSignals.dispose();
    await db.close();
  });

  /*
  JobOrderDto job({String? signature, String? serial}) => JobOrderDto(
        id: 42,
        ticketNumber: 'SF-2026-0042',
        customerName: 'Subscriber Santos',
        address: 'Lot 42, Fiber Street',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        // Gene - Nov, 25, 2026: Seed active Start timestamp so detail CTAs are unlocked for completion flow tests.
        startTimeStamp: DateTime.utc(2026, 11, 25, 8, 0),
        clientSignature: signature,
        modemRouterSN: serial,
      );
  */
  /*
  // Gene - Dec, 13, 2026: allow setting endTimeStamp to test Finish-before-Complete gating
  JobOrderDto job({String? signature, String? serial, DateTime? endTimeStamp}) =>
      JobOrderDto(
        id: 42,
        ticketNumber: 'SF-2026-0042',
        customerName: 'Subscriber Santos',
        address: 'Lot 42, Fiber Street',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        startTimeStamp: DateTime.utc(2026, 11, 25, 8, 0),
        endTimeStamp: endTimeStamp,
        clientSignature: signature,
        modemRouterSN: serial,
      );
  */
  // Gene - Dec, 14, 2026: include required plant, router model, and 3 photos in base fixture
  JobOrderDto job(
          {String? signature, String? serial, DateTime? endTimeStamp}) =>
      JobOrderDto(
        id: 42,
        ticketNumber: 'SF-2026-0042',
        customerName: 'Subscriber Santos',
        address: 'Lot 42, Fiber Street',
        status: 'Scheduled',
        onsiteStatus: 'Scheduled',
        startTimeStamp: DateTime.utc(2026, 11, 25, 8, 0),
        endTimeStamp: endTimeStamp,
        lcp: 'LCP 001',
        nap: 'NAP 001',
        port: 'PORT 001',
        vlan: 'VLAN 100',
        connectionType: 'PPPoE',
        routerModel: 'Huawei 5v5',
        setupImage: _signature,
        boxReadingImage: _signature,
        routerReadingImage: _signature,
        // Gene - Dec, 15, 2026: include required Port Label photo in base JO fixture
        portLabelImage: _signature,
        clientSignature: signature,
        modemRouterSN: serial,
      );

  ElevatedButton ctaButton(WidgetTester tester, String label) =>
      tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.text(label),
          matching: find.byType(ElevatedButton),
        ),
      );

  testWidgets(
      'primary CTA dynamically prompts to fill report when report is pending',
      (tester) async {
    var reportOpened = false;
    await pumpDetail(
      tester,
      job: job(),
      onOpenReport: (_) => reportOpened = true,
    );

    // Dynamic CTA progression: button is interactive and guides user to fill report
    expect(find.text('Fill completion report'), findsOneWidget);
    expect(find.text('Complete job'), findsNothing);
    expect(ctaButton(tester, 'Fill completion report').onPressed, isNotNull,
        reason: 'a pending report must provide an active CTA to fill report');
    // The step now reads on the sticky bar itself.
    expect(find.textContaining('Step 1 of 2'), findsOneWidget);

    await tester.tap(find.text('Fill completion report'));
    await tester.pump();
    expect(reportOpened, isTrue, reason: 'tapping CTA must open the report');
  });

  testWidgets('a signature without a serial still requires completing report',
      (tester) async {
    await pumpDetail(tester, job: job(signature: _signature));
    expect(find.text('Fill completion report'), findsOneWidget);
    expect(find.text('Complete job'), findsNothing);
  });

  // Gene - Dec, 13, 2026: require both filed report and finished work timing before Complete job unlocks
  testWidgets(
      'primary CTA shows Finish work while timing is running even after report is filed',
      (tester) async {
    await pumpDetail(tester,
        job: job(signature: _signature, serial: 'HWTC8829104'));

    expect(find.text('Finish work'), findsOneWidget);
    expect(find.text('Complete job'), findsNothing);
    expect(ctaButton(tester, 'Finish work').onPressed, isNotNull);
  });

  testWidgets(
      'primary CTA switches to Complete job once report is filed and timing finished',
      (tester) async {
    await pumpDetail(
      tester,
      job: job(
        signature: _signature,
        serial: 'HWTC8829104',
        endTimeStamp: DateTime.utc(2026, 11, 25, 9, 0),
      ),
    );

    expect(find.text('Complete job'), findsOneWidget);
    expect(ctaButton(tester, 'Complete job').onPressed, isNotNull,
        reason:
            'a filed report must unlock Complete job after timing finishes');
    expect(find.textContaining('Report filed'), findsOneWidget);
  });

  testWidgets('opening the report leaves this screen on the stack',
      (tester) async {
    // Regression: the detail screen used to pop itself before handing off to
    // the report, so backing out of the report landed on the job list.
    // It must be pushed, not the root route, or there is nothing to pop.
    final target = job();
    var opened = 0;

    await tester.runAsync(() async {
      db = AppDatabase.forTesting();
      jobsSignals = JobsSignals(JobRepository(db.jobOrdersDao));
      await db.jobOrdersDao.insertOrUpdateJob(target);
      /*
      await Future<void>.delayed(const Duration(milliseconds: 100));
      */
    });
    await waitForJob(tester, target.id);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => JobOrderDetailScreen(
                    jobId: target.id,
                    jobsSignals: jobsSignals,
                    onOpenReport: (_) => opened++,
                  ),
                ),
              ),
              child: const Text('open job'),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    // Stand on the job list, then open the job: the real route stack.
    await tester.tap(find.text('open job'));
    await tester.pumpAndSettle();
    expect(find.byType(JobOrderDetailScreen), findsOneWidget);

    await tester.tap(find.text('Fill completion report'));
    await tester.pumpAndSettle();

    expect(opened, 1, reason: 'the report was requested');
    expect(find.byType(JobOrderDetailScreen), findsOneWidget,
        reason: 'the job detail screen must stay on the stack, so that '
            'backing out of the report returns here rather than to the '
            'job list');
  });
}
