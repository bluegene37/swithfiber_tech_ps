import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/reports/signals/report_signals.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late JobRepository repository;
  late JobsSignals signals;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  setUp(() async {
    db = AppDatabase.forTesting();
    repository = JobRepository(db.jobOrdersDao);
    signals = JobsSignals(repository);
    await db.jobOrdersDao.insertAllJobs([
      JobOrderDto(
        id: 1,
        ticketNumber: 'SF-1',
        customerName: 'Juan',
        address: 'Lot 1',
        status: 'Scheduled',
        assignedEmail: 'office.assigned@switchfiber.ph',
      ),
      JobOrderDto(
        id: 2,
        ticketNumber: 'SF-2',
        customerName: 'Maria',
        address: 'Lot 2',
        status: 'Confirmed',
        dateInstalled: DateTime(2026, 8, 1),
      ),
    ]);
    await settle();
  });

  tearDown(() async {
    await signals.dispose();
    await db.close();
  });

  test('activating moves a job out of the queue and into the history',
      () async {
    // Gene - Dec, 5, 2026: assign test jobs 1 and 2 to tech@switchfiber.ph since open queues now filter by technicianEmail
    await db.jobOrdersDao.insertAllJobs([
      JobOrderDto(
        id: 1,
        ticketNumber: 'SF-1',
        customerName: 'Juan',
        address: 'Lot 1',
        status: 'Scheduled',
        assignedEmail: 'tech@switchfiber.ph',
      ),
      JobOrderDto(
        id: 2,
        ticketNumber: 'SF-2',
        customerName: 'Maria',
        address: 'Lot 2',
        status: 'Confirmed',
        assignedEmail: 'tech@switchfiber.ph',
        dateInstalled: DateTime(2026, 8, 1),
      ),
    ]);
    await settle();
    signals.setTechnicianEmail('tech@switchfiber.ph');
    expect(signals.scheduledCount.value, 2);
    expect(signals.historyJobs.value, isEmpty);

    final job = signals.allJobs.value.firstWhere((j) => j.id == 1);
    await signals.activateJob(job);
    await settle();

    final updated = signals.allJobs.value.firstWhere((j) => j.id == 1);
    expect(updated.status, 'Activated');
    expect(updated.isActivated, isTrue);
    expect(updated.onsiteStatus, 'Done');
    expect(updated.isSynced, isFalse, reason: 'queued for sync');
    expect(updated.dateInstalled, isNotNull);

    expect(signals.scheduledCount.value, 1);
    expect(signals.filteredJobs.value.map((j) => j.id), [2]);
    expect(signals.historyJobs.value.map((j) => j.id), [1]);
  });

  test('activation records the technician who did it', () async {
    signals.setTechnicianEmail('tech@switchfiber.ph');
    await signals
        .activateJob(signals.allJobs.value.firstWhere((j) => j.id == 1));
    await settle();

    final updated = signals.allJobs.value.firstWhere((j) => j.id == 1);
    /*
    expect(updated.assignedEmail, 'tech@switchfiber.ph');
    expect(updated.toApiJson()['assignedEmail'], 'tech@switchfiber.ph',
        reason: 'the stamp must reach the server');
    */
    // Gene - Dec, 13, 2026: v14 records tech email in modified_by without overwriting assigned_email or sending assigned_team_id
    expect(updated.assignedEmail, 'office.assigned@switchfiber.ph');
    expect(updated.modifiedBy, 'tech@switchfiber.ph');
    expect(updated.toApiJson()['modifiedBy'], 'tech@switchfiber.ph',
        reason: 'the tech email audit stamp must reach the server');
    expect(updated.toApiJson().containsKey('assignedTeamId'), isFalse);
  });

  test('an existing install date is kept on activation', () async {
    signals.setTechnicianEmail('tech@switchfiber.ph');
    await signals
        .activateJob(signals.allJobs.value.firstWhere((j) => j.id == 2));
    await settle();

    final updated = signals.allJobs.value.firstWhere((j) => j.id == 2);
    expect(updated.dateInstalled, DateTime(2026, 8, 1));
  });

  test('without a technician email the assignment is left untouched', () async {
    await signals
        .activateJob(signals.allJobs.value.firstWhere((j) => j.id == 1));
    await settle();

    final updated = signals.allJobs.value.firstWhere((j) => j.id == 1);
    expect(updated.isActivated, isTrue);
    expect(updated.assignedEmail, 'office.assigned@switchfiber.ph');
  });

  test('activating an activated job is a no-op', () async {
    signals.setTechnicianEmail('tech@switchfiber.ph');
    final job = signals.allJobs.value.firstWhere((j) => j.id == 1);
    await signals.activateJob(job);
    await settle();
    final once = signals.allJobs.value.firstWhere((j) => j.id == 1);

    signals.setTechnicianEmail('someone.else@switchfiber.ph');
    await signals.activateJob(once);
    await settle();
    final twice = signals.allJobs.value.firstWhere((j) => j.id == 1);
    /*
    expect(twice.assignedEmail, 'tech@switchfiber.ph');
    */
    // Gene - Dec, 13, 2026: activation still preserves assignedEmail and keeps first modifiedBy on no-op
    expect(twice.assignedEmail, 'office.assigned@switchfiber.ph');
    expect(twice.modifiedBy, 'tech@switchfiber.ph');
  });

  test(
      'submitting a completion report does not auto-update status; completeJob marks it completed',
      () async {
    final report = ReportSignals();
    report.setJobOrder(signals.allJobs.value.firstWhere((j) => j.id == 1));
    /*
    report.setSignature('data:image/png;base64,abc');
    report.routerSerial.value = 'SN-12345';
    */
    // Gene - Dec, 18, 2026: fill LCP, NAP, NAP Port, routerModel, and 3 required report photos before completing job
    report
      ..lcp.value = 'LCP 01'
      ..nap.value = 'NAP-01'
      ..napPort.value = 'PORT 001'
      ..routerModel.value = 'Huawei 5v5'
      ..routerSerial.value = 'SN-12345'
      ..setPhoto(JobPhoto.setup, 'data:image/png;base64,abc')
      ..setPhoto(JobPhoto.boxReading, 'data:image/png;base64,abc')
      ..setPhoto(JobPhoto.routerReading, 'data:image/png;base64,abc')
      ..setSignature('data:image/png;base64,abc');
    final ok = await report.submitReport(repository,
        technicianEmail: 'tech@switchfiber.ph');
    await settle();

    expect(ok, isTrue);
    final reportFiled = signals.allJobs.value.firstWhere((j) => j.id == 1);
    expect(reportFiled.isScheduled, isTrue,
        reason: 'report does not auto-update status');
    expect(reportFiled.onsiteStatus, 'Done');
    /*
    expect(reportFiled.assignedEmail, 'tech@switchfiber.ph');
    */
    // Gene - Dec, 13, 2026: report submission stamps modifiedBy instead of overwriting assignedEmail
    expect(reportFiled.assignedEmail, 'office.assigned@switchfiber.ph');
    expect(reportFiled.modifiedBy, 'tech@switchfiber.ph');
    expect(reportFiled.hasCompletedReport, isTrue);

    // Let the Mark as Completed action do the work:
    await signals.completeJob(reportFiled);
    await settle();

    final completed = signals.allJobs.value.firstWhere((j) => j.id == 1);
    expect(completed.isCompleted, isTrue);
  });
}
