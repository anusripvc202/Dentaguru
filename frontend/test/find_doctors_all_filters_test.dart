import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';

DoctorModel _makeDoctor({
  required String id,
  required String name,
  required String specialty,
  required String qualification,
  required String clinicName,
  required String clinicAddress,
  required String city,
  required String state,
  required String pincode,
  required List<String> languages,
  required double latitude,
  required double longitude,
  List<String> nextAvailableSlots = const ['09:00 AM', '10:00 AM', '04:00 PM'],
  String verificationStatus = 'VERIFIED',
  bool isDeleted = false,
  String accountStatus = 'ACTIVE',
  bool onlineConsultationEnabled = true,
  bool inPersonConsultationEnabled = true,
  String consultationFee = '₹800',
}) {
  return DoctorModel(
    id: id,
    userId: 'user-$id',
    clinicId: 'clinic-$id',
    name: name,
    specialty: specialty,
    qualification: qualification,
    experienceYears: 9,
    rating: 4.8,
    reviewCount: 42,
    clinicName: clinicName,
    clinicAddress: clinicAddress,
    city: city,
    state: state,
    pincode: pincode,
    phone: '9876543210',
    email: '$id@gshealth.test',
    status: 'Available',
    onlineStatus: 'Online',
    verificationStatus: verificationStatus,
    nextAvailableSlots: nextAvailableSlots,
    consultationFee: consultationFee,
    languages: languages,
    latitude: latitude,
    longitude: longitude,
    onlineConsultationEnabled: onlineConsultationEnabled,
    inPersonConsultationEnabled: inPersonConsultationEnabled,
    isDeleted: isDeleted,
    accountStatus: accountStatus,
  );
}

