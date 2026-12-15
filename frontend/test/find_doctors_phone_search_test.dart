import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/doctor_search_helper.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

DoctorModel _makeDoctor({
  required String id,
  required String name,
  required String specialty,
  required String clinicName,
  required String clinicPhone,
  String personalPhone = '',
  bool canViewPersonalPhone = false,
  String city = 'Hyderabad',
  String pincode = '500034',
}) {
  return DoctorModel(
    id: id,
    userId: 'u-$id',
    name: name,
    specialty: specialty,
    qualification: 'MBBS, MD',
    experienceYears: 9,
    rating: 4.8,
    reviewCount: 12,
    clinicName: clinicName,
    clinicAddress: '$city Main Road',
    city: city,
    state: 'Telangana',
    pincode: pincode,
    phone: clinicPhone.isNotEmpty ? '+91 $clinicPhone' : '',
    clinicPhone: clinicPhone,
    clinicPhoneCountryCode: '+91',
    personalPhone: personalPhone,
    personalPhoneCountryCode: '+91',
    canViewPersonalPhone: canViewPersonalPhone,
    email: '$id@gshealth.test',
    status: 'Available',
    onlineStatus: 'Online',
    onlineConsultationEnabled: true,
    inPersonConsultationEnabled: true,
    verificationStatus: 'VERIFIED',
    nextAvailableSlots: const ['09:00 AM', '10:00 AM'],
    consultationFee: '500',
    languages: const ['English', 'Telugu'],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  tearDown(() {
    ApiService.debugFetchDentistsOverride = null;
  });

  group('DoctorSearchHelper — Unit Tests (Formatting, Combined & Privacy)', () {
    final docCardio = _makeDoctor(
      id: 'd-1',
      name: 'Dr. Aarav Sharma',
      specialty: 'Cardiology',
      clinicName: 'Apollo Heart Care',
      clinicPhone: '9123456780',
      personalPhone: '9888811111',
      canViewPersonalPhone: false,
    );
    final docOrtho = _makeDoctor(
      id: 'd-2',
      name: 'Dr. Bhavna Nair',
      specialty: 'Orthodontics',
      clinicName: 'Smile Craft',
      clinicPhone: '9000177788',
      personalPhone: '9666633333',
      canViewPersonalPhone: true,
    );

    test('Matches full, partial, +91, spaces, dashes, and leading 0 formats', () {
      for (final q in [
        '9123456780',
        '91234',
        '56780',
        '34567',
        '+919123456780',
        '+91 91234 56780',
        '+91-91234-56780',
        '(+91) 91234 56780',
        '09123456780',
        '91234 56780',
        '+91 9123',
      ]) {
        expect(
          DoctorSearchHelper.matchesDoctorModel(docCardio, q),
          isTrue,
          reason: 'Expected "$q" to match Dr. Aarav Sharma',
        );
      }
    });

    test('Matches combined name/speciality/number queries and rejects mismatched combos', () {
      expect(DoctorSearchHelper.matchesDoctorModel(docCardio, 'Cardiology 91234'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(docCardio, 'Aarav +91 91234 56780'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(docCardio, 'Dr. Aarav Cardiology'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(docCardio, 'Orthodontics 91234'), isFalse);
    });

    test('Rejects invalid/non-existent numbers and trivial 1-2 digit anti-enumeration inputs', () {
      for (final q in ['0000000000', '9999999999', '9', '91', '+91', '+91 91']) {
        expect(
          DoctorSearchHelper.matchesDoctorModel(docCardio, q),
          isFalse,
          reason: 'Expected "$q" NOT to match',
        );
      }
    });

    test('Enforces personal phone privacy unless explicitly authorized', () {
      expect(
        DoctorSearchHelper.matchesDoctorModel(docCardio, '9888811111', includePersonalPhone: false),
        isFalse,
      );
      expect(
        DoctorSearchHelper.matchesDoctorModel(docOrtho, '9666633333', includePersonalPhone: true),
        isTrue,
      );
    });
  });

  group('FindDoctorsScreen — Mobile & Desktop Web Widget Search Tests', () {
    Future<void> runSearchFlowTest(
      WidgetTester tester, {
      required Size viewport,
    }) async {
      final doctors = [
        _makeDoctor(
          id: 'd-1',
          name: 'Dr. Aarav Sharma',
          specialty: 'Cardiology',
          clinicName: 'Apollo Heart Care',
          clinicPhone: '9123456780',
          personalPhone: '9888811111',
        ),
        _makeDoctor(
          id: 'd-2',
          name: 'Dr. Bhavna Nair',
          specialty: 'Orthodontics',
          clinicName: 'Smile Craft',
          clinicPhone: '9000177788',
        ),
      ];

      final rawMaps = doctors
          .map((d) => {
                'id': d.id,
                'user_id': d.userId,
                'name': d.name,
                'speciality': d.specialty,
                'specialty': d.specialty,
                'qualification': d.qualification,
                'experienceYears': d.experienceYears,
                'clinicName': d.clinicName,
                'clinicAddress': d.clinicAddress,
                'city': d.city,
                'state': d.state,
                'pincode': d.pincode,
                'phone': d.phone,
                'clinicPhone': d.clinicPhone,
                'clinic_phone': d.clinicPhone,
                'clinicPhoneCountryCode': d.clinicPhoneCountryCode,
                'clinicPhoneFormatted': d.phone,
                'availability_status': 'Available',
                'onlineStatus': 'Online',
                'isAvailable': true,
                'isOnline': true,
                'onlineConsultationEnabled': true,
                'inPersonConsultationEnabled': true,
                'verificationStatus': 'VERIFIED',
                'isApproved': true,
                'languages': d.languages,
              })
          .toList();

      ApiService.debugFetchDentistsOverride = ({
        String? state,
        String? city,
        String? pincode,
        String? specialty,
        String? availability,
        String? language,
        List<String>? languages,
        String? search,
        bool includeUnavailable = false,
      }) async {
        final q = (search ?? '').trim();
        if (q.isEmpty) return rawMaps;
        return rawMaps
            .where((m) => DoctorSearchHelper.matchesRawDoctorMap(m, q))
            .toList();
      };

      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: FindDoctorsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both doctors initially visible
      expect(find.text('Dr. Aarav Sharma'), findsOneWidget);
      expect(find.text('Dr. Bhavna Nair'), findsOneWidget);

      final searchField = find.byKey(const ValueKey('find_doctors_search_input'));
      expect(searchField, findsOneWidget);

      // 1. Full +91 formatted mobile number
      await tester.enterText(searchField, '+91 91234 56780');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Dr. Aarav Sharma'), findsOneWidget);
      expect(find.text('Dr. Bhavna Nair'), findsNothing);

      // 2. Partial mobile number for second doctor
      await tester.enterText(searchField, '177788');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Dr. Bhavna Nair'), findsOneWidget);
      expect(find.text('Dr. Aarav Sharma'), findsNothing);

      // 3. Combined speciality + partial number
      await tester.enterText(searchField, 'Cardiology 91234');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Dr. Aarav Sharma'), findsOneWidget);
      expect(find.text('Dr. Bhavna Nair'), findsNothing);

      // 4. Invalid / non-existent mobile number -> no doctors
      await tester.enterText(searchField, '0000000000');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Dr. Aarav Sharma'), findsNothing);
      expect(find.text('Dr. Bhavna Nair'), findsNothing);

      // 5. Clear search via clear button -> restores original full doctor list
      await tester.tap(find.byIcon(Icons.clear_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Dr. Aarav Sharma'), findsOneWidget);
      expect(find.text('Dr. Bhavna Nair'), findsOneWidget);
    }

    testWidgets('Mobile viewport (390x844): full, partial, +91, combined, invalid, and clear search',
        (tester) async {
      await runSearchFlowTest(tester, viewport: const Size(390, 844));
    });

    testWidgets('Desktop Web viewport (1440x900): full, partial, +91, combined, invalid, and clear search',
        (tester) async {
      await runSearchFlowTest(tester, viewport: const Size(1440, 900));
    });
  });
}
