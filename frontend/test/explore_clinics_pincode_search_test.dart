import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_clinics_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  late List<Map<String, dynamic>> mockClinics;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (MethodCall call) async {
      return null;
    });

    mockClinics = [
      {
        'id': 'clinic-raghu-506001',
        'clinic_name': 'Raghu Hospital',
        'location': '6-2-65, kakaji colony, Hanumakonda',
        'city': 'Hanumakonda',
        'state': 'Telangana',
        'pincode': '506001',
        'phone': '9849944530',
        'verified': true,
        'verification_status': 'APPROVED',
      },
      {
        'id': 'clinic-gls-506001',
        'clinic_name': 'GLS DENTAL LASER & IMPLANT CENTRE',
        'location': 'Kakaji colony , hanumakonda',
        'city': 'Warangal',
        'state': 'Telangana',
        'pincode': '506001',
        'phone': '9550686566',
        'verified': true,
        'verification_status': 'APPROVED',
      },
      {
        'id': 'clinic-anus-500014',
        'clinic_name': 'anus clinic',
        'location': 'Gangastan, Doolapally, Medchal, 500014',
        'city': 'Doolapally',
        'state': 'Telangana',
        'pincode': '500014',
        'phone': '8976214567',
        'verified': true,
        'verification_status': 'APPROVED',
      },
      {
        'id': 'clinic-devis-500100',
        'clinic_name': 'Devis Clinic',
        'location': 'Kompally',
        'city': 'Hyd',
        'state': 'Telangana',
        'pincode': '500100',
        'phone': '8985732915',
        'verified': true,
        'verification_status': 'APPROVED',
      },
    ];

    ApiService.debugFetchClinicsOverride = () async => mockClinics;
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchClinicsOverride = null;
    await PatientProblemService().clearAllData();
  });

  Widget buildApp() {
    return const ProviderScope(
      child: MaterialApp(
        home: MyFavouriteClinicsScreen(initialTabIndex: 1),
      ),
    );
  }

  testWidgets(
      'Explore Clinics supports full/partial pincode (506001, 506, 500014), name, city, address, profile open, and refresh stability',
      (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    final searchField = find.byKey(const Key('fav_clinics_search_input'));
    expect(searchField, findsOneWidget);

    // 1. Full pincode 506001 -> shows both 506001 clinics, excludes 500014 & 500100
    await tester.enterText(searchField, '506001');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-raghu-506001')),
        findsOneWidget);
    expect(find.byKey(const Key('favourite_clinic_card_clinic-gls-506001')),
        findsOneWidget);
    expect(find.byKey(const Key('favourite_clinic_card_clinic-anus-500014')),
        findsNothing);
    expect(find.byKey(const Key('favourite_clinic_card_clinic-devis-500100')),
        findsNothing);

    // 2. Background refresh preserves 506001 search results
    await PatientProblemService().syncClinicsFromApi();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-raghu-506001')),
        findsOneWidget);
    expect(find.byKey(const Key('favourite_clinic_card_clinic-gls-506001')),
        findsOneWidget);

    // 3. Selecting a clinic opens full-screen Clinic Profile page with pincode 506001
    await tester.tap(find.byKey(const Key('favourite_clinic_card_clinic-raghu-506001')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('patient_clinic_profile_screen')), findsOneWidget);
    expect(find.byKey(const Key('clinic_profile_pincode_clinic-raghu-506001')),
        findsOneWidget);
    expect(find.text('506001'), findsWidgets);
    Navigator.of(tester.element(find.byKey(const Key('clinic_profile_pincode_clinic-raghu-506001')))).pop();
    await tester.pumpAndSettle();

    // 4. Partial pincode 506
    await tester.enterText(searchField, '506');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-raghu-506001')),
        findsOneWidget);
    expect(find.byKey(const Key('favourite_clinic_card_clinic-gls-506001')),
        findsOneWidget);

    // 5. Another valid registered clinic pincode (500014)
    await tester.enterText(searchField, '500014');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-anus-500014')),
        findsOneWidget);
    expect(find.byKey(const Key('favourite_clinic_card_clinic-raghu-506001')),
        findsNothing);

    // 6. Clinic name search
    await tester.enterText(searchField, 'Devis Clinic');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-devis-500100')),
        findsOneWidget);

    // 7. City & address search
    await tester.enterText(searchField, 'Warangal');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-gls-506001')),
        findsOneWidget);

    await tester.enterText(searchField, 'Kompally');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-devis-500100')),
        findsOneWidget);

    // 8. No matching pincode
    await tester.enterText(searchField, '999999');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-raghu-506001')),
        findsNothing);

    // 9. Empty search restores all 4 clinics
    await tester.enterText(searchField, '');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favourite_clinic_card_clinic-raghu-506001')),
        findsOneWidget);
    expect(find.byKey(const Key('favourite_clinic_card_clinic-devis-500100')),
        findsOneWidget);
  });
}