List<DoctorModel> _build25ApprovedDoctors() {
  final seed = <DoctorModel>[
    _makeDoctor(
      id: 'doc-1',
      name: 'Dr. Arjun Reddy',
      specialty: 'Cardiology',
      qualification: 'MD, DM Cardiology',
      clinicName: 'Apollo Heart Care',
      clinicAddress: 'Road No 12, Banjara Hills',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500034',
      languages: const ['English', 'Telugu', 'Hindi'],
      latitude: 17.4126,
      longitude: 78.4482,
      nextAvailableSlots: const ['09:00 AM', '10:00 AM'],
    ),
    _makeDoctor(
      id: 'doc-2',
      name: 'Dr. Kavitha Rao',
      specialty: 'Cardiology',
      qualification: 'MBBS, MD Cardiology',
      clinicName: 'KIMS Cardiac Center',
      clinicAddress: 'Minister Road, Begumpet',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500003',
      languages: const ['English', 'Telugu'],
      latitude: 17.4375,
      longitude: 78.4680,
      nextAvailableSlots: const ['11:00 AM', '04:00 PM'],
    ),
    _makeDoctor(
      id: 'doc-3',
      name: 'Dr. Meera Nair',
      specialty: 'Dentistry',
      qualification: 'BDS, MDS Orthodontics',
      clinicName: 'Indiranagar Smile Studio',
      clinicAddress: '100 Feet Road, Indiranagar',
      city: 'Bengaluru',
      state: 'Karnataka',
      pincode: '560038',
      languages: const ['English', 'Kannada', 'Hindi'],
      latitude: 12.9784,
      longitude: 77.6408,
      nextAvailableSlots: const ['10:30 AM', '04:00 PM'],
    ),
    _makeDoctor(
      id: 'doc-4',
      name: 'Dr. Rohan Deshmukh',
      specialty: 'Dermatology',
      qualification: 'MD Dermatology',
      clinicName: 'Bandra Skin Clinic',
      clinicAddress: 'Linking Road, Bandra West',
      city: 'Mumbai',
      state: 'Maharashtra',
      pincode: '400050',
      languages: const ['English', 'Hindi', 'Marathi'],
      latitude: 19.0607,
      longitude: 72.8362,
      nextAvailableSlots: const ['10:00 AM', '02:00 PM'],
    ),
    _makeDoctor(
      id: 'doc-5',
      name: 'Dr. Sri',
      specialty: 'Neurology',
      qualification: 'DM Neurology',
      clinicName: 'GS Neuro Institute',
      clinicAddress: 'Jubilee Hills Checkpost',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500033',
      languages: const ['English', 'Telugu'],
      latitude: 17.4319,
      longitude: 78.4092,
      nextAvailableSlots: const ['05:00 PM'],
    ),
    _makeDoctor(
      id: 'doc-6',
      name: 'Dr. Lakshmi Subramanian',
      specialty: 'Cardiology',
      qualification: 'MD, DM Cardiology',
      clinicName: 'Adyar Heart Foundation',
      clinicAddress: 'LB Road, Adyar',
      city: 'Chennai',
      state: 'Tamil Nadu',
      pincode: '600020',
      languages: const ['English', 'Tamil'],
      latitude: 13.0067,
      longitude: 80.2573,
      nextAvailableSlots: const ['09:00 AM', '11:00 AM'],
    ),
    _makeDoctor(
      id: 'doc-7',
      name: 'Dr. Vivek Sharma',
      specialty: 'Pediatrics',
      qualification: 'MD Pediatrics',
      clinicName: 'Saket Child Wellness',
      clinicAddress: 'Press Enclave Marg, Saket',
      city: 'New Delhi',
      state: 'Delhi',
      pincode: '110017',
      languages: const ['English', 'Hindi'],
      latitude: 28.5245,
      longitude: 77.2066,
      nextAvailableSlots: const ['10:00 AM', '04:00 PM'],
    ),
    _makeDoctor(
      id: 'doc-8',
      name: 'Dr. Praveen Kumar',
      specialty: 'Orthopedics',
      qualification: 'MS Orthopedics',
      clinicName: 'Benz Circle Spine Care',
      clinicAddress: 'MG Road, Benz Circle',
      city: 'Vijayawada',
      state: 'Andhra Pradesh',
      pincode: '520010',
      languages: const ['Telugu', 'English'],
      latitude: 16.5062,
      longitude: 80.6480,
      nextAvailableSlots: const ['09:00 AM', '05:00 PM'],
    ),
  ];

  final extraCities = [
    ('Visakhapatnam', 'Andhra Pradesh', '530002', 17.6868, 83.2185),
    ('Pune', 'Maharashtra', '411001', 18.5204, 73.8567),
    ('Kochi', 'Kerala', '682001', 9.9312, 76.2673),
    ('Jaipur', 'Rajasthan', '302001', 26.9124, 75.7873),
    ('Ahmedabad', 'Gujarat', '380001', 23.0225, 72.5714),
  ];
  final extraSpecs = ['General Medicine', 'Orthopedics', 'Pediatrics', 'ENT', 'Gynecology'];

  for (int i = 9; i <= 25; i++) {
    final loc = extraCities[(i - 9) % extraCities.length];
    final spec = extraSpecs[(i - 9) % extraSpecs.length];
    seed.add(
      _makeDoctor(
        id: 'doc-$i',
        name: 'Dr. Specialist $i',
        specialty: spec,
        qualification: 'MBBS, MD',
        clinicName: '${loc.$1} Medical Centre $i',
        clinicAddress: 'Main Road Sector $i, ${loc.$1}',
        city: loc.$1,
        state: loc.$2,
        pincode: loc.$3,
        languages: const ['English', 'Hindi'],
        latitude: loc.$4,
        longitude: loc.$5,
        nextAvailableSlots: const ['09:00 AM', '02:00 PM'],
      ),
    );
  }
  return seed;
}

