import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:swithfiber_tech_ps/core/services/location_service.dart';
import 'package:swithfiber_tech_ps/core/theme/app_theme.dart';
import 'package:swithfiber_tech_ps/features/jobs/models/job_order_model.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/status_change_sheet.dart';
import 'package:swithfiber_tech_ps/features/jobs/widgets/today_glance_panel.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/models/lcp_nap_model.dart';
import 'package:swithfiber_tech_ps/features/lcp_nap/services/nearest_nap_finder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Item #1: AppTheme.outcomePillColors', () {
    testWidgets('returns orange for Rescheduled, red for Failed/Cancelled, and neutral otherwise in Light and Dark themes',
        (tester) async {
      late ({Color background, Color border, Color foreground}) lightRescheduled;
      late ({Color background, Color border, Color foreground}) lightFailed;
      late ({Color background, Color border, Color foreground}) lightCancelled;
      late ({Color background, Color border, Color foreground}) lightOther;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) {
              lightRescheduled =
                  AppTheme.outcomePillColors(context, 'Rescheduled');
              lightFailed = AppTheme.outcomePillColors(context, 'Failed');
              lightCancelled =
                  AppTheme.outcomePillColors(context, 'Cancelled');
              lightOther = AppTheme.outcomePillColors(context, 'In Progress');
              expect(
                lightOther.background,
                AppTheme.fillOf(context),
              );
              expect(
                lightOther.border,
                AppTheme.hairlineOf(context),
              );
              expect(
                lightOther.foreground,
                AppTheme.inkOf(context),
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(lightRescheduled.background, AppTheme.rescheduledSubtle);
      expect(lightRescheduled.border, AppTheme.rescheduledSubtleBorder);
      expect(lightRescheduled.foreground, AppTheme.rescheduledInk);

      expect(lightFailed.background, AppTheme.dangerSubtle);
      expect(lightFailed.border, AppTheme.primarySubtleBorder);
      expect(lightFailed.foreground, AppTheme.dangerInk);

      expect(lightCancelled.background, AppTheme.dangerSubtle);
      expect(lightCancelled.border, AppTheme.primarySubtleBorder);
      expect(lightCancelled.foreground, AppTheme.dangerInk);

      late ({Color background, Color border, Color foreground}) darkRescheduled;
      late ({Color background, Color border, Color foreground}) darkFailed;
      late ({Color background, Color border, Color foreground}) darkOther;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Builder(
            builder: (context) {
              darkRescheduled =
                  AppTheme.outcomePillColors(context, 'reschedule');
              darkFailed =
                  AppTheme.outcomePillColors(context, 'Failed installation');
              darkOther = AppTheme.outcomePillColors(context, 'Pending');
              expect(darkOther.background, AppTheme.fillOf(context));
              expect(darkOther.border, AppTheme.hairlineOf(context));
              expect(darkOther.foreground, AppTheme.inkOf(context));
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(darkRescheduled.background, AppTheme.rescheduledSubtleBgDark);
      expect(darkRescheduled.border, AppTheme.rescheduledSubtleBorderDark);
      expect(darkRescheduled.foreground, AppTheme.rescheduledInkDark);

      expect(darkFailed.background, AppTheme.primarySubtleBgDark);
      expect(darkFailed.border, AppTheme.primarySubtleBorderDark);
      expect(darkFailed.foreground, AppTheme.dangerInkDark);
    });
  });

  group('Item #2: LocationService.formatDisplayPlace deduplication', () {
    test('deduplicates barangay and city case-insensitively and handles Brgy prefix without false substrings',
        () {
      expect(
        LocationService.formatDisplayPlace(
          'Lot 5 Fiber St, Brgy. San Isidro, Antipolo',
          barangay: 'San Isidro',
          city: 'antipolo',
        ),
        'Lot 5 Fiber St, Brgy. San Isidro, Antipolo',
      );

      // Does not match partial substring "San" inside "San Isidro"
      expect(
        LocationService.formatDisplayPlace(
          'Lot 5 Fiber St, San',
          barangay: 'San Isidro',
          city: 'Antipolo',
        ),
        'Lot 5 Fiber St, San, San Isidro, Antipolo',
      );

      // Appends missing parts cleanly
      expect(
        LocationService.formatDisplayPlace(
          'Block 2 Lot 9',
          barangay: 'Bagong Silang',
          city: 'Caloocan',
        ),
        'Block 2 Lot 9, Bagong Silang, Caloocan',
      );

      // Reverse prefix: address has bare barangay name while barangay param has Brgy. prefix
      expect(
        LocationService.formatDisplayPlace(
          'Purok 4, San Isidro, Taytay',
          barangay: 'Brgy. San Isidro',
          city: 'Taytay',
        ),
        'Purok 4, San Isidro, Taytay',
      );
    });
  });

  group('Item #3: NearestNapFinder & JobOrderDto.latLng GPS fallback', () {
    test('NearestNapFinder.findNearest sorts ascending by distanceMeters and applies limit',
        () {
      final target = const LatLng(14.5995, 120.9842);
      final boxes = <LcpNapDto>[
        LcpNapDto(
          id: 1,
          lcp: 'LCP-FAR',
          nap: 'NAP-01',
          lcpNap: 'LCP-FAR / NAP-01',
          coordinates: '14.6200, 121.0200',
        ),
        LcpNapDto(
          id: 2,
          lcp: 'LCP-NEAR',
          nap: 'NAP-02',
          lcpNap: 'LCP-NEAR / NAP-02',
          coordinates: '14.6001, 120.9845',
        ),
        LcpNapDto(
          id: 3,
          lcp: 'LCP-MID',
          nap: 'NAP-03',
          lcpNap: 'LCP-MID / NAP-03',
          coordinates: '14.6040, 120.9900',
        ),
        LcpNapDto(
          id: 4,
          lcp: 'LCP-INVALID',
          nap: 'NAP-04',
          lcpNap: 'LCP-INVALID / NAP-04',
          coordinates: 'no gps',
        ),
        LcpNapDto(
          id: 5,
          lcp: 'LCP-ZERO',
          nap: 'NAP-05',
          lcpNap: 'LCP-ZERO / NAP-05',
          coordinates: '0, 0',
        ),
      ];

      final top3 = NearestNapFinder.findNearest(
        target: target,
        locations: boxes,
        limit: 3,
      );

      expect(top3.map((m) => m.nap.id).toList(), [2, 3, 1]);
      expect(top3[0].distanceMeters, lessThan(top3[1].distanceMeters));
      expect(top3[1].distanceMeters, lessThan(top3[2].distanceMeters));
      expect(top3[0].distanceMeters, greaterThan(0));

      final withLcpOnlyList = <LcpNapDto>[
        LcpNapDto(
          id: 10,
          lcp: 'LCP 031',
          nap: '',
          lcpNap: 'LCP 031 NONE',
          coordinates: '14.5996, 120.9842',
        ),
        ...boxes,
      ];
      expect(
        NearestNapFinder.findNearest(
          target: target,
          locations: withLcpOnlyList,
          limit: 3,
        ).map((m) => m.nap.id).toList(),
        [2, 3, 1],
      );
      expect(
        NearestNapFinder.findNearest(
          target: target,
          locations: withLcpOnlyList,
          limit: 3,
          includeLcpOnly: true,
        ).first.nap.id,
        10,
      );
    });

    test('JobOrderDto.latLng falls back to GPS: lat, lng inside address and validates bounds',
        () {
      final fromAddress = JobOrderDto(
        id: 101,
        ticketNumber: '',
        customerName: 'Test User',
        address: 'Sitio Pag-asa, Antipolo (GPS: 14.4700, 121.1950)',
        status: 'Scheduled',
        rawJson: '{}',
      );
      expect(fromAddress.latLng, isNotNull);
      expect(fromAddress.latLng!.latitude, closeTo(14.47, 1e-6));
      expect(fromAddress.latLng!.longitude, closeTo(121.195, 1e-6));

      final zeroGps = JobOrderDto(
        id: 102,
        ticketNumber: '',
        customerName: 'Zero User',
        address: 'Some Place GPS: 0, 0',
        status: 'Scheduled',
        rawJson: '{}',
      );
      expect(zeroGps.latLng, isNull);

      final outOfBounds = JobOrderDto(
        id: 103,
        ticketNumber: '',
        customerName: 'Bad Bounds',
        address: 'Some Place GPS: 95.1, 121.0',
        status: 'Scheduled',
        rawJson: '{}',
      );
      expect(outOfBounds.latLng, isNull);
    });
  });

  group('Item #4: TodayGlancePanel defaults', () {
    testWidgets('uses Job Order and Job Orders as default singular/plural labels',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: TodayGlancePanel(
              jobCount: 1,
              summary: 'Next stop: Antipolo',
            ),
          ),
        ),
      );
      expect(find.text('1'), findsOneWidget);
      expect(find.text('Job Order'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: TodayGlancePanel(
              jobCount: 3,
              summary: 'Next stop: Antipolo',
            ),
          ),
        ),
      );
      expect(find.text('3'), findsOneWidget);
      expect(find.text('Job Orders'), findsOneWidget);
    });
  });

  group('Item #5: StatusChangeSheet optional Onsite Remarks', () {
    testWidgets(
        'renders Onsite Remarks field (maxLength 255), remains optional on save, and returns trimmed text',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(500, 1200);
      addTearDown(tester.view.reset);

      StatusChange? result;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await StatusChangeSheet.show(
                    context,
                    current: JobStatus.scheduled,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Rescheduled'));
      await tester.pumpAndSettle();

      final fieldFinder =
          find.byKey(const ValueKey('jo_status_onsite_remarks_field'));
      await tester.ensureVisible(fieldFinder);
      await tester.pumpAndSettle();
      expect(fieldFinder, findsOneWidget);
      expect(find.text('Onsite Remarks'), findsOneWidget);

      final textField = tester.widget<TextField>(
        find.descendant(of: fieldFinder, matching: find.byType(TextField)),
      );
      expect(textField.maxLength, 255);

      // Select a reason, leave Onsite Remarks empty -> Save succeeds with onsiteRemarks == null.
      await tester.ensureVisible(find.text('Not Available'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not Available'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('status_change_save')));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.status, JobStatus.rescheduled);
      expect(result!.statusRemarks, 'Not Available');
      expect(result!.onsiteRemarks, isNull);

      // Re-open with Failed and enter padded Onsite Remarks -> trimmed output.
      result = null;
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Failed'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('No pole attachment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No pole attachment'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(fieldFinder);
      await tester.pumpAndSettle();
      await tester.enterText(fieldFinder, '  Gate locked, no answer  ');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('status_change_save')));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.status, JobStatus.failed);
      expect(result!.statusRemarks, 'No pole attachment');
      expect(result!.onsiteRemarks, 'Gate locked, no answer');
    });
  });

  group('Item #6: JobOrderDto never fabricates JO-\$id into DB/API fields', () {
    test('fromJson leaves ticketNumber empty when missing or JO-prefixed, while displayTicketNumber returns JO-\$id',
        () {
      final noAccount = JobOrderDto.fromJson({
        'id': 884,
        'customerName': 'Juan Dela Cruz',
        'address': 'Antipolo',
        'status': 'Scheduled',
      });
      expect(noAccount.ticketNumber, '');
      expect(noAccount.displayTicketNumber, 'JO-884');
      expect(noAccount.toRow()['ticket_number'], '');
      expect(noAccount.toApiJson()['accountNo'], anyOf(isNull, isEmpty));

      final syntheticFromServer = JobOrderDto.fromJson({
        'id': 885,
        'accountNo': 'JO-885',
        'customerName': 'Maria Clara',
        'address': 'Cainta',
        'status': 'Scheduled',
      });
      expect(syntheticFromServer.ticketNumber, '');
      expect(syntheticFromServer.displayTicketNumber, 'JO-885');
      expect(syntheticFromServer.toRow()['ticket_number'], '');
      expect(
        syntheticFromServer.toApiJson()['accountNo'],
        anyOf(isNull, isEmpty),
      );

      final realAccount = JobOrderDto.fromJson({
        'id': 886,
        'accountNo': 'ACC-12345',
        'customerName': 'Real Subscriber',
        'address': 'Taytay',
        'status': 'Scheduled',
      });
      expect(realAccount.ticketNumber, 'ACC-12345');
      expect(realAccount.displayTicketNumber, 'ACC-12345');
      expect(realAccount.toRow()['ticket_number'], 'ACC-12345');
      expect(realAccount.toApiJson()['accountNo'], 'ACC-12345');
    });
  });
}
