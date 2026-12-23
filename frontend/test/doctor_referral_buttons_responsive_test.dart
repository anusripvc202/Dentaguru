import 'dart:async';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final receivingDoctor = DoctorModel(
    id: 'doc-resp-1',
    userId: 'doc-resp-user-1',
    name: 'Dr. Test Specialist',
    specialty: 'Neurology',
    qualification: 'MBBS, MD',
    experienceYears: 10,
    rating: 4.8,
    reviewCount: 20,
    clinicName: 'Test Neuro Clinic',
    city: 'Hyderabad',
    phone: '9000000010',
    email: 'resp@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹600',
  );

  Map<String, dynamic> buildAcceptedReferralPayload({String status = 'Accepted'}) => {
        'id': 'ref-resp-1',
        'referralCode': 'REF-20261223-RESP1',
        'referrerPatientId': 'clinic-resp-user',
        'referrerName': 'srinus clinic',
        'referrerPatientName': 'srinus clinic',
        'referrerPhone': '7095015195',
        'referrerPatientPhone': '7095015195',
        'referrerType': 'Clinic',
        'referralSourceType': 'Clinic',
        'referredPatientName': 'sandeep',
        'referredPatientMobile': '9876543210',
        'doctorId': receivingDoctor.id,
        'doctorName': receivingDoctor.name,
        'requiredSpecialist': 'Neurology',
        'clinicalComplaint': 'pain',
        'status': status,
        'referralDate': '2026-12-23T09:00:00.000Z',
      };

  Future<void> pumpDoctorRequests(
    WidgetTester tester, {
    required double width,
    double textScale = 1.0,
    double height = 1400,
    String status = 'Accepted',
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final service = PatientProblemService();
    service.setDoctorsForTesting([receivingDoctor]);
    service.currentDoctor = receivingDoctor;

    ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async {
      return [buildAcceptedReferralPayload(status: status)];
    };

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: const DentistTimelineScreen(initialTabIndex: 2),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 200));
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugFetchDoctorReferralsOverride = null;
    ApiService.debugUpdatePatientReferralStatusOverride = null;
  });

  tearDown(() {
    ApiService.debugFetchDoctorReferralsOverride = null;
    ApiService.debugUpdatePatientReferralStatusOverride = null;
  });

  final testViewports = <({double width, double textScale, bool expectStacked})>[
    (width: 320, textScale: 1.0, expectStacked: true),
    (width: 360, textScale: 1.0, expectStacked: true),
    (width: 375, textScale: 1.0, expectStacked: true),
    (width: 390, textScale: 1.0, expectStacked: true),
    (width: 412, textScale: 1.0, expectStacked: false),
    (width: 430, textScale: 1.0, expectStacked: false),
    (width: 768, textScale: 1.0, expectStacked: false),
    (width: 412, textScale: 1.3, expectStacked: true),
  ];

  for (final vp in testViewports) {
    testWidgets(
      'Mark Contacted & Mark Completed fully visible with no overflow at ${vp.width.toInt()}px (scale ${vp.textScale})',
      (tester) async {
        final exceptions = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          exceptions.add(details);
        };

        try {
          await pumpDoctorRequests(
            tester,
            width: vp.width,
            textScale: vp.textScale,
          );

          final contactedBtn = find.byKey(
              const Key('requests_mark_contacted_referral_btn_ref-resp-1'));
          final completedBtn = find.byKey(
              const Key('requests_mark_completed_referral_btn_ref-resp-1'));

          expect(contactedBtn, findsOneWidget);
          expect(completedBtn, findsOneWidget);

          await tester.ensureVisible(completedBtn);
          await tester.pump(const Duration(milliseconds: 250));

          final contactedText = tester.widget<Text>(
            find.descendant(
                of: contactedBtn, matching: find.text('Mark Contacted')),
          );
          final completedText = tester.widget<Text>(
            find.descendant(
                of: completedBtn, matching: find.text('Mark Completed')),
          );

          expect(contactedText.overflow, isNot(TextOverflow.ellipsis));
          expect(completedText.overflow, isNot(TextOverflow.ellipsis));
          expect(contactedText.softWrap, isTrue);
          expect(completedText.softWrap, isTrue);

          final contactedRect = tester.getRect(contactedBtn);
          final completedRect = tester.getRect(completedBtn);

          expect(contactedRect.left, greaterThanOrEqualTo(0));
          expect(contactedRect.right, lessThanOrEqualTo(vp.width));
          expect(completedRect.left, greaterThanOrEqualTo(0));
          expect(completedRect.right, lessThanOrEqualTo(vp.width));

          if (vp.expectStacked) {
            expect(
              completedRect.top,
              greaterThanOrEqualTo(contactedRect.bottom),
              reason:
                  'Expected vertical stack at ${vp.width}px (scale ${vp.textScale})',
            );
            expect(
              (contactedRect.width - completedRect.width).abs(),
              lessThanOrEqualTo(1.0),
            );
          } else {
            expect(
              contactedRect.right,
              lessThanOrEqualTo(completedRect.left),
              reason:
                  'Expected horizontal layout without overlap at ${vp.width}px',
            );
          }
        } finally {
          FlutterError.onError = prevOnError;
        }

        final referralBtnOverflows = exceptions.where((e) {
          final msg = e.exceptionAsString();
          return msg.contains('overflowed');
        });
        expect(
          referralBtnOverflows,
          isEmpty,
          reason:
              'Unexpected overflow errors at ${vp.width}px: ${referralBtnOverflows.map((e) => e.exceptionAsString()).join('\n')}',
        );
      },
    );
  }

  testWidgets(
    'Status updates work and prevent duplicate submissions during in-flight request',
    (tester) async {
      final calls = <String>[];
      final completer = Completer<Map<String, dynamic>>();

      ApiService.debugUpdatePatientReferralStatusOverride = (
        String referralId, {
        required String status,
        String? reason,
      }) async {
        calls.add('$referralId:$status');
        if (status == 'Contacted') {
          return completer.future;
        }
        return {'success': true, 'status': status};
      };

      await pumpDoctorRequests(tester, width: 360);

      final contactedBtn =
          find.byKey(const Key('requests_mark_contacted_referral_btn_ref-resp-1'));
      final completedBtn =
          find.byKey(const Key('requests_mark_completed_referral_btn_ref-resp-1'));

      await tester.ensureVisible(contactedBtn);
      await tester.pump(const Duration(milliseconds: 250));

      // Rapid taps while first request is still pending.
      await tester.tap(contactedBtn);
      await tester.pump();
      expect(tester.widget<OutlinedButton>(contactedBtn).onPressed, isNull);
      expect(tester.widget<ElevatedButton>(completedBtn).onPressed, isNull);

      await tester.tap(contactedBtn, warnIfMissed: false);
      await tester.pump();
      await tester.tap(completedBtn, warnIfMissed: false);
      await tester.pump();

      expect(calls, equals(['ref-resp-1:Contacted']));

      completer.complete({'success': true, 'status': 'Contacted'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Referral marked Contacted.'), findsOneWidget);
      expect(
        find.byKey(const Key('requests_mark_contacted_referral_btn_ref-resp-1')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('requests_mark_completed_referral_btn_ref-resp-1')),
        findsOneWidget,
      );

      // Clear previous SnackBar so the Completed confirmation displays immediately.
      final messengerState =
          tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger));
      messengerState.clearSnackBars();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify full-width Mark Completed button in Contacted state.
      final contactedCompletedText = tester.widget<Text>(
        find.descendant(of: completedBtn, matching: find.text('Mark Completed')),
      );
      expect(contactedCompletedText.overflow, isNot(TextOverflow.ellipsis));

      // Complete the contacted referral.
      await tester.tap(completedBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(calls, equals(['ref-resp-1:Contacted', 'ref-resp-1:Completed']));
      expect(find.text('Referral marked Completed.'), findsOneWidget);
    },
  );
}
