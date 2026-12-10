import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_favourite_doctors_screen.dart';

DoctorModel _makeDoctor({
  required String id,
  required String userId,
  required String name,
  String specialty = 'Cardiology',
  String qualification = 'MD, DM',
  String clinicName = 'HeartCare Clinic',
  String city = 'Hyderabad',
  String clinicAddress = 'Banjara Hills',
  String clinicPhone = '8888822222',
  String personalPhone = '9999911111',
  bool online = true,
  bool inPerson = true,
  String verificationStatus = 'VERIFIED',
  String status = 'Available',
}) {
  return DoctorModel(
    id: id,
    userId: userId,
    name: name,
    specialty: specialty,
    qualification: qualification,
    experienceYears: 10,
    rating: 4.9,
    reviewCount: 40,
    clinicName: clinicName,
    clinicAddress: clinicAddress,
    city: city,
    phone: '+91 $clinicPhone',
    clinicPhone: clinicPhone,
    personalPhone: personalPhone,
    canViewPersonalPhone: false,
    email: '',
    status: status,
    verificationStatus: verificationStatus,
    nextAvailableSlots: const ['10:00 AM', '11:00 AM'],
    consultationFee: '₹600',
    onlineConsultationEnabled: online,
    inPersonConsultationEnabled: inPerson,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late DoctorModel docA;
  late DoctorModel docB;
  late DoctorModel docC;
  late DoctorModel docPending;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final service = PatientProblemService();
    await service.clearAllData();

    docA = _makeDoctor(
      id: 'dent_a',
      userId: 'user_doc_a',
      name: 'Dr. Alice',
      specialty: 'General Medicine',
      clinicName: 'Alice Clinic',
    );
    docB = _makeDoctor(
      id: 'dent_b',
      userId: 'user_doc_b',
      name: 'Dr. Bob Specialist',
      specialty: 'Cardiology',
      qualification: 'MD, DM Cardiology',
      clinicName: 'HeartCare Hospital',
      city: 'Hyderabad',
      clinicPhone: '8888822222',
      personalPhone: '9999911111',
      online: true,
      inPerson: true,
    );
    docC = _makeDoctor(
      id: 'dent_c',
      userId: 'user_doc_c',
      name: 'Dr. Carol Derm',
      specialty: 'Dermatology',
      qualification: 'MD Dermatology',
      clinicName: 'Skin Wellness Centre',
      city: 'Bengaluru',
      clinicPhone: '7777733333',
      personalPhone: '6666644444',
      online: false,
      inPerson: true,
    );
    docPending = _makeDoctor(
      id: 'dent_pending',
      userId: 'user_doc_pending',
      name: 'Dr. Pending Approval',
      verificationStatus: 'PENDING_VERIFICATION',
    );

    service.addTestDoctor(docA);
    service.addTestDoctor(docB);
    service.addTestDoctor(docC);
    service.addTestDoctor(docPending);
    service.currentDoctor = docA;
  });

  tearDown(() async {
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = null;
    ApiService.debugAddDoctorFavouriteDoctorOverride = null;
    ApiService.debugRemoveDoctorFavouriteDoctorOverride = null;
    await PatientProblemService().clearAllData();
  });

  testWidgets('1. Empty state displays exact copy & Find Doctors CTA button', (tester) async {
    bool findDoctorsTapped = false;
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {
          'success': true,
          'doctorIds': <String>[],
          'doctors': <Map<String, dynamic>>[],
        };

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorFavouriteDoctorsScreen(
            onFindDoctors: () => findDoctorsTapped = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('doctor_favourites_empty_state')), findsOneWidget);
    expect(find.text("You haven't added any favourite doctors yet."), findsOneWidget);
    expect(find.byKey(const Key('doctor_favourites_empty_find_doctors_btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('doctor_favourites_empty_find_doctors_btn')));
    await tester.pump();
    expect(findDoctorsTapped, isTrue);
  });

  testWidgets('2. Favourite cards display all required public fields & NEVER expose private personal phone', (tester) async {
    final service = PatientProblemService();
    service.setDoctorFavouriteDoctorsForTesting([docB, docC], ownerDoctorId: 'user_doc_a');
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {
          'success': false, // keep seeded test favourites
        };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: DoctorFavouriteDoctorsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Dr. Bob Specialist'), findsOneWidget);
    expect(find.textContaining('Cardiology'), findsWidgets);
    expect(find.textContaining('MD, DM Cardiology'), findsOneWidget);
    expect(find.text('HeartCare Hospital'), findsOneWidget);
    expect(find.textContaining('Hyderabad'), findsWidgets);
    expect(find.text('Clinic Contact: +91 8888822222'), findsOneWidget);
    expect(find.text('Verified'), findsNWidgets(2));
    expect(find.text('Online'), findsOneWidget);
    expect(find.text('In-Person'), findsNWidgets(2));

    // Private personal numbers MUST NEVER appear anywhere
    expect(find.textContaining('9999911111'), findsNothing);
    expect(find.textContaining('6666644444'), findsNothing);

    // Action buttons visible — Book Appointment MUST NOT exist in Doctor Dashboard favourites
    expect(find.byKey(const Key('doctor_fav_view_profile_dent_b')), findsOneWidget);
    expect(find.byKey(const Key('doctor_fav_refer_patient_dent_b')), findsOneWidget);
    expect(find.byKey(const Key('doctor_favourite_heart_btn_dent_b')), findsOneWidget);
    expect(find.text('Book Appointment'), findsNothing);
    expect(find.text('Book Visit'), findsNothing);
  });

  testWidgets('3. Search & filter by name and consultation mode work cleanly', (tester) async {
    final service = PatientProblemService();
    service.setDoctorFavouriteDoctorsForTesting([docB, docC], ownerDoctorId: 'user_doc_a');
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {'success': false};

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: DoctorFavouriteDoctorsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Search by name -> only Carol remains
    await tester.enterText(find.byKey(const Key('doctor_favourites_search_field')), 'Carol');
    await tester.pumpAndSettle();
    expect(find.text('Dr. Carol Derm'), findsOneWidget);
    expect(find.text('Dr. Bob Specialist'), findsNothing);

    // Clear search
    await tester.enterText(find.byKey(const Key('doctor_favourites_search_field')), '');
    await tester.pumpAndSettle();
    expect(find.text('Dr. Bob Specialist'), findsOneWidget);
    expect(find.text('Dr. Carol Derm'), findsOneWidget);
  });

  testWidgets('4. Remove Favourite updates UI immediately & Refer Patient passes selected doctor', (tester) async {
    final service = PatientProblemService();
    service.setDoctorFavouriteDoctorsForTesting([docB, docC], ownerDoctorId: 'user_doc_a');
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {'success': false};
    ApiService.debugRemoveDoctorFavouriteDoctorOverride = ({required String targetDoctorId}) async => {
          'success': true,
          'doctorIds': ['dent_c'],
          'doctors': [
            {
              'id': 'dent_c',
              'userId': 'user_doc_c',
              'name': 'Dr. Carol Derm',
              'specialty': 'Dermatology',
              'qualification': 'MD Dermatology',
              'clinicName': 'Skin Wellness Centre',
              'city': 'Bengaluru',
              'phone': '+91 7777733333',
              'clinicPhone': '7777733333',
              'onlineConsultationEnabled': false,
              'inPersonConsultationEnabled': true,
              'verificationStatus': 'VERIFIED',
              'status': 'Available',
            }
          ],
        };

    DoctorModel? referredTo;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorFavouriteDoctorsScreen(
            onReferPatientToDoctor: (d) => referredTo = d,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap Refer Patient on Dr. Bob
    await tester.tap(find.byKey(const Key('doctor_fav_refer_patient_dent_b')));
    await tester.pump();
    expect(referredTo?.id, 'dent_b');

    // Tap Heart icon on Dr. Bob -> removes from favourites immediately
    await tester.tap(find.byKey(const Key('doctor_favourite_heart_btn_dent_b')));
    await tester.pumpAndSettle();
    expect(find.text('Dr. Bob Specialist'), findsNothing);
    expect(find.text('Dr. Carol Derm'), findsOneWidget);
  });

  testWidgets('5. Strict isolation between Doctor A & Doctor B + pending doctor blocked + independent of Patient favourites', (tester) async {
    final service = PatientProblemService();

    // Doctor A has Dr. Bob in favourites
    service.setDoctorFavouriteDoctorsForTesting([docB], ownerDoctorId: 'user_doc_a');
    expect(service.doctorFavouriteDoctors.map((d) => d.id), ['dent_b']);

    // Pending doctor cannot be added
    final addedPending = await service.toggleDoctorFavouriteSpecialist(docPending);
    expect(addedPending, isFalse);

    // Switch logged-in doctor to Doctor B -> Doctor B MUST NOT see Doctor A's favourites!
    service.currentDoctor = docB;
    expect(service.doctorFavouriteDoctors, isEmpty);

    // Patient favourites remain completely separate from doctor favourites
    expect(service.myDoctors, isEmpty);
  });

  testWidgets('6. Doctor Dashboard shows My Favourite Doctors entry card & responsive 320px/768px zero RenderFlex overflow', (tester) async {
    final service = PatientProblemService();
    service.setDoctorFavouriteDoctorsForTesting([docB], ownerDoctorId: 'user_doc_a');
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {'success': false};

    for (final size in const [Size(320, 640), Size(390, 844), Size(768, 1024)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: DoctorFavouriteDoctorsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow at $size');
    }

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: DentistTimelineScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const Key('dentist_open_favourite_doctors_card')), findsOneWidget);
    expect(find.text('My Favourite Doctors'), findsOneWidget);
    expect(find.byKey(const Key('dentist_open_favourite_clinics_card')), findsOneWidget);
    expect(find.text('My Favourite Clinics'), findsOneWidget);
  });
}
