import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/clinic_directions_helper.dart';
import 'package:dentaguru/features/patient/presentation/screens/doctor_profile_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_clinics_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_clinic_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    OsmMapConfig.debugTileProviderOverride = OfflinePlaceholderTileProvider();
    ClinicDirectionsHelper.debugLaunchUriOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchClinicDoctorsFilteredOverride = null;
  });

  tearDown(() {
    OsmMapConfig.debugTileProviderOverride = null;
    ClinicDirectionsHelper.debugLaunchUriOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchClinicDoctorsFilteredOverride = null;
  });

  testWidgets(
    'Tapping a clinic in Explore Clinics opens full-screen Clinic Profile, displays details/map/doctors, navigates to Doctor Profile, and preserves state on back',
    (WidgetTester tester) async {
      final launchedUris = <Uri>[];
      ClinicDirectionsHelper.debugLaunchUriOverride = (uri) async {
        launchedUris.add(uri);
        return true;
      };

      ApiService.debugFetchClinicsOverride = () async => [
            {
              'id': 'clinic-506001',
              'clinic_name': 'Raghu Hospital',
              'clinic_address': 'Station Road, Hanumakonda',
              'location': 'Hanumakonda, Warangal',
              'city': 'Hanumakonda',
              'district': 'Warangal',
              'state': 'Telangana',
              'pincode': '506001',
              'phone': '9849944530',
              'email': 'care@raghuhospital.in',
              'latitude': 17.9991,
              'longitude': 79.5603,
              'verified': true,
              'verificationStatus': 'VERIFIED',
              'services': ['Orthopedics', 'Dental Care'],
            },
          ];

      ApiService.debugFetchClinicDoctorsFilteredOverride = ({
        required String clinicId,
        String? search,
        String? specialty,
        String? department,
        int page = 1,
        int pageSize = 25,
      }) async =>
          {
            'success': true,
            'clinic': {
              'id': 'clinic-506001',
              'clinic_name': 'Raghu Hospital',
              'clinic_address': 'Station Road, Hanumakonda',
              'area_locality': 'Subedari',
              'city': 'Hanumakonda',
              'district': 'Warangal',
              'state': 'Telangana',
              'pincode': '506001',
              'phone': '9849944530',
              'email': 'care@raghuhospital.in',
              'latitude': 17.9991,
              'longitude': 79.5603,
              'verified': true,
              'verificationStatus': 'VERIFIED',
              'about': 'Multi-specialty hospital offering 24/7 emergency and outpatient care.',
              'working_hours': '9:00 AM - 8:00 PM',
              'available_days': ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'],
              'facilities': ['X-Ray', 'Pharmacy'],
              'services': ['Orthopedics', 'Dental Care'],
            },
            'doctors': [
              {
                'id': 'doc-raghu-1',
                'name': 'Dr. Raghu Verma',
                'specialty': 'Orthopedic Surgeon',
                'qualification': 'MS Orthopedics',
                'clinicName': 'Raghu Hospital',
                'city': 'Hanumakonda',
                'pincode': '506001',
                'status': 'Available',
                'verified': true,
                'verificationStatus': 'VERIFIED',
                'inPersonConsultationEnabled': true,
                'onlineConsultationEnabled': true,
              },
            ],
          };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: MyFavouriteClinicsScreen(initialTabIndex: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search by pincode 506001
      await tester.enterText(
        find.byKey(const Key('fav_clinics_search_input')),
        '506001',
      );
      await tester.pumpAndSettle();
      expect(find.text('Raghu Hospital'), findsOneWidget);

      // Tap the clinic card -> opens full-screen PatientClinicProfileScreen
      await tester.tap(find.text('Raghu Hospital'));
      await tester.pumpAndSettle();

      expect(find.byType(PatientClinicProfileScreen), findsOneWidget);
      expect(find.byKey(const Key('patient_clinic_profile_screen')), findsOneWidget);
      expect(find.text('Verified Clinic'), findsOneWidget);
      expect(find.byKey(const Key('clinic_profile_pincode_clinic-506001')), findsOneWidget);
      expect(find.text('care@raghuhospital.in'), findsOneWidget);
      expect(find.text('Subedari'), findsOneWidget);
      expect(find.byType(OsmLocationPreviewCard), findsOneWidget);

      // Verify directions button launches Google Maps with exact coordinates
      await tester.tap(find.byKey(const Key('clinic_profile_directions_btn')));
      await tester.pumpAndSettle();
      expect(launchedUris, isNotEmpty);
      expect(launchedUris.first.toString(), contains('17.9991'));

      // Scroll down to About & Associated Doctors
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('About the Clinic'), findsOneWidget);
      expect(find.text('X-Ray'), findsOneWidget);
      expect(find.text('Dr. Raghu Verma'), findsOneWidget);
      expect(find.text('MS Orthopedics'), findsOneWidget);

      // Tap View on associated doctor -> opens DoctorProfileScreen
      await tester.ensureVisible(find.byKey(const Key('clinic_profile_view_doctor_doc-raghu-1')));
      await tester.tap(find.byKey(const Key('clinic_profile_view_doctor_doc-raghu-1')));
      await tester.pumpAndSettle();
      expect(find.byType(DoctorProfileScreen), findsOneWidget);

      // Back to Clinic Profile
      Navigator.of(tester.element(find.byType(DoctorProfileScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(PatientClinicProfileScreen), findsOneWidget);

      // Back to Explore Clinics -> search query 506001 is preserved!
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MyFavouriteClinicsScreen), findsOneWidget);
      final searchField = tester.widget<TextField>(
        find.byKey(const Key('fav_clinics_search_input')),
      );
      expect(searchField.controller?.text, '506001');
    },
  );

  testWidgets(
    'Clinic Profile gracefully handles missing coordinates, optional fields, and empty doctors list using verified address fallback',
    (WidgetTester tester) async {
      final launchedUris = <Uri>[];
      ClinicDirectionsHelper.debugLaunchUriOverride = (uri) async {
        launchedUris.add(uri);
        return true;
      };

      ApiService.debugFetchClinicDoctorsFilteredOverride = ({
        required String clinicId,
        String? search,
        String? specialty,
        String? department,
        int page = 1,
        int pageSize = 25,
      }) async =>
          {
            'success': true,
            'clinic': {
              'id': 'clinic-minimal',
              'clinic_name': 'Minimal Care Clinic',
              'clinic_address': 'Main Road, Khammam',
              'city': 'Khammam',
              'pincode': '507001',
            },
            'doctors': <Map<String, dynamic>>[],
          };

      final minimalClinic = ClinicModel(
        id: 'clinic-minimal',
        clinicName: 'Minimal Care Clinic',
        location: 'Main Road, Khammam',
        clinicAddress: 'Main Road, Khammam',
        city: 'Khammam',
        pincode: '507001',
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: PatientClinicProfileScreen(clinic: minimalClinic),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PatientClinicProfileScreen), findsOneWidget);
      expect(find.byType(OsmLocationPreviewCard), findsNothing);
      expect(find.byKey(const Key('clinic_profile_address_map_card')), findsOneWidget);
      expect(find.text('No doctors are currently listed for this clinic.'), findsOneWidget);

      // Directions still work using verified address (never invents coordinates)
      await tester.ensureVisible(find.byKey(const Key('clinic_profile_open_directions_btn')));
      await tester.tap(find.byKey(const Key('clinic_profile_open_directions_btn')));
      await tester.pumpAndSettle();
      expect(launchedUris, isNotEmpty);
      expect(launchedUris.first.toString(), contains('Khammam'));
    },
  );
}