void main() {
  late PatientProblemService service;
  late List<DoctorModel> approved25;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = PatientProblemService();
    approved25 = _build25ApprovedDoctors();

    // Patient in Bengaluru with real coordinates
    service.currentPatient = PatientProfile(
      id: 'pat-test-1',
      name: 'Nandu',
      city: 'Bengaluru',
      state: 'Karnataka',
      pincode: '560038',
      latitude: 12.9716,
      longitude: 77.5946,
    );

    // Seed 25 approved + 1 duplicate + 1 pending + 1 deleted into allDoctors,
    // and ONLY 2 favourite doctors into myDoctors
    service.setDoctorsForTesting(
      [
        ...approved25,
        approved25.first, // duplicate must be deduped
        _makeDoctor(
          id: 'doc-pending',
          name: 'Dr. Unapproved Pending',
          specialty: 'Cardiology',
          qualification: 'MD',
          clinicName: 'Pending Clinic',
          clinicAddress: 'Pending St',
          city: 'Hyderabad',
          state: 'Telangana',
          pincode: '500034',
          languages: const ['English'],
          latitude: 17.4,
          longitude: 78.4,
          verificationStatus: 'PENDING_VERIFICATION',
        ),
        _makeDoctor(
          id: 'doc-deleted',
          name: 'Dr. Deleted Doctor',
          specialty: 'Dentistry',
          qualification: 'BDS',
          clinicName: 'Closed Clinic',
          clinicAddress: 'Closed St',
          city: 'Bengaluru',
          state: 'Karnataka',
          pincode: '560038',
          languages: const ['English'],
          latitude: 12.97,
          longitude: 77.64,
          isDeleted: true,
          accountStatus: 'DELETED',
        ),
      ],
      myDoctors: [approved25[2], approved25[4]], // Dr. Meera Nair & Dr. Sri
    );

    // Prevent live HTTP calls from overwriting seeded doctors in widget tests
    ApiService.debugFetchDentistsOverride = null;
    ApiService.debugFetchDoctorLanguagesOverride = ({bool includeUnavailable = false}) async =>
        ['English', 'Hindi', 'Telugu', 'Tamil', 'Kannada', 'Marathi'];
  });

  tearDown(() {
    ApiService.debugFetchDentistsOverride = null;
    ApiService.debugFetchDoctorLanguagesOverride = null;
  });

  Future<void> pumpFindDoctors(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: FindDoctorsScreen(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('1. Displays all 25 eligible approved doctors, excludes unapproved/deleted/duplicates, no fees, supports pagination',
      (tester) async {
    await pumpFindDoctors(tester);

    // Tab shows All Doctors (25) and My Favourite Doctors (2)
    expect(find.text('All Doctors (25)'), findsOneWidget);
    expect(find.text('My Favourite Doctors (2)'), findsOneWidget);

    // Unapproved & deleted doctors must NOT be rendered
    expect(find.byKey(const Key('doctor_card_doc-pending')), findsNothing);
    expect(find.byKey(const Key('doctor_card_doc-deleted')), findsNothing);

    // First 20 shown, doc-21 not shown yet until Load More is tapped
    expect(find.byKey(const Key('doctor_card_doc-1')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-20')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-21')), findsNothing);

    // No consultation fees displayed anywhere on doctor cards
    expect(find.textContaining('₹800'), findsNothing);

    // Required card info present for Dr. Arjun Reddy
    final doc1Card = find.byKey(const Key('doctor_card_doc-1'));
    expect(find.descendant(of: doc1Card, matching: find.text('Dr. Arjun Reddy')), findsOneWidget);
    expect(
      find.descendant(of: doc1Card, matching: find.textContaining('Cardiology • MD, DM Cardiology')),
      findsOneWidget,
    );
    expect(find.descendant(of: doc1Card, matching: find.textContaining('Apollo Heart Care')), findsOneWidget);
    expect(find.descendant(of: doc1Card, matching: find.text('Road No 12, Banjara Hills')), findsOneWidget);

    // Tap Load More Doctors to append remaining 5 without losing doc-1
    final loadMoreFinder = find.byKey(const Key('find_doctors_load_more_button'));
    await tester.ensureVisible(loadMoreFinder);
    await tester.tap(loadMoreFinder);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('doctor_card_doc-1')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-25')), findsOneWidget);
    expect(find.byKey(const Key('find_doctors_load_more_button')), findsNothing);
  });

  testWidgets('2. Search matches doctor name, clinic address, clinic name, and pincode', (tester) async {
    await pumpFindDoctors(tester);

    final searchField = find.byKey(const ValueKey('find_doctors_search_input'));

    // Search by clinic address
    await tester.enterText(searchField, 'Banjara Hills');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-1')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-2')), findsNothing);

    // Search by pincode
    await tester.enterText(searchField, '520010');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-8')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-1')), findsNothing);

    // Search by doctor name
    await tester.enterText(searchField, 'Meera');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-3')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-8')), findsNothing);
  });

  testWidgets('3. Combined AND filters (City + Speciality + Language + Time Slot) & Clear/All Doctors reset',
      (tester) async {
    await pumpFindDoctors(tester);

    // Filter City = Hyderabad
    await tester.enterText(find.byKey(const Key('filter_city_input')), 'Hyderabad');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-1')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-2')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-5')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-3')), findsNothing); // Bengaluru excluded

    // Combine with Speciality = Cardiology -> ONLY doc-1 & doc-2
    final cardioChip = find.byKey(const Key('specialty_chip_Cardiology'));
    await tester.ensureVisible(cardioChip);
    await tester.tap(cardioChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-1')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-2')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-5')), findsNothing); // Neurology excluded
    expect(find.byKey(const Key('doctor_card_doc-6')), findsNothing); // Chennai Cardiologist excluded

    // Combine with Time Slot = 04:00 PM -> ONLY doc-2 (Dr. Kavitha Rao)
    final slotDropdown = find.byKey(const Key('find_doctors_slot_filter_dropdown'));
    await tester.ensureVisible(slotDropdown);
    await tester.tap(slotDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Slot: 04:00 PM').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-2')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-1')), findsNothing);

    // Tapping All Doctors tab resets ALL filters and restores all 25 eligible doctors
    final allTab = find.byKey(const Key('find_doctors_all_tab'));
    await tester.ensureVisible(allTab);
    await tester.tap(allTab);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-1')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-3')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-6')), findsOneWidget);
    expect(find.byKey(const Key('find_doctors_load_more_button')), findsOneWidget);
  });

  testWidgets('4. My Favourite Doctors displays ONLY patient favourites without mixing All Doctors',
      (tester) async {
    await pumpFindDoctors(tester);

    final favTab = find.byKey(const Key('find_doctors_favourites_tab'));
    await tester.tap(favTab);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('doctor_card_doc-3')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-5')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-1')), findsNothing);
    expect(find.byKey(const Key('doctor_card_doc-2')), findsNothing);
  });

  testWidgets('5. Use My Location sorts doctors by real coordinates across India only when toggled ON',
      (tester) async {
    await pumpFindDoctors(tester);

    // By default, distance badges are NOT shown (Use My Location is OFF)
    expect(find.byKey(const Key('doctor_distance_badge_doc-3')), findsNothing);

    // Enable Use My Location (patient coords are Bengaluru: 12.9716, 77.5946)
    final useLocBtn = find.byKey(const Key('use_my_location_button'));
    await tester.ensureVisible(useLocBtn);
    await tester.tap(useLocBtn);
    await tester.pumpAndSettle();

    // Bengaluru doctor (doc-3) gets a nearby km badge and appears ABOVE Hyderabad doctor (doc-1)
    expect(find.byKey(const Key('doctor_distance_badge_doc-3')), findsOneWidget);
    final blrTop = tester.getTopLeft(find.byKey(const Key('doctor_card_doc-3'))).dy;
    final hydTop = tester.getTopLeft(find.byKey(const Key('doctor_card_doc-1'))).dy;
    expect(blrTop, lessThan(hydTop));

    // Tap Clear Filters restores default state and hides distance badge
    final clearBtn = find.byKey(const Key('find_doctors_clear_filters_btn'));
    await tester.ensureVisible(clearBtn);
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_distance_badge_doc-3')), findsNothing);
  });

  testWidgets('6. Language filter and Pincode filter work independently across Indian cities', (tester) async {
    await pumpFindDoctors(tester);

    // Filter by Pincode 400050 (Mumbai)
    await tester.enterText(find.byKey(const Key('filter_pincode_input')), '400050');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-4')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-1')), findsNothing);

    // Clear Filters
    final clearBtn = find.byKey(const Key('find_doctors_clear_filters_btn'));
    await tester.ensureVisible(clearBtn);
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();

    // Language filter = Tamil -> ONLY doc-6 (Chennai)
    final tamilChip = find.byKey(const Key('language_filter_chip_Tamil'));
    await tester.ensureVisible(tamilChip);
    await tester.tap(tamilChip);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_card_doc-6')), findsOneWidget);
    expect(find.byKey(const Key('doctor_card_doc-1')), findsNothing);
  });
}
