import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/l10n/patient_locale_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';

DoctorModel _makeDoctor({
  required String id,
  required String name,
  required String specialty,
  required String qualification,
  required int exp,
  required String clinicName,
  required String address,
  required String city,
  required String clinicPhone,
  String personalPhone = '+91 9999900000',
}) {
  return DoctorModel(
    id: id,
    name: name,
    specialty: specialty,
    qualification: qualification,
    experienceYears: exp,
    rating: 4.8,
    reviewCount: 15,
    clinicName: clinicName,
    clinicAddress: address,
    city: city,
    pincode: '500100',
    phone: clinicPhone,
    clinicPhone: clinicPhone,
    clinicPhoneCountryCode: '+91',
    personalPhone: personalPhone,
    email: '$id@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM', '11:00 AM'],
    consultationFee: '₹500',
  );
}

Future<void> _scrollToSummaryBox(WidgetTester tester) async {
  final scrollable = find.byType(Scrollable).first;
  for (int i = 0; i < 8; i++) {
    if (find.byKey(const Key('home_my_favourite_doctors_option')).evaluate().isNotEmpty) {
      final box = tester.getRect(find.byKey(const Key('home_my_favourite_doctors_option')));
      if (box.top >= 80 && box.bottom <= 650) break;
    }
    await tester.drag(scrollable, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureStorageChannel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final mockSecureStore = <String, String>{};

  final doc1 = _makeDoctor(
    id: 'doc-loke',
    name: 'Dr. Loke',
    specialty: 'General Dentistry',
    qualification: 'BDS, MDS',
    exp: 5,
    clinicName: 'Devis Clinic',
    address: 'Kompally, Hyd, Telangana, 500100',
    city: 'Hyderabad',
    clinicPhone: '8985732912',
    personalPhone: '9111122222',
  );
  final doc2 = _makeDoctor(
    id: 'doc-priya',
    name: 'Dr. Priya Sharma',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD',
    exp: 8,
    clinicName: 'Heart Care Clinic',
    address: 'Banjara Hills, Hyderabad',
    city: 'Hyderabad',
    clinicPhone: '9848012345',
    personalPhone: '9222233333',
  );
  final doc3 = _makeDoctor(
    id: 'doc-arjun',
    name: 'Dr. Arjun Verma',
    specialty: 'Orthodontics',
    qualification: 'BDS, MDS (Ortho)',
    exp: 10,
    clinicName: 'Smile Align Studio',
    address: 'Jubilee Hills, Hyderabad',
    city: 'Hyderabad',
    clinicPhone: '9000123456',
    personalPhone: '9333344444',
  );

  setUp(() async {
    mockSecureStore.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
      final args = (call.arguments is Map)
          ? Map<String, dynamic>.from(call.arguments as Map)
          : <String, dynamic>{};
      final key = args['key']?.toString() ?? '';
      switch (call.method) {
        case 'read':
          return mockSecureStore[key];
        case 'write':
          mockSecureStore[key] = args['value']?.toString() ?? '';
          return null;
        case 'delete':
          mockSecureStore.remove(key);
          return null;
        case 'deleteAll':
          mockSecureStore.clear();
          return null;
        case 'readAll':
          return Map<String, String>.from(mockSecureStore);
        default:
          return null;
      }
    });

    SharedPreferences.setMockInitialValues({});
    PatientLocaleService().resetInMemoryOnLogout();
    SessionService().resetInMemoryCacheForTest();
    final svc = PatientProblemService();
    await svc.clearPatientSessionCache();
    for (final doc in [doc1, doc2, doc3]) {
      if (!svc.allDoctors.any((d) => d.id == doc.id)) {
        svc.addTestDoctor(doc);
      }
    }
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
  });

  testWidgets('1. Empty summary box matches My Favourite Clinics style and navigates to empty state page', (tester) async {
    tester.view.physicalSize = const Size(390 * 2.0, 900 * 2.0);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final svc = PatientProblemService();
    await tester.runAsync(() async {
      await SessionService().saveSession(token: 't-empty', role: 'Patient', userId: 'pat-empty', name: 'Anu');
    });
    svc.currentPatient = PatientProfile(id: 'pat-empty', name: 'Anu', phone: '9000000001');

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PatientDashboardScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await _scrollToSummaryBox(tester);

    expect(find.byKey(const Key('home_my_favourite_doctors_option')), findsOneWidget);
    expect(find.text('My Favourite Doctors'), findsOneWidget);
    expect(find.text('No Favourite Doctors Yet'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('fav_doctors_count_badge')), matching: find.text('0')), findsOneWidget);

    // Click summary box -> opens dedicated MyFavouriteDoctorsScreen with empty state
    await tester.tap(find.byKey(const Key('home_my_favourite_doctors_option')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(MyFavouriteDoctorsScreen), findsOneWidget);
    expect(find.byKey(const Key('my_fav_doctors_empty_state')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('my_fav_doctors_empty_state')),
        matching: find.text('No Favourite Doctors Yet'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('2. Summary box shows count 3, navigates to separate MyFavouriteDoctorsScreen with vertical cards, clinic contact privacy, and live remove sync', (tester) async {
    tester.view.physicalSize = const Size(390 * 2.0, 1200 * 2.0);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final svc = PatientProblemService();
    await tester.runAsync(() async {
      await SessionService().saveSession(token: 't-a', role: 'Patient', userId: 'pat-A', name: 'Anu');
      svc.currentPatient = PatientProfile(id: 'pat-A', name: 'Anu', phone: '9000000001');
      await svc.addDoctorToMyDoctors(doc1);
      await svc.addDoctorToMyDoctors(doc2);
      await svc.addDoctorToMyDoctors(doc3);
    });

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PatientDashboardScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await _scrollToSummaryBox(tester);

    // Dashboard shows compact summary box (NO inline doctor cards, NO horizontal carousel)
    expect(find.byKey(const Key('home_my_favourite_doctors_option')), findsOneWidget);
    expect(find.text('3 • Favourite Doctors'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('fav_doctors_count_badge')), matching: find.text('3')), findsOneWidget);
    expect(find.byKey(Key('fav_doctor_card_${doc1.id}')), findsNothing);

    // Tap summary box -> navigates to dedicated MyFavouriteDoctorsScreen
    await tester.tap(find.byKey(const Key('home_my_favourite_doctors_option')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(MyFavouriteDoctorsScreen), findsOneWidget);
    expect(find.byKey(const Key('my_fav_doctors_vertical_list')), findsOneWidget);
    expect(find.byKey(Key('fav_doctor_card_${doc1.id}')), findsOneWidget);
    expect(find.byKey(Key('fav_doctor_card_${doc2.id}')), findsOneWidget);
    expect(find.byKey(Key('fav_doctor_card_${doc3.id}')), findsOneWidget);

    // No horizontal scroll views on dedicated page
    final horizontalScrolls = find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );
    expect(horizontalScrolls, findsNothing);

    // Cards stacked vertically one below another
    final rect1 = tester.getRect(find.byKey(Key('fav_doctor_card_${doc1.id}')));
    final rect2 = tester.getRect(find.byKey(Key('fav_doctor_card_${doc2.id}')));
    final rect3 = tester.getRect(find.byKey(Key('fav_doctor_card_${doc3.id}')));
    expect((rect1.left - rect2.left).abs(), lessThan(1.0));
    expect((rect2.left - rect3.left).abs(), lessThan(1.0));
    final sortedTops = [rect1.top, rect2.top, rect3.top]..sort();
    expect(sortedTops[1], greaterThan(sortedTops[0] + 100));
    expect(sortedTops[2], greaterThan(sortedTops[1] + 100));

    // All required card details + clinic contact privacy (never personal phone)
    expect(find.byKey(Key('fav_doctor_avatar_${doc1.id}')), findsOneWidget);
    expect(find.text('Dr. Loke'), findsOneWidget);
    expect(find.text('General Dentistry'), findsOneWidget);
    expect(find.text('BDS, MDS • 5 yrs exp'), findsOneWidget);
    expect(find.text('Devis Clinic'), findsOneWidget);
    expect(find.textContaining('Kompally, Hyd, Telangana, 500100'), findsOneWidget);
    expect(find.byKey(Key('fav_doctor_clinic_phone_${doc1.id}')), findsOneWidget);
    expect(find.textContaining('8985732912'), findsWidgets);
    expect(find.textContaining('9111122222'), findsNothing);
    expect(find.byKey(Key('fav_doctor_book_visit_btn_${doc1.id}')), findsOneWidget);
    expect(find.byKey(Key('fav_doctor_refer_friend_btn_${doc1.id}')), findsOneWidget);

    // Remove Dr. Loke -> count updates 3 -> 2 on page AND after navigating back to dashboard
    await tester.runAsync(() async {
      await svc.removeDoctorFromMyDoctors(doc1);
    });
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.descendant(of: find.byKey(const Key('my_fav_doctors_page_count_badge')), matching: find.text('2')), findsOneWidget);
    expect(find.byKey(Key('fav_doctor_card_${doc1.id}')), findsNothing);

    await tester.tap(find.byKey(const Key('my_fav_doctors_back_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('2 • Favourite Doctors'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('fav_doctors_count_badge')), matching: find.text('2')), findsOneWidget);
  });

  testWidgets('3. Account isolation and responsive zero-overflow on 360px mobile, 768px tablet, and 1280px laptop', (tester) async {
    final svc = PatientProblemService();

    await tester.runAsync(() async {
      await SessionService().saveSession(token: 't-a', role: 'Patient', userId: 'pat-iso-A', name: 'Patient A');
      svc.currentPatient = PatientProfile(id: 'pat-iso-A', name: 'Patient A', phone: '9000000010');
      await svc.addDoctorToMyDoctors(doc1);
      await svc.addDoctorToMyDoctors(doc2);
      expect(svc.myDoctors.length, 2);

      await SessionService().clearSession();
      await SessionService().saveSession(token: 't-b', role: 'Patient', userId: 'pat-iso-B', name: 'Patient B');
      svc.currentPatient = PatientProfile(id: 'pat-iso-B', name: 'Patient B', phone: '9000000020');
      for (final doc in [doc1, doc2, doc3]) {
        if (!svc.allDoctors.any((d) => d.id == doc.id)) {
          svc.addTestDoctor(doc);
        }
      }
      expect(svc.myDoctors.length, 0);
      await svc.addDoctorToMyDoctors(doc3);
      expect(svc.myDoctors.map((d) => d.id).toList(), [doc3.id]);
    });

    for (final size in const [Size(360, 840), Size(768, 1024), Size(1280, 900)]) {
      final errors = <FlutterErrorDetails>[];
      final prev = FlutterError.onError;
      FlutterError.onError = (details) => errors.add(details);

      tester.view.physicalSize = Size(size.width * 2.0, size.height * 2.0);
      tester.view.devicePixelRatio = 2.0;

      try {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: MyFavouriteDoctorsScreen(key: ValueKey('fav_page_${size.width}')),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
      } finally {
        FlutterError.onError = prev;
      }

      final overflowErrors = errors
          .where((e) => e.exceptionAsString().contains('RenderFlex overflowed'))
          .map((e) => e.exceptionAsString())
          .toList();
      expect(overflowErrors, isEmpty, reason: 'Zero overflow allowed at $size');
      expect(find.byKey(Key('fav_doctor_card_${doc3.id}')), findsOneWidget);
      expect(find.byKey(Key('fav_doctor_card_${doc1.id}')), findsNothing);
    }

    tester.view.reset();
  });
}
