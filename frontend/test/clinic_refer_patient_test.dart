import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_dashboard.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_profile_screen.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/clinic_refer_patient_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  final List<Map<String, dynamic>> submittedReferralPayloads = [];
  final List<String> clinicPatientSearchQueries = [];
  final List<(String, String)> destinationSearchQueries = [];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    submittedReferralPayloads.clear();
    clinicPatientSearchQueries.clear();
    destinationSearchQueries.clear();

    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();
    await SessionService().saveSession(
      userId: 'clinic-A-user',
      name: 'Sunrise Multispeciality Clinic',
      email: 'sunrise@gshealth.test',
      role: 'CLINIC',
      token: 'tok-clinic-a',
      metadata: const {
        'clinicId': 'clinic-A',
        'clinicName': 'Sunrise Multispeciality Clinic',
        'phone': '9000010001',
      },
    );
    service.setAuthenticatedClinicSession(
      id: 'clinic-A',
      clinicName: 'Sunrise Multispeciality Clinic',
      location: 'Banjara Hills, Hyderabad',
    );

    ApiService.debugFetchAppointmentsOverride = ({String? patientId, String? dentistId}) async => [];
    ApiService.debugFetchClinicAppointmentsOverride = ({String? clinicId}) async => [];
    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async => [];

    ApiService.debugFetchClinicPatientsOverride = ({String search = ''}) async {
      clinicPatientSearchQueries.add(search);
      final all = [
        {
          'id': 'pat-clinicA-1',
          'name': 'Rohan Sharma',
          'phone': '9888800001',
          'age': '34',
          'gender': 'Male',
          'city': 'Hyderabad',
          'pincode': '500034',
        },
        {
          'id': 'pat-clinicA-2',
          'name': 'Sneha Reddy',
          'phone': '9888800002',
          'age': '28',
          'gender': 'Female',
          'city': 'Hyderabad',
          'pincode': '500034',
        },
      ];
      final q = search.trim().toLowerCase();
      final filtered = q.isEmpty
          ? all
          : all.where((p) {
              return p['name']!.toLowerCase().contains(q) ||
                  p['id']!.toLowerCase().contains(q) ||
                  p['phone']!.toLowerCase().contains(q);
            }).toList();
      return filtered;
    };

    ApiService.debugSearchClinicReferralDestinationsOverride = ({
      required String type,
      required String query,
    }) async {
      destinationSearchQueries.add((type, query));
      final q = query.trim().toLowerCase();
      if (q.isEmpty) {
        return (
          clinics: <Map<String, dynamic>>[],
          doctors: <Map<String, dynamic>>[],
          error: null,
        );
      }
      final clinics = [
        <String, dynamic>{
          'id': 'clinic-B',
          'clinicId': 'clinic-B',
          'clinicName': 'Apollo Heart Hospital',
          'clinicAddress': 'Hitech City Main Road',
          'location': 'Madhapur, Hyderabad',
          'city': 'Hyderabad',
          'pincode': '500081',
          'phone': '9000010002',
        },
      ].where((c) => type == 'clinic' && c.values.join(' ').toLowerCase().contains(q)).toList();

      final doctors = [
        <String, dynamic>{
          'id': 'doc-cardio-1',
          'name': 'Dr. Kavya Menon',
          'specialty': 'Cardiology',
          'qualification': 'MBBS, MD, DM',
          'clinicId': 'clinic-B',
          'clinicName': 'Apollo Heart Hospital',
          'clinicAddress': 'Hitech City Main Road',
          'city': 'Hyderabad',
          'pincode': '500081',
        },
      ].where((d) => type == 'doctor' && d.values.join(' ').toLowerCase().contains(q)).toList();

      return (clinics: clinics, doctors: doctors, error: null);
    };

    ApiService.debugCreateReferralPayloadOverride = (Map<String, dynamic> payload) async {
      submittedReferralPayloads.add(Map<String, dynamic>.from(payload));
      return {
        'success': true,
        'referral': {
          'id': 'ref-created-${submittedReferralPayloads.length}',
          'referrer_patient_id': 'clinic-A-user',
          'referred_patient_id': payload['referredPatientId'],
          'referred_patient_name': payload['referredPatientName'],
          'referred_patient_mobile': payload['referredPatientMobile'],
          'required_specialist': payload['requiredSpecialist'],
          'clinical_complaint': payload['clinicalComplaint'],
          'referralReason': payload['referralReason'],
          'notes': payload['notes'],
          'clinic_id': payload['clinicId'],
          'doctor_id': payload['doctorId'],
          'doctor_name': payload['doctorName'] ?? '',
          'doctor_clinic_name': payload['doctorClinicName'] ?? '',
          'referrerType': 'Clinic',
          'referrerName': 'Sunrise Multispeciality Clinic',
          'referrerPhone': '9000010001',
          'direction': 'outgoing',
          'destinationType': (payload['doctorId'] ?? '').toString().isNotEmpty ? 'doctor' : 'clinic',
          'status': 'Pending',
          'referralDate': DateTime.now().toIso8601String(),
        },
      };
    };
  });

  tearDown(() async {
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugFetchClinicAppointmentsOverride = null;
    ApiService.debugFetchClinicReferralsOverride = null;
    ApiService.debugFetchNotificationsOverride = null;
    ApiService.debugFetchClinicPatientsOverride = null;
    ApiService.debugSearchClinicReferralDestinationsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
    await SessionService().clearSession();
    await service.clearAllData();
  });

  testWidgets('1. Clinic Profile shows Refer Patient option only for authorized Clinic accounts', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ClinicProfileScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final referBtn = find.byKey(const Key('clinic_profile_refer_patient_button'));
    expect(referBtn, findsOneWidget);

    await tester.ensureVisible(referBtn);
    await tester.tap(referBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Opens ClinicReferPatientSheet with auto-populated clinic name
    expect(find.byKey(const Key('clinic_refer_sheet_title')), findsOneWidget);
    expect(find.textContaining('Sunrise Multispeciality Clinic'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2. Clinic Dashboard displays only latest 2 referrals initially with View All opening full Incoming/Outgoing sheet', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    ApiService.debugFetchClinicReferralsOverride = ({String? clinicId, String? clinicName}) async => [
          {
            'id': 'ref-4-newest',
            'referred_patient_name': 'Patient Four Newest',
            'referred_patient_mobile': '9111111114',
            'required_specialist': 'Clinic Referral',
            'referralReason': 'Advanced ICU support',
            'doctor_clinic_name': 'Apollo Heart Hospital',
            'referrerType': 'Clinic',
            'referrerName': 'Sunrise Multispeciality Clinic',
            'referrerPhone': '9000010001',
            'direction': 'outgoing',
            'destinationType': 'clinic',
            'referringClinicId': 'clinic-A',
            'status': 'Pending',
            'referral_date': '2026-12-01T10:00:00Z',
          },
          {
            'id': 'ref-3-second',
            'referred_patient_name': 'Patient Three Incoming',
            'referred_patient_mobile': '9111111113',
            'required_specialist': 'Cardiology',
            'referralReason': 'Post-op monitoring',
            'doctor_name': 'Dr. Arjun Sunrise',
            'doctor_clinic_name': 'Sunrise Multispeciality Clinic',
            'referrerType': 'Clinic',
            'referrerName': 'Care City Hospital',
            'referrerPhone': '9000099999',
            'direction': 'incoming',
            'destinationType': 'clinic',
            'status': 'Pending',
            'referral_date': '2026-11-30T10:00:00Z',
          },
          {
            'id': 'ref-2-older',
            'referred_patient_name': 'Patient Two Older',
            'referred_patient_mobile': '9111111112',
            'required_specialist': 'Orthopedics',
            'referralReason': 'Fracture rehab',
            'doctor_clinic_name': 'Sunrise Multispeciality Clinic',
            'referrerType': 'Doctor',
            'referrerName': 'Dr. Older Source',
            'referrerPhone': '9000088888',
            'direction': 'incoming',
            'status': 'Accepted',
            'referral_date': '2026-11-28T10:00:00Z',
          },
          {
            'id': 'ref-1-oldest',
            'referred_patient_name': 'Patient One Oldest',
            'referred_patient_mobile': '9111111111',
            'required_specialist': 'Neurology',
            'referralReason': 'Migraine consult',
            'doctor_clinic_name': 'Neuro Center',
            'referrerType': 'Clinic',
            'referrerName': 'Sunrise Multispeciality Clinic',
            'direction': 'outgoing',
            'status': 'Completed',
            'referral_date': '2026-11-25T10:00:00Z',
          },
        ];

    service.setAuthenticatedClinicSession(
      id: 'clinic-A',
      clinicName: 'Sunrise Multispeciality Clinic',
      location: 'Banjara Hills, Hyderabad',
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ClinicDashboardScreen(clinicName: 'Sunrise Multispeciality Clinic'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // Only the latest 2 preview cards appear on the dashboard initially
    expect(find.byKey(const Key('clinic_dashboard_patient_referrals_section')), findsOneWidget);
    expect(find.byKey(const Key('clinic_dashboard_refer_patient_btn')), findsOneWidget);
    expect(find.byKey(const Key('clinic_dashboard_view_all_referrals_btn')), findsOneWidget);
    expect(find.byKey(const Key('clinic_dashboard_referral_preview_ref-4-newest')), findsOneWidget);
    expect(find.byKey(const Key('clinic_dashboard_referral_preview_ref-3-second')), findsOneWidget);
    expect(find.byKey(const Key('clinic_dashboard_referral_preview_ref-2-older')), findsNothing);
    expect(find.byKey(const Key('clinic_dashboard_referral_preview_ref-1-oldest')), findsNothing);

    // Tap View All -> full sheet opens with all 4 records, search, Incoming/Outgoing tabs
    await tester.ensureVisible(find.byKey(const Key('clinic_dashboard_view_all_referrals_btn')));
    await tester.tap(find.byKey(const Key('clinic_dashboard_view_all_referrals_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const Key('clinic_referrals_full_sheet')), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_card_ref-4-newest')), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_card_ref-3-second')), findsOneWidget);

    // Incoming pending card shows referring clinic name + phone AND Accept/Decline buttons
    expect(find.textContaining('Care City Hospital'), findsWidgets);
    expect(find.textContaining('9000099999'), findsWidgets);
    expect(find.byKey(const Key('clinic_referral_accept_ref-3-second')), findsOneWidget);
    // Outgoing pending card MUST NOT show Accept/Decline buttons
    expect(find.byKey(const Key('clinic_referral_accept_ref-4-newest')), findsNothing);

    // Filter Outgoing tab
    await tester.tap(find.byKey(const Key('clinic_referrals_tab_outgoing')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('clinic_referral_card_ref-4-newest')), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_card_ref-3-second')), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('3. ClinicReferPatientSheet enforces search-only destinations, mandatory reason, and submits Clinic-to-Clinic & Clinic-to-Doctor referrals', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ClinicReferPatientSheet(
              clinicId: 'clinic-A',
              clinicName: 'Sunrise Multispeciality Clinic',
              clinicPhone: '9000010001',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Auto-populated referring clinic
    expect(find.text('Referring Clinic: Sunrise Multispeciality Clinic'), findsOneWidget);

    // Own clinic patients are shown
    expect(find.byKey(const Key('clinic_refer_patient_item_pat-clinicA-1')), findsOneWidget);

    // Destination clinics MUST NOT be displayed by default before user searches
    expect(find.byKey(const Key('clinic_refer_dest_item_clinic_clinic-B')), findsNothing);

    // Select Patient 1
    await tester.tap(find.byKey(const Key('clinic_refer_patient_item_pat-clinicA-1')));
    await tester.pump();

    // Search Option A: Another Clinic
    await tester.enterText(find.byKey(const Key('clinic_refer_dest_search_input')), 'Apollo');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const Key('clinic_refer_dest_item_clinic_clinic-B')), findsOneWidget);
    await tester.tap(find.byKey(const Key('clinic_refer_dest_item_clinic_clinic-B')));
    await tester.pump();

    // Attempting submit without mandatory Referral Reason MUST fail validation
    final submitBtn = find.byKey(const Key('clinic_refer_submit_btn'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pump();
    expect(find.text('Referral Reason is required.'), findsOneWidget);
    expect(submittedReferralPayloads, isEmpty);

    // Enter Reason & Notes and submit Clinic-to-Clinic referral
    await tester.enterText(
      find.byKey(const Key('clinic_refer_reason_input')),
      'Tertiary cardiac evaluation needed',
    );
    await tester.enterText(
      find.byKey(const Key('clinic_refer_notes_input')),
      'ECG done at Sunrise Clinic',
    );
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(submittedReferralPayloads.length, 1);
    expect(submittedReferralPayloads.first['referredPatientId'], 'pat-clinicA-1');
    expect(submittedReferralPayloads.first['clinicId'], 'clinic-B');
    expect(submittedReferralPayloads.first['referralReason'], 'Tertiary cardiac evaluation needed');
    expect(submittedReferralPayloads.first['notes'], 'ECG done at Sunrise Clinic');
    expect(tester.takeException(), isNull);
  });

  testWidgets('4. ClinicReferPatientSheet Option B: Individual Doctor search-only & submit cleanly on wide web viewport', (tester) async {
    tester.view.physicalSize = const Size(1080, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ClinicReferPatientSheet(
              clinicId: 'clinic-A',
              clinicName: 'Sunrise Multispeciality Clinic',
              clinicPhone: '9000010001',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Select own patient
    await tester.tap(find.byKey(const Key('clinic_refer_patient_item_pat-clinicA-2')));
    await tester.pump();

    // Switch to Option B: Individual Doctor
    await tester.tap(find.byKey(const Key('clinic_refer_dest_tab_doctor')));
    await tester.pump();

    // Doctors MUST NOT appear before searching
    expect(find.byKey(const Key('clinic_refer_dest_item_doctor_doc-cardio-1')), findsNothing);

    // Search by speciality
    await tester.enterText(find.byKey(const Key('clinic_refer_dest_search_input')), 'Cardiology');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const Key('clinic_refer_dest_item_doctor_doc-cardio-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('clinic_refer_dest_item_doctor_doc-cardio-1')));
    await tester.pump();

    await tester.enterText(
      find.byKey(const Key('clinic_refer_reason_input')),
      'Arrhythmia specialist opinion',
    );
    await tester.ensureVisible(find.byKey(const Key('clinic_refer_submit_btn')));
    await tester.tap(find.byKey(const Key('clinic_refer_submit_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(submittedReferralPayloads.length, 1);
    expect(submittedReferralPayloads.first['referredPatientId'], 'pat-clinicA-2');
    expect(submittedReferralPayloads.first['doctorId'], 'doc-cardio-1');
    expect(submittedReferralPayloads.first['referralReason'], 'Arrhythmia specialist opinion');
    expect(tester.takeException(), isNull);
  });
}
