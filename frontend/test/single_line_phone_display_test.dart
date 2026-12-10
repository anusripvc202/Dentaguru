import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';
import 'package:dentaguru/core/widgets/single_line_phone_text.dart';
import 'package:dentaguru/features/admin/presentation/screens/patient_details_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/doctor_profile_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/appointment_management_dialog.dart';

Future<List<FlutterErrorDetails>> _captureFlutterErrors(
  Future<void> Function() body,
) async {
  final errors = <FlutterErrorDetails>[];
  final prev = FlutterError.onError;
  FlutterError.onError = (details) => errors.add(details);
  try {
    await body();
  } finally {
    FlutterError.onError = prev;
  }
  return errors;
}

void main() {
  group('SingleLinePhoneText unit checks', () {
    test('looksLikePhoneNumber matches real phone numbers and ignores addresses/dates/pincodes', () {
      expect(SingleLinePhoneText.looksLikePhoneNumber('+91 8985732912'), isTrue);
      expect(SingleLinePhoneText.looksLikePhoneNumber('8985732912'), isTrue);
      expect(SingleLinePhoneText.looksLikePhoneNumber('+1 (800) 555-0199'), isTrue);
      expect(SingleLinePhoneText.looksLikePhoneNumber('040-23456789'), isTrue);

      expect(SingleLinePhoneText.looksLikePhoneNumber(''), isFalse);
      expect(SingleLinePhoneText.looksLikePhoneNumber('Not Available'), isFalse);
      expect(SingleLinePhoneText.looksLikePhoneNumber('Clinic Contact Number Not Available'), isFalse);
      expect(SingleLinePhoneText.looksLikePhoneNumber('500100'), isFalse);
      expect(SingleLinePhoneText.looksLikePhoneNumber('4/12/2026'), isFalse);
      expect(SingleLinePhoneText.looksLikePhoneNumber('2026-12-04'), isFalse);
      expect(SingleLinePhoneText.looksLikePhoneNumber('hyd - 500100, hyd • PIN: 500100'), isFalse);
    });
  });

  group('SingleLinePhoneText multi-device & font-scaling responsiveness', () {
    final deviceProfiles = <({String name, Size size, double dpr, double textScale})>[
      (name: 'Small Android 320px @1.0x', size: const Size(320, 640), dpr: 2.0, textScale: 1.0),
      (name: 'Small Android 320px @1.5x font', size: const Size(320, 640), dpr: 2.0, textScale: 1.5),
      (name: 'Small Android 320px @2.0x font', size: const Size(320, 640), dpr: 3.0, textScale: 2.0),
      (name: 'Standard Android 360px @1.0x', size: const Size(360, 780), dpr: 3.0, textScale: 1.0),
      (name: 'Standard Android 360px @1.3x font', size: const Size(360, 780), dpr: 3.5, textScale: 1.3),
      (name: 'Large Mobile 412px @1.0x', size: const Size(412, 915), dpr: 2.625, textScale: 1.0),
      (name: 'Tablet 768px @1.2x font', size: const Size(768, 1024), dpr: 2.0, textScale: 1.2),
      (name: 'Laptop 1280px @1.0x', size: const Size(1280, 800), dpr: 1.5, textScale: 1.0),
    ];

    for (final profile in deviceProfiles) {
      testWidgets('renders "+91 8985732912" on one single line without overflow on ${profile.name}', (tester) async {
        tester.view.physicalSize = Size(
          profile.size.width * profile.dpr,
          profile.size.height * profile.dpr,
        );
        tester.view.devicePixelRatio = profile.dpr;
        addTearDown(tester.view.reset);

        final errors = await _captureFlutterErrors(() async {
          // Mirrors the nested Assigned Doctor card padding inside Admin Dashboard -> Requests
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: profile.size,
                  devicePixelRatio: profile.dpr,
                  textScaler: TextScaler.linear(profile.textScale),
                ),
                child: Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(Icons.phone_in_talk_rounded, size: 13, color: Color(0xFF012A58)),
                          SizedBox(width: 6),
                          Expanded(
                            child: SingleLinePhoneText(
                              '+91 8985732912',
                              textKey: Key('assigned_doctor_phone_value'),
                              label: 'Clinic Contact: ',
                              labelStyle: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF012A58),
                              ),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFFFE3434),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        });

        expect(
          errors.map((e) => e.exceptionAsString()).toList(),
          isEmpty,
          reason: 'No RenderFlex overflow or layout errors allowed',
        );

        final phoneFinder = find.byKey(const Key('assigned_doctor_phone_value'));
        expect(phoneFinder, findsOneWidget);

        final phoneText = tester.widget<Text>(phoneFinder);
        expect(phoneText.textSpan?.toPlainText(), 'Clinic Contact: +91 8985732912');
        expect(phoneText.maxLines, 1);
        expect(phoneText.softWrap, isFalse);

        // Verify the rendered single-line height does not wrap onto multiple lines
        final fittedBoxRect = tester.getRect(find.byType(FittedBox));
        final containerRect = tester.getRect(find.byType(Container));
        expect(fittedBoxRect.right, lessThanOrEqualTo(containerRect.right + 0.5));
        expect(fittedBoxRect.height, lessThanOrEqualTo(28.0 * profile.textScale));
      });
    }
  });

  group('Real screens keep "+91 8985732912" on one single line on narrow mobile @1.3x', () {
    testWidgets('PatientDetailsScreen renders patient mobile number cleanly on single line', (tester) async {
      tester.view.physicalSize = const Size(430 * 2.0, 932 * 2.0);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final patient = PatientProfile(
        id: 'pat-phone-1',
        name: 'Anu',
        email: 'anu@example.com',
        phone: '+91 8985732912',
        age: '28',
        gender: 'Female',
        bloodGroup: 'O+',
        city: 'Hyderabad',
        pincode: '500100',
        emergencyContact: '+91 9876543210',
      );

      final errors = await _captureFlutterErrors(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(430, 932),
                devicePixelRatio: 2.0,
                textScaler: TextScaler.linear(1.0),
              ),
              child: PatientDetailsScreen(patient: patient),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
      });

      final overflowErrors = errors
          .where((e) => e.exceptionAsString().contains('RenderFlex overflowed'))
          .map((e) => e.exceptionAsString())
          .toList();
      expect(overflowErrors, isEmpty);
      final phoneFinder = find.text('+91 8985732912');
      expect(phoneFinder, findsWidgets);
      for (final element in phoneFinder.evaluate()) {
        final widget = element.widget as Text;
        expect(widget.maxLines, 1);
        expect(widget.softWrap, isFalse);
      }
    });

    testWidgets('DoctorProfileScreen renders Clinic Contact Number on one line', (tester) async {
      tester.view.physicalSize = const Size(390 * 2.0, 844 * 2.0);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final doctor = DoctorModel(
        id: 'doc-phone-1',
        name: 'Dr. Jai',
        specialty: 'Cardiology',
        qualification: 'MBBS, MD, DM (Cardiology)',
        experienceYears: 4,
        rating: 4.9,
        reviewCount: 25,
        clinicName: 'Jais Clinic',
        clinicAddress: 'Hyd - 500100',
        city: 'Hyderabad',
        pincode: '500100',
        phone: '+91 8985732912',
        clinicPhone: '8985732912',
        clinicPhoneCountryCode: '+91',
        email: 'jai@example.com',
        status: 'Available',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '₹500',
        languages: const ['English', 'Hindi', 'Telugu'],
      );

      final errors = await _captureFlutterErrors(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                devicePixelRatio: 2.0,
                textScaler: TextScaler.linear(1.0),
              ),
              child: DoctorProfileScreen(doctor: doctor),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
      });

      final overflowErrors = errors
          .where((e) => e.exceptionAsString().contains('RenderFlex overflowed'))
          .map((e) => e.exceptionAsString())
          .toList();
      expect(overflowErrors, isEmpty);
      expect(find.text('+91 8985732912'), findsWidgets);
      for (final element in find.text('+91 8985732912').evaluate()) {
        final widget = element.widget as Text;
        expect(widget.maxLines, 1);
        expect(widget.softWrap, isFalse);
      }
    });

    testWidgets('AppointmentManagementDialog renders Clinic Contact on one line', (tester) async {
      tester.view.physicalSize = const Size(320 * 2.0, 800 * 2.0);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final req = PatientConsultationRequest(
        id: 'req-phone-1',
        patientId: 'pat-1',
        patientName: 'Anu',
        patientPhone: '+91 9876543210',
        problemCategory: 'Cardiology',
        problemDescription: 'Chest Pain',
        severity: 'Moderate',
        submittedAt: DateTime(2026, 12, 4, 10, 0),
        status: 'Confirmed',
        assignedDoctorId: 'doc-1',
        assignedDoctorName: 'Dr. Jai',
        assignedDoctorClinic: 'Jais Clinic',
        clinicPhone: '+91 8985732912',
        confirmedDate: '2026-12-04',
        confirmedTimeSlot: '10:00 AM',
      );

      final errors = await _captureFlutterErrors(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 800),
                devicePixelRatio: 2.0,
                textScaler: TextScaler.linear(1.3),
              ),
              child: Scaffold(
                body: AppointmentManagementDialog(appointment: req),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
      });

      final overflowErrors = errors
          .where((e) => e.exceptionAsString().contains('RenderFlex overflowed'))
          .map((e) => e.exceptionAsString())
          .toList();
      expect(overflowErrors, isEmpty);
      final phoneFinder = find.textContaining('+91 8985732912', findRichText: true);
      expect(phoneFinder, findsOneWidget);
      final singleLineWidget = tester.widget<SingleLinePhoneText>(find.byType(SingleLinePhoneText));
      expect(singleLineWidget.phone, '+91 8985732912');
    });

    testWidgets('ReferralDetailsSheet keeps all phone numbers single-line without overflow on 320px @1.3x', (tester) async {
      tester.view.physicalSize = const Size(320 * 2.0, 900 * 2.0);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final referral = PatientReferral(
        id: 'ref-phone-1',
        referrerPatientId: 'ref-pat-1',
        referredPatientName: 'Anu',
        referredPatientMobile: '+91 8985732912',
        referrerPatientName: 'Ramesh',
        referrerPatientPhone: '+91 9876543210',
        referrerType: 'Patient',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Chest Pain',
        doctorName: 'Dr. Jai',
        doctorPhone: '+91 8985732912',
        destinationClinicName: 'Jais Clinic',
        destinationClinicAddress: 'Hyd - 500100',
        destinationClinicPhone: '+91 8985732912',
        status: 'Confirmed',
      );

      final errors = await _captureFlutterErrors(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 900),
                devicePixelRatio: 2.0,
                textScaler: TextScaler.linear(1.3),
              ),
              child: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: ElevatedButton(
                      onPressed: () => ReferralDetailsSheet.show(
                        context: context,
                        referral: referral,
                        isAdminView: true,
                      ),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
      });

      final overflowErrors = errors
          .where((e) => e.exceptionAsString().contains('RenderFlex overflowed'))
          .map((e) => e.exceptionAsString())
          .toList();
      expect(overflowErrors, isEmpty);
      expect(find.textContaining('+91 8985732912'), findsWidgets);
      for (final element in find.textContaining('+91 8985732912').evaluate()) {
        final widget = element.widget as Text;
        expect(widget.maxLines, 1);
        expect(widget.softWrap, isFalse);
      }
    });
  });
}
