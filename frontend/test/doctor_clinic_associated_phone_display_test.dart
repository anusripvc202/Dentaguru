import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_favourite_doctors_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('Associated Clinic Mobile Number Mapping (Single, Multiple, None)', () {
    final clinics = [
      ClinicModel(
        id: 'clinic-gls',
        clinicName: 'GLS DENTAL LASER & IMPLANT CENTRE',
        location: 'Warangal',
        city: 'Warangal',
        pincode: '506001',
        phone: '9550686566',
      ),
      ClinicModel(
        id: 'clinic-devis',
        clinicName: 'Devis Clinic',
        location: 'Hyd',
        city: 'Hyd',
        pincode: '500100',
        phone: '8985732915',
      ),
    ];

    test('Single-clinic doctor resolves exact registered clinic phone (never personal phone)', () {
      final doc = DoctorModel.fromJson({
        'id': 'doc-pradeep',
        'name': 'Dr. G Pradeep',
        'specialty': 'Dentist',
        'clinicId': 'clinic-gls',
        'clinicName': 'GLS DENTAL LASER & IMPLANT CENTRE',
        'personalPhone': '9999900000',
        'email': 'pradeep@example.com',
        'status': 'Available',
      });

      final resolved = doc.resolveAssociatedClinicContacts(clinics);
      expect(resolved, hasLength(1));
      expect(resolved.first['clinicName'], 'GLS DENTAL LASER & IMPLANT CENTRE');
      expect(resolved.first['phone'], '+91 9550686566');
      expect(resolved.first['phone'], isNot(contains('9999900000')));
    });

    test('Multi-clinic doctor returns ALL associated clinics and their respective registered phones', () {
      final doc = DoctorModel.fromJson({
        'id': 'doc-multi',
        'name': 'Dr. Multi Specialist',
        'specialty': 'Cardiology',
        'clinicId': 'clinic-gls',
        'clinicName': 'GLS DENTAL LASER & IMPLANT CENTRE',
        'associatedClinics': [
          {
            'clinicId': 'clinic-gls',
            'clinicName': 'GLS DENTAL LASER & IMPLANT CENTRE',
            'phone': '+91 9550686566',
          },
          {
            'clinicId': 'clinic-devis',
            'clinicName': 'Devis Clinic',
            'phone': '+91 8985732915',
          },
        ],
        'email': 'multi@example.com',
        'status': 'Available',
      });

      final resolved = doc.resolveAssociatedClinicContacts(clinics);
      expect(resolved, hasLength(2));
      expect(resolved[0]['clinicName'], 'GLS DENTAL LASER & IMPLANT CENTRE');
      expect(resolved[0]['phone'], '+91 9550686566');
      expect(resolved[1]['clinicName'], 'Devis Clinic');
      expect(resolved[1]['phone'], '+91 8985732915');
    });

    test('Doctor without clinic association returns empty list (no unrelated clinic or personal phone)', () {
      final doc = DoctorModel.fromJson({
        'id': 'doc-akhil',
        'name': 'Dr. Akhil',
        'specialty': 'Endocrinology',
        'clinicId': '',
        'clinicName': '',
        'personalPhone': '8888877777',
        'email': 'akhil@example.com',
        'status': 'Available',
      });

      final resolved = doc.resolveAssociatedClinicContacts(clinics);
      expect(resolved, isEmpty);
    });
  });

  testWidgets(
    'Doctor Dashboard Browse Doctors displays associated clinic names and phone numbers for single & multi-clinic doctors',
    (WidgetTester tester) async {
      final service = PatientProblemService();
      service.addTestDoctor(
        DoctorModel.fromJson({
          'id': 'doc-multi-ui',
          'name': 'Dr. Multi Specialist',
          'specialty': 'Cardiology',
          'qualification': 'MD Cardiology',
          'clinicId': 'clinic-gls',
          'clinicName': 'GLS DENTAL LASER & IMPLANT CENTRE',
          'city': 'Warangal',
          'associatedClinics': [
            {
              'clinicId': 'clinic-gls',
              'clinicName': 'GLS DENTAL LASER & IMPLANT CENTRE',
              'phone': '+91 9550686566',
            },
            {
              'clinicId': 'clinic-devis',
              'clinicName': 'Devis Clinic',
              'phone': '+91 8985732915',
            },
          ],
          'email': 'multi@example.com',
          'status': 'Available',
        }),
      );

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: DoctorFavouriteDoctorsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Browse Doctors tab
      final browseTab = find.textContaining('Browse Doctors').first;
      await tester.tap(browseTab);
      await tester.pumpAndSettle();

      expect(find.text('Dr. Multi Specialist'), findsOneWidget);
      expect(find.text('GLS DENTAL LASER & IMPLANT CENTRE'), findsOneWidget);
      expect(find.text('+91 9550686566'), findsOneWidget);
      expect(find.text('Devis Clinic'), findsOneWidget);
      expect(find.text('+91 8985732915'), findsOneWidget);
    },
  );
}
