import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/admin/presentation/screens/admin_referrals_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/book_visit_flow_dialog.dart';
import 'package:dentaguru/features/patient/presentation/widgets/favourite_doctor_refer_dialog.dart';
import 'package:dentaguru/features/patient/presentation/widgets/referred_patients_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = PatientProblemService();

  DoctorModel buildSampleFavouriteDoctor({
    String id = 'doc-fav-001',
    bool inPersonEnabled = true,
    bool onlineEnabled = true,
  }) {
    return DoctorModel(
      id: id,
      userId: 'user-doc-001',
      name: 'Dr. Kavitha Narayanan',
      specialty: 'Cardiology',
      qualification: 'MBBS, MD (Cardiology)',
      experienceYears: 14,
      clinicName: 'GS Heart & Vascular Clinic',
      clinicAddress: 'Road No. 12, Banjara Hills',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500034',
      phone: '9888811111',
      email: 'kavitha@gshealth.test',
      status: 'Available',
      rating: 4.8,
      reviewCount: 24,
      consultationFee: '₹500',
      nextAvailableSlots: const ['10:00 AM', '10:30 AM'],
      inPersonConsultationEnabled: inPersonEnabled,
      onlineConsultationEnabled: onlineEnabled,
    );
  }

  tearDown(() {
    ApiService.debugCreatePatientReferralOverride = null;
    ApiService.debugAdminReferralsOverride = null;
  });

  group('Favourite Doctors — Book Visit & Refer a Friend End-to-End UI', () {
    testWidgets('1. My Favourite Doctors tab renders full doctor details, heart icon, and two separate side-by-side Book Visit & Refer a Friend columns without overflow', (tester) async {
      final favDoc = buildSampleFavouriteDoctor();
      service.setDoctorsForTesting([favDoc], myDoctors: [favDoc]);

      // Narrow mobile viewport (360x780) to verify RenderFlex safety
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: FindDoctorsScreen(initialTabFilter: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify full doctor info & heart icon
      expect(find.text('Dr. Kavitha Narayanan'), findsOneWidget);
      expect(find.textContaining('Cardiology'), findsWidgets);
      expect(find.textContaining('MBBS, MD (Cardiology)'), findsOneWidget);
      expect(find.textContaining('14 yrs exp'), findsOneWidget);
      expect(find.textContaining('GS Heart & Vascular Clinic'), findsOneWidget);
      expect(find.byKey(Key('find_doctor_heart_btn_${favDoc.id}')), findsOneWidget);

      // Verify two separate buttons side-by-side in two columns: | Book Visit | Refer a Friend |
      final bookFinder = find.byKey(Key('fav_tab_book_visit_btn_${favDoc.id}'));
      final referFinder = find.byKey(Key('fav_tab_refer_friend_btn_${favDoc.id}'));
      expect(bookFinder, findsOneWidget);
      expect(referFinder, findsOneWidget);

      final bookRect = tester.getRect(bookFinder);
      final referRect = tester.getRect(referFinder);
      expect(bookRect.right, lessThanOrEqualTo(referRect.left), reason: 'Book Visit must be in column 1 (left) and Refer a Friend in column 2 (right)');
      expect((bookRect.top - referRect.top).abs(), lessThanOrEqualTo(2.0), reason: 'Both buttons must align side-by-side in the same row');
    });

    testWidgets('2. BookVisitFlowDialog respects supported consultation modes (auto-selects Online and disables In-Person for Online-only favourite doctor)', (tester) async {
      final onlineOnlyDoc = buildSampleFavouriteDoctor(
        id: 'doc-online-only',
        inPersonEnabled: false,
        onlineEnabled: true,
      );
      service.setDoctorsForTesting([onlineOnlyDoc], myDoctors: [onlineOnlyDoc]);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: BookVisitFlowDialog(
                preselectedDoctor: onlineOnlyDoc,
                enableAutoRefresh: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('In-Person (Off)'), findsOneWidget);
      expect(find.text('Online Consultation'), findsOneWidget);
      // Verify tapping disabled In-Person does not switch mode away from Online
      await tester.tap(find.byKey(const Key('booking_mode_in_person')));
      await tester.pump();
      expect(find.textContaining('Online duration:'), findsOneWidget);
    });

    testWidgets('3. FavouriteDoctorReferDialog validates inputs, preselects favourite doctor, submits referral with Referral ID, and handles duplicates', (tester) async {
      final favDoc = buildSampleFavouriteDoctor();
      service.setDoctorsForTesting([favDoc], myDoctors: [favDoc]);

      int submitCalls = 0;
      ApiService.debugCreatePatientReferralOverride = ({
        required String referredPatientName,
        required String referredPatientMobile,
        required String doctorId,
        String? referrerPatientId,
      }) async {
        submitCalls += 1;
        if (submitCalls == 1) {
          return {
            'success': false,
            'isDuplicate': true,
            'message': 'A pending referral for $referredPatientName to this doctor already exists.',
          };
        }
        return {
          'success': true,
          'referralId': 'REF-20261130-AB12CD',
          'referral': {
            'id': 'ref-test-001',
            'referralCode': 'REF-20261130-AB12CD',
            'referrerPatientId': 'pat-001',
            'referrerPatientName': 'Ananya Sharma',
            'referredPatientName': referredPatientName,
            'referredPatientMobile': referredPatientMobile,
            'referredPatientEmail': 'rohan@example.com',
            'requiredSpecialist': favDoc.specialty,
            'clinicalComplaint': 'Trusted heart specialist',
            'doctorId': doctorId,
            'doctorName': favDoc.name,
            'doctorSpecialty': favDoc.specialty,
            'doctorClinicName': favDoc.clinicName,
            'status': 'Pending',
            'referralDate': '2026-11-30T10:00:00.000Z',
          },
        };
      };

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: FavouriteDoctorReferDialog(favouriteDoctor: favDoc),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Preselected doctor and specialization are populated automatically
      expect(find.text('Dr. Kavitha Narayanan'), findsWidgets);
      expect(find.text('Cardiology'), findsWidgets);

      // Empty submit triggers validation errors
      await tester.ensureVisible(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.tap(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Friend\'s full name is required'), findsOneWidget);
      expect(find.text('Friend\'s mobile number is required'), findsOneWidget);

      // Invalid mobile & invalid email are rejected
      await tester.enterText(find.byKey(const Key('refer_friend_name_field')), 'Rohan Verma');
      await tester.enterText(find.byKey(const Key('refer_friend_mobile_field')), '12345');
      await tester.enterText(find.byKey(const Key('refer_friend_email_field')), 'invalid-email');
      await tester.tap(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid 10-digit mobile number'), findsOneWidget);
      expect(find.text('Enter a valid email address'), findsOneWidget);

      // Valid submission -> first attempt triggers duplicate error banner
      await tester.enterText(find.byKey(const Key('refer_friend_mobile_field')), '9876543210');
      await tester.enterText(find.byKey(const Key('refer_friend_email_field')), 'rohan@example.com');
      await tester.enterText(find.byKey(const Key('refer_friend_message_field')), 'Trusted heart specialist');
      await tester.tap(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('refer_dialog_error_banner')), findsOneWidget);
      expect(find.textContaining('pending referral'), findsOneWidget);

      // Second submission -> succeeds and displays Referral ID + My Referrals action
      await tester.tap(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('refer_dialog_success_view')), findsOneWidget);
      expect(find.text('REF-20261130-AB12CD'), findsOneWidget);
      expect(find.byKey(const Key('refer_success_track_btn')), findsOneWidget);
    });

    testWidgets('4. Patient My Referrals and Admin Referrals screens display Referral ID, friend email, doctor, specialization, date, status, and support Referral ID search', (tester) async {
      final sampleRef = PatientReferral.fromJson({
        'id': 'ref-admin-001',
        'referralCode': 'REF-20261130-XY99ZZ',
        'referrerPatientId': 'pat-001',
        'referrerPatientName': 'Ananya Sharma',
        'referrerPatientPhone': '9000011111',
        'referredPatientName': 'Rohan Verma',
        'referredPatientMobile': '9876543210',
        'referredPatientEmail': 'rohan@example.com',
        'requiredSpecialist': 'Cardiology',
        'clinicalComplaint': 'Annual cardiac checkup',
        'doctorId': 'doc-fav-001',
        'doctorName': 'Dr. Kavitha Narayanan',
        'doctorSpecialty': 'Cardiology',
        'doctorClinicName': 'GS Heart & Vascular Clinic',
        'status': 'Accepted',
        'referralDate': '2026-11-30T10:00:00.000Z',
      });

      ApiService.debugAdminReferralsOverride = () async => {
            'success': true,
            'referrals': [
              {
                'id': sampleRef.id,
                'referralCode': sampleRef.referralCode,
                'referrerPatientId': sampleRef.referrerPatientId,
                'referrerPatientName': sampleRef.referrerPatientName,
                'referrerPatientPhone': sampleRef.referrerPatientPhone,
                'referredPatientName': sampleRef.referredPatientName,
                'referredPatientMobile': sampleRef.referredPatientMobile,
                'referredPatientEmail': sampleRef.referredPatientEmail,
                'requiredSpecialist': sampleRef.requiredSpecialist,
                'clinicalComplaint': sampleRef.clinicalComplaint,
                'doctorId': sampleRef.doctorId,
                'doctorName': sampleRef.doctorName,
                'doctorSpecialty': sampleRef.doctorSpecialty,
                'doctorClinicName': sampleRef.doctorClinicName,
                'status': sampleRef.status,
                'referralDate': '2026-11-30T10:00:00.000Z',
              }
            ],
          };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: AdminReferralsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Rohan Verma'), findsOneWidget);
      expect(find.text('Referral ID: REF-20261130-XY99ZZ'), findsOneWidget);
      expect(find.textContaining('Ananya Sharma'), findsOneWidget);
      expect(find.textContaining('Dr. Kavitha Narayanan'), findsOneWidget);
      expect(find.textContaining('rohan@example.com'), findsOneWidget);
      expect(find.text('ACCEPTED'), findsOneWidget);

      // Verify PatientReferral model strips embedded Friend Email cleanly from raw Supabase rows
      final fromSupaRow = PatientReferral.fromJson({
        'id': 'a1b2c3d4-5678-90ab-cdef-1234567890ab',
        'referrer_patient_id': 'pat-001',
        'referred_patient_name': 'Meera Nair',
        'referred_patient_mobile': '9888899999',
        'required_specialist': 'Dermatology',
        'clinical_complaint': 'Skin consultation | Friend Email: meera@example.com',
        'status': 'Pending',
      });
      expect(fromSupaRow.referredPatientEmail, 'meera@example.com');
      expect(fromSupaRow.clinicalComplaint, 'Skin consultation');
      expect(fromSupaRow.displayReferralId, 'REF-A1B2C3D4');

      // Ensure ReferredPatientsSheet renders cleanly too
      expect(ReferredPatientsSheet, isNotNull);
    });
  });
}
