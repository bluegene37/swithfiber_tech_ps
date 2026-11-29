import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:swithfiber_tech_ps/core/database/app_database.dart';
import 'package:swithfiber_tech_ps/core/widgets/loading_states.dart';
import 'package:swithfiber_tech_ps/features/jobs/repositories/job_repository.dart';
import 'package:swithfiber_tech_ps/features/jobs/signals/jobs_signals.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/repositories/lcp_nap_repository.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/signals/lcp_nap_signals.dart';

/// Repositories whose remote fetch completes only when the test says so,
/// letting each phase transition be observed deterministically.
class _FakeJobRepository extends JobRepository {
  final fetchGate = Completer<void>();

  _FakeJobRepository(super.dao);

  @override
  Future<void> fetchRemoteJobs({String? technicianEmail}) => fetchGate.future;
}

class _FakeLcpNapRepository extends LcpNapRepository {
  final fetchGate = Completer<void>();

  _FakeLcpNapRepository(super.dao);

  @override
  Future<void> fetchRemoteLocations() => fetchGate.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting();
  });

  group('First-load phase sequence (downloading -> skeleton -> ready)', () {
    test('JobsSignals walks the phases on an initial fetch of an empty cache',
        () async {
      final repository = _FakeJobRepository(db.jobOrdersDao);
      final signals = JobsSignals(repository);

      expect(signals.loadPhase.value, DataLoadPhase.ready);

      final fetch = signals.fetchRemote(initial: true);
      expect(signals.loadPhase.value, DataLoadPhase.downloading);

      repository.fetchGate.complete();
      // Let the fetch future resolve so the skeleton pass begins.
      await Future<void>.delayed(Duration.zero);
      expect(signals.loadPhase.value, DataLoadPhase.skeleton);

      await fetch;
      expect(signals.loadPhase.value, DataLoadPhase.ready);

      await signals.dispose();
      await db.close();
    });

    test('JobsSignals skips the phases when Drift already holds jobs',
        () async {
      // Seed through the real repository so the Drift stream hydrates allJobs.
      final seeder = JobRepository(db.jobOrdersDao);
      await seeder.seedSampleJobs();

      final repository = _FakeJobRepository(db.jobOrdersDao);
      final signals = JobsSignals(repository);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(signals.allJobs.value, isNotEmpty);

      final fetch = signals.fetchRemote(initial: true);
      expect(signals.loadPhase.value, DataLoadPhase.ready,
          reason: 'cached data must never be hidden behind a loader');

      repository.fetchGate.complete();
      await fetch;
      expect(signals.loadPhase.value, DataLoadPhase.ready);

      await signals.dispose();
      await db.close();
    });

    test('JobsSignals plain refresh never leaves the ready phase', () async {
      final repository = _FakeJobRepository(db.jobOrdersDao);
      final signals = JobsSignals(repository);

      final fetch = signals.fetchRemote();
      expect(signals.loadPhase.value, DataLoadPhase.ready);

      repository.fetchGate.complete();
      await fetch;
      expect(signals.loadPhase.value, DataLoadPhase.ready);

      await signals.dispose();
      await db.close();
    });

    test('LcpNapSignals walks the phases on an initial fetch of an empty cache',
        () async {
      final repository = _FakeLcpNapRepository(db.lcpNapLocationsDao);
      final signals = LcpNapSignals(repository);

      expect(signals.loadPhase.value, DataLoadPhase.ready);

      final fetch = signals.fetchRemote(initial: true);
      expect(signals.loadPhase.value, DataLoadPhase.downloading);

      repository.fetchGate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(signals.loadPhase.value, DataLoadPhase.skeleton);

      await fetch;
      expect(signals.loadPhase.value, DataLoadPhase.ready);

      await signals.dispose();
      await db.close();
    });
  });

  // Gene - Nov, 29, 2026: Deterministic regression tests ensuring initial-load 900ms skeleton timers are cancelled on dispose or skipped if disposed mid-fetch.
  group('Skeleton timer disposal safety', () {
    testWidgets('JobsSignals.dispose cancels an active 900ms skeleton timer',
        (tester) async {
      final repository = _FakeJobRepository(db.jobOrdersDao);
      final signals = JobsSignals(repository);
      addTearDown(() async {
        await signals.dispose();
        await db.close();
      });

      unawaited(signals.fetchRemote(initial: true));
      repository.fetchGate.complete();
      await tester.pump();
      expect(signals.loadPhase.value, DataLoadPhase.skeleton);
    });

    testWidgets('LcpNapSignals.dispose cancels an active 900ms skeleton timer',
        (tester) async {
      final repository = _FakeLcpNapRepository(db.lcpNapLocationsDao);
      final signals = LcpNapSignals(repository);
      addTearDown(() async {
        await signals.dispose();
        await db.close();
      });

      unawaited(signals.fetchRemote(initial: true));
      repository.fetchGate.complete();
      await tester.pump();
      expect(signals.loadPhase.value, DataLoadPhase.skeleton);
    });

    testWidgets(
        'Disposing before initial fetch completes skips scheduling skeleton timers',
        (tester) async {
      final jobRepo = _FakeJobRepository(db.jobOrdersDao);
      final lcpRepo = _FakeLcpNapRepository(db.lcpNapLocationsDao);
      final jobsSignals = JobsSignals(jobRepo);
      final lcpNapSignals = LcpNapSignals(lcpRepo);
      addTearDown(() async => db.close());

      final jobFetch = jobsSignals.fetchRemote(initial: true);
      final lcpFetch = lcpNapSignals.fetchRemote(initial: true);

      await tester.runAsync(() async {
        await jobsSignals.dispose();
        await lcpNapSignals.dispose();
      });

      jobRepo.fetchGate.complete();
      lcpRepo.fetchGate.complete();
      await tester.pump();
      await Future.wait([jobFetch, lcpFetch]);

      expect(jobsSignals.loadPhase.value, DataLoadPhase.ready);
      expect(lcpNapSignals.loadPhase.value, DataLoadPhase.ready);
    });
  });
}
