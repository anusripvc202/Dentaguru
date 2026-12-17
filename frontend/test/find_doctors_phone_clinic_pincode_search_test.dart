import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/doctor_search_helper.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  late List<Map<String, dynamic>> mockDoctorsRaw;
  late List<Map<String, dynamic>> mockClinicsRaw;
  late bool failBackendSearch;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (MethodCall call) async {
      return null;
    });

    failBackendSearch = false;

    mockDoctorsRaw = [
      {
        'id': 'doc-nikhil-1',
        'user_id': 'u-nikhil',
        'name': 'Dr. Nikhil',
        'specialty': 'Endodontist',
        'qualification': 'BDS, MDS',
        'experienceYears': 8,
        'rating': 4.8,
        'reviewCount': 24,
        'clinic_id': 'clinic-devis-1',
        'clinicName': 'Devis Clinic',
        'clinicAddress': 'Kompally, Hyderabad',
        'city': 'Hyderabad',
        'state': 'Telangana',
        'pincode': '500100',
        'phone': '8897018102',
        'clinicPhone': '8897018102',
        'availability_status': 'Available',
        'verification_status': 'APPROVED',
        'nextAvailableSlots': ['10:00 AM', '04:00 PM'],
        'consultationFee': '₹500',
      },
      {
        'id': 'doc-arun-2',
        'user_id': 'u-arun',
        'name': 'Dr. Arun',
        'specialty': 'Orthodontist',
        'qualification': 'BDS, MDS',
        'experienceYears': 6,
        'rating': 4.7,
        'reviewCount': 15,
        'clinic_id': '',
        'clinicName': 'Arun Smile Studio',
        'clinicAddress': 'Yellamanda, Guntur',
        'city': 'Guntur',
        'state': 'Andhra Pradesh',
        'pincode': '522601',
        'phone': '6304641308',
        'clinicPhone': '6304641308',
        'availability_status': 'Available',
        'verification_status': 'APPROVED',
        'nextAvailableSlots': ['11:00 AM'],
        'consultationFee': '₹400',
      },
    ];

    mockClinicsRaw = [
      {
        'id': 'clinic-devis-1',
        'clinic_name': 'Devis Clinic',
        'phone': '8985732915',
        'location': 'Kompally, Hyderabad',
        'city': 'Hyderabad',
        'state': 'Telangana',
        'pincode': '500100',
        'verified': true,
        'verification_status': 'APPROVED',
        'associatedDoctorsCount': 1,
      },
      {
        'id': 'clinic-anus-2',
        'clinic_name': 'Anus Dental Care',
        'phone': '8976214567',
        'location': 'Doolapally, Medchal, 500014',
        'city': 'Hyderabad',
        'state': 'Telangana',
        'pincode': '500014',
        'verified': true,
        'verification_status': 'APPROVED',
        'associatedDoctorsCount': 0,
      },
    ];

    ApiService.debugFetchClinicsOverride = () async => mockClinicsRaw;
    ApiService.debugFetchDentistsOverride = ({
      String? city,
      String? pincode,
      String? state,
      String? specialty,
      String? language,
      List<String>? languages,
      String? search,
      String? availability,
      bool includeUnavailable = false,
    }) async {
      if (failBackendSearch) {
        throw Exception('Network unavailable');
      }
      final q = (search ?? '').trim();
      final docs = mockDoctorsRaw.map((m) => DoctorModel.fromJson(m)).toList();
      return docs.where((d) {
        if (q.isNotEmpty && !DoctorSearchHelper.matchesDoctorModel(d, q)) {
          return false;
        }
        if (pincode != null &&
            pincode.trim().isNotEmpty &&
            !d.pincode.contains(pincode.trim())) {
          return false;
        }
        return true;
      }).map((d) => mockDoctorsRaw.firstWhere((m) => m['id'] == d.id)).toList();
    };

    ApiService.debugFetchClinicsFilteredOverride =
        ({String? search, String? city, String? pincode}) async {
      if (failBackendSearch) {
        return {
          'success': false,
          'isAuthoritative': false,
          'clinics': <dynamic>[],
          'message': 'Unable to reach search service right now.',
        };
      }
      final q = (search ?? '').trim();
      final clinics = mockClinicsRaw.map((m) => ClinicModel.fromJson(m)).toList();
      final matched = clinics.where((c) {
        if (q.isNotEmpty && !DoctorSearchHelper.matchesClinicModel(c, q)) {
          return false;
        }
        if (pincode != null &&
            pincode.trim().isNotEmpty &&
            !c.pincode.contains(pincode.trim()) &&
            !c.location.contains(pincode.trim())) {
          return false;
        }
        return true;
      }).map((c) => mockClinicsRaw.firstWhere((m) => m['id'] == c.id)).toList();
      return {
        'success': true,
        'isAuthoritative': true,
        'clinics': matched,
      };
    };

    await PatientProblemService().clearAllData();
    for (final m in mockDoctorsRaw) {
      PatientProblemService().addTestDoctor(DoctorModel.fromJson(m));
    }
  });

  tearDown(() async {
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchDentistsOverride = null;
    ApiService.debugFetchClinicsFilteredOverride = null;
    await PatientProblemService().clearAllData();
  });

  Widget buildApp() {
    return const ProviderScope(
      child: MaterialApp(home: FindDoctorsScreen()),
    );
  }

  testWidgets(
      'Searches by clinic mobile number (8985732915), doctor mobile number, pincode, and opens clinic booking sheet',
      (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    final searchField = find.byType(TextField).first;

    // 1. Clinic mobile number search (exact number from user screenshot)
    await tester.enterText(searchField, '8985732915');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('find_doctors_matching_clinics_heading')),
        findsOneWidget);
    expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis-1')),
        findsOneWidget);
    expect(find.text('Devis Clinic'), findsWidgets);
    expect(find.text('8985732915'), findsWidgets);

    // Tap clinic card -> opens full-screen Patient Clinic Profile page
    final clinicCard =
        find.byKey(const Key('find_doctors_clinic_card_clinic-devis-1'));
    await tester.ensureVisible(clinicCard);
    await tester.pumpAndSettle();
    await tester.tap(clinicCard);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('patient_clinic_profile_screen')), findsOneWidget);
    expect(find.byKey(const Key('clinic_profile_book_btn_clinic-devis-1')), findsOneWidget);
    Navigator.of(tester.element(find.byKey(const Key('clinic_profile_book_btn_clinic-devis-1')))).pop();
    await tester.pumpAndSettle();

    // Scroll back up to search bar
    await tester.ensureVisible(searchField);
    await tester.pumpAndSettle();

    // 2. Partial doctor mobile number search
    await tester.enterText(searchField, '630464');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Dr. Arun'), findsWidgets);
    expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis-1')),
        findsNothing);

    // 3. Pincode search returns BOTH matching doctor and matching clinic
    await tester.enterText(searchField, '500100');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis-1')),
        findsOneWidget);
    expect(find.text('Dr. Nikhil'), findsWidgets);
    expect(find.text('Dr. Arun'), findsNothing);

    // 4. Clearing search restores normal doctor listing
    await tester.enterText(searchField, '');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Dr. Nikhil'), findsWidgets);
    expect(find.text('Dr. Arun'), findsWidgets);
    expect(find.byKey(const Key('find_doctors_matching_clinics_heading')),
        findsNothing);
  });
}
