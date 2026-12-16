import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/doctor_search_helper.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final clinic1 = ClinicModel(
    id: 'cli-num-1',
    userId: 'cli-u-num-1',
    clinicName: 'GS Heart & Care Clinic',
    location: 'Road No. 12, Banjara Hills',
    clinicAddress: 'Road No. 12, Banjara Hills',
    city: 'Hyderabad',
    district: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9000111222',
    services: const ['Cardiology'],
  );

  final clinic2 = ClinicModel(
    id: 'cli-num-2',
    userId: 'cli-u-num-2',
    clinicName: 'Smile Craft Dental Centre',
    location: '100 Feet Road, Indiranagar',
    clinicAddress: '100 Feet Road, Indiranagar',
    city: 'Bengaluru',
    district: 'Bengaluru Urban',
    state: 'Karnataka',
    pincode: '560038',
    phone: '9000333444',
    services: const ['Orthodontics'],
  );

  final doc1 = DoctorModel(
    id: 'doc-num-1',
    userId: 'doc-u-num-1',
    clinicId: 'cli-num-1',
    name: 'Dr. Kavitha Narayanan',
    specialty: 'Cardiology',
    qualification: 'MD Cardiology',
    experienceYears: 14,
    rating: 4.9,
    reviewCount: 40,
    clinicName: 'GS Heart & Care Clinic',
    clinicAddress: 'Road No. 12, Banjara Hills',
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9888811111',
    clinicPhone: '9888811111',
    email: 'kavitha@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹600',
  );

  final doc2 = DoctorModel(
    id: 'doc-num-2',
    userId: 'doc-u-num-2',
    clinicId: 'cli-num-2',
    name: 'Dr. Vikram Sen',
    specialty: 'Orthodontics',
    qualification: 'MDS Orthodontics',
    experienceYears: 9,
    rating: 4.7,
    reviewCount: 22,
    clinicName: 'Smile Craft Dental Centre',
    clinicAddress: '100 Feet Road, Indiranagar',
    city: 'Bengaluru',
    state: 'Karnataka',
    pincode: '560038',
    phone: '9888822222',
    clinicPhone: '9888822222',
    email: 'vikram@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹500',
  );

  late PatientProblemService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugSearchReferralTargetsOverride = ({
      required String query,
      String specialty = '',
    }) async {
      return {'success': true, 'doctors': const [], 'clinics': const []};
    };

    service = PatientProblemService();
    service.currentPatient = PatientProfile(
      id: 'pat-num-ui-1',
      name: 'Ananya Sharma',
      email: 'ananya@gshealth.test',
      phone: '9888899999',
    );
    service.setDoctorsForTesting([doc1, doc2]);
    service.setClinicsForTesting([clinic1, clinic2]);
  });

  tearDown(() {
    ApiService.debugSearchReferralTargetsOverride = null;
  });

  test('DoctorSearchHelper.matchesClinicModel matches clinic contact number, pincode, name, and address', () {
    expect(DoctorSearchHelper.matchesClinicModel(clinic2, '9000333444'), isTrue);
    expect(DoctorSearchHelper.matchesClinicModel(clinic2, '+91 90003 33444'), isTrue);
    expect(DoctorSearchHelper.matchesClinicModel(clinic2, '90003-33444'), isTrue);
    expect(DoctorSearchHelper.matchesClinicModel(clinic2, '560038'), isTrue);
    expect(DoctorSearchHelper.matchesClinicModel(clinic2, 'Smile Craft'), isTrue);
    expect(DoctorSearchHelper.matchesClinicModel(clinic2, 'Indiranagar'), isTrue);
    expect(DoctorSearchHelper.matchesClinicModel(clinic1, '9000333444'), isFalse);
  });

  testWidgets('Refer a Friend Step 2 supports doctor mobile, clinic phone, pincode, name, specialty, clear (X), and excludes inactive/unapproved doctors', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final docInactive = DoctorModel(
      id: 'doc-num-inactive',
      userId: 'doc-u-num-inactive',
      name: 'Dr. Inactive Doc',
      specialty: 'Cardiology',
      qualification: 'MD',
      experienceYears: 5,
      rating: 4.0,
      reviewCount: 1,
      clinicName: 'Inactive Clinic',
      pincode: '500034',
      phone: '8985732916',
      clinicPhone: '8985732916',
      email: 'inactive@gshealth.test',
      status: 'Inactive',
      accountStatus: 'INACTIVE',
      nextAvailableSlots: const [],
      consultationFee: '₹500',
    );
    final docPending = DoctorModel(
      id: 'doc-num-pending',
      userId: 'doc-u-num-pending',
      name: 'Dr. Pending Doc',
      specialty: 'Cardiology',
      qualification: 'MD',
      experienceYears: 5,
      rating: 4.0,
      reviewCount: 1,
      clinicName: 'Pending Clinic',
      pincode: '500034',
      phone: '8985732916',
      clinicPhone: '8985732916',
      email: 'pending@gshealth.test',
      status: 'Available',
      verificationStatus: 'PENDING_VERIFICATION',
      nextAvailableSlots: const ['10:00 AM'],
      consultationFee: '₹500',
    );
    final docRemoteMobile = DoctorModel(
      id: 'doc-num-mobile',
      userId: 'doc-u-num-mobile',
      name: 'Dr. Suresh Mobile',
      specialty: 'General Medicine',
      qualification: 'MBBS',
      experienceYears: 11,
      rating: 4.8,
      reviewCount: 18,
      clinicName: 'Care Point',
      clinicAddress: 'Madhapur',
      city: 'Hyderabad',
      pincode: '500081',
      phone: '',
      email: 'suresh@gshealth.test',
      status: 'Available',
      nextAvailableSlots: const ['09:30 AM'],
      consultationFee: '₹400',
    );

    service.setDoctorsForTesting([doc1, doc2, docInactive, docPending, docRemoteMobile]);

    ApiService.debugSearchReferralTargetsOverride = ({
      required String query,
      String specialty = '',
    }) async {
      if (query.contains('8985732916')) {
        return {
          'success': true,
          'doctors': [
            {
              'id': 'doc-num-mobile',
              'userId': 'doc-u-num-mobile',
              'name': 'Dr. Suresh Mobile',
              'specialty': 'General Medicine',
              'qualification': 'MBBS',
              'clinicName': 'Care Point',
              'clinicAddress': 'Madhapur',
              'city': 'Hyderabad',
              'pincode': '500081',
              'phone': '',
              'status': 'Available',
              'isAvailable': true,
            },
            {
              'id': 'doc-num-pending',
              'userId': 'doc-u-num-pending',
              'name': 'Dr. Pending Doc',
              'specialty': 'Cardiology',
              'clinicName': 'Pending Clinic',
              'phone': '8985732916',
              'status': 'Available',
              'verificationStatus': 'PENDING_VERIFICATION',
              'isAvailable': true,
            },
          ],
          'clinics': const [],
        };
      }
      return {'success': true, 'doctors': const [], 'clinics': const []};
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: ReferAFriendScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No specific doctor or clinic — match by specialty'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-num-inactive')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-num-pending')), findsNothing);

    final searchFieldFinder = find.byKey(const ValueKey('referral_doctor_search_input'));

    // 1. Exact numeric doctor mobile (e.g. 8985732916) matched via backend fallback
    await tester.enterText(searchFieldFinder, '8985732916');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('referral_doctor_result_doc-num-mobile')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-num-inactive')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-num-pending')), findsNothing);

    // 2. Doctor mobile with +91 and spaces
    await tester.enterText(searchFieldFinder, '+91 98888 11111');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('referral_doctor_result_doc-num-1')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-num-2')), findsNothing);

    // 3. Clinic contact number search
    await tester.enterText(searchFieldFinder, '90003-33444');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('referral_clinic_result_cli-num-2')), findsOneWidget);
    expect(find.byKey(const Key('referral_clinic_result_cli-num-1')), findsNothing);

    // 4. Pincode search
    await tester.enterText(searchFieldFinder, '560038');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('referral_doctor_result_doc-num-2')), findsOneWidget);
    expect(find.byKey(const Key('referral_clinic_result_cli-num-2')), findsOneWidget);

    // 5. Text search: doctor name & specialty
    await tester.enterText(searchFieldFinder, 'Kavitha');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('referral_doctor_result_doc-num-1')), findsOneWidget);

    await tester.enterText(searchFieldFinder, 'Orthodontics');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('referral_doctor_result_doc-num-2')), findsOneWidget);
    expect(find.byKey(const Key('referral_clinic_result_cli-num-2')), findsOneWidget);

    // 6. Clear (X) resets search and displays all eligible doctors/clinics + keeps "No specific doctor or clinic"
    final clearBtn = find.byIcon(Icons.clear_rounded);
    expect(clearBtn, findsOneWidget);
    await tester.tap(clearBtn);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('No specific doctor or clinic — match by specialty'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-num-1')), findsOneWidget);
    expect(find.byKey(const Key('referral_clinic_result_cli-num-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
