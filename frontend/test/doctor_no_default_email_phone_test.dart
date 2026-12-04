import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_profile_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/doctor_profile_screen.dart'
    as patient_view;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Doctor Dashboard: No Default Email & Phone Display', () {
    test('DoctorModel.sanitizeDisplayEmail strips internal/dummy emails and preserves real emails', () {
      expect(DoctorModel.sanitizeDisplayEmail('user_8985732911@dentaguru.internal'), '');
      expect(DoctorModel.sanitizeDisplayEmail('doctor@dentaguru.com'), '');
      expect(DoctorModel.sanitizeDisplayEmail('patient@dentaguru.com'), '');
      expect(DoctorModel.sanitizeDisplayEmail('null'), '');
      expect(DoctorModel.sanitizeDisplayEmail(''), '');
      expect(DoctorModel.sanitizeDisplayEmail('  dr.jai@clinic.in  '), 'dr.jai@clinic.in');
    });

    testWidgets('Doctor registers without email or contact numbers -> DoctorProfileScreen hides email and phone rows (no defaults/placeholders)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final svc = PatientProblemService();
      final prevDoc = svc.currentDoctor;
      addTearDown(() => svc.currentDoctor = prevDoc);

      svc.currentDoctor = DoctorModel(
        id: 'doc-no-contact',
        userId: 'user-no-contact',
        name: 'Dr. Clean Profile',
        specialty: 'Cardiology',
        qualification: 'MBBS, MD',
        experienceYears: 5,
        rating: 0.0,
        reviewCount: 0,
        clinicName: 'Clean Clinic',
        phone: '',
        personalPhone: '',
        clinicPhone: '',
        email: 'user_8985000001@dentaguru.internal', // Synthetic internal email MUST be hidden
        status: 'Available',
        nextAvailableSlots: const [],
        consultationFee: '',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: DoctorProfileScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Dr. Clean Profile'), findsOneWidget);
      expect(find.byKey(const Key('doctor_own_email')), findsNothing);
      expect(find.byKey(const Key('doctor_own_clinic_contact')), findsNothing);
      expect(find.byKey(const Key('doctor_own_personal_contact')), findsNothing);
      expect(find.textContaining('@dentaguru.internal'), findsNothing);
      expect(find.textContaining('Clinic Contact Number Not Available'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Doctor with saved email & contact numbers -> displays only entered email, clinic & personal contact', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final svc = PatientProblemService();
      final prevDoc = svc.currentDoctor;
      addTearDown(() => svc.currentDoctor = prevDoc);

      svc.currentDoctor = DoctorModel(
        id: 'doc-full',
        userId: 'user-full',
        name: 'Dr. Full Profile',
        specialty: 'Cardiology',
        qualification: 'MBBS, MD',
        experienceYears: 7,
        rating: 0.0,
        reviewCount: 0,
        clinicName: 'Heart Care',
        phone: '+91 8985732912',
        clinicPhone: '8985732912',
        clinicPhoneCountryCode: '+91',
        personalPhone: '8985732911',
        personalPhoneCountryCode: '+91',
        canViewPersonalPhone: true,
        email: 'dr.full@heartcare.in',
        status: 'Available',
        nextAvailableSlots: const [],
        consultationFee: '',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: DoctorProfileScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('doctor_own_email')), findsOneWidget);
      expect(find.text('dr.full@heartcare.in'), findsOneWidget);
      expect(find.byKey(const Key('doctor_own_clinic_contact')), findsOneWidget);
      expect(find.text('Clinic: +91 8985732912'), findsOneWidget);
      expect(find.byKey(const Key('doctor_own_personal_contact')), findsOneWidget);
      expect(find.text('Personal (Private): +91 8985732911'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Edit Profile sheet exposes optional email field with empty initial value when unset', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final svc = PatientProblemService();
      final prevDoc = svc.currentDoctor;
      addTearDown(() => svc.currentDoctor = prevDoc);

      svc.currentDoctor = DoctorModel(
        id: 'doc-edit-1',
        userId: 'user-edit-1',
        name: 'Dr. Edit Test',
        specialty: 'General Medicine',
        qualification: 'MBBS',
        experienceYears: 4,
        rating: 0.0,
        reviewCount: 0,
        clinicName: 'Edit Clinic',
        phone: '',
        personalPhone: '',
        clinicPhone: '',
        email: '',
        status: 'Available',
        nextAvailableSlots: const [],
        consultationFee: '',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: DoctorProfileScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byKey(const Key('doctor_profile_edit_button')));
      await tester.pumpAndSettle();

      final emailField = find.byKey(const Key('edit_doctor_email_field'));
      expect(emailField, findsOneWidget);
      final TextFormField tf = tester.widget(emailField);
      expect(tf.controller?.text ?? '', isEmpty);

      final personalField = find.byKey(const Key('edit_doctor_personal_phone_field'));
      expect(personalField, findsOneWidget);
      final TextFormField ptf = tester.widget(personalField);
      expect(ptf.controller?.text ?? '', isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Patient-facing DoctorProfileScreen NEVER exposes private personal phone', (tester) async {
      final doc = DoctorModel(
        id: 'doc-priv',
        name: 'Dr. Privacy Check',
        specialty: 'Dermatology',
        qualification: 'MBBS, MD',
        experienceYears: 6,
        rating: 0.0,
        reviewCount: 0,
        clinicName: 'Skin Studio',
        phone: '+91 8985732912',
        clinicPhone: '8985732912',
        clinicPhoneCountryCode: '+91',
        personalPhone: '8985732911',
        personalPhoneCountryCode: '+91',
        canViewPersonalPhone: true,
        email: 'user_8985732911@dentaguru.internal',
        status: 'Available',
        nextAvailableSlots: const [],
        consultationFee: '',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: patient_view.DoctorProfileScreen(doctor: doc, isAdminView: false),
        ),
      );
      await tester.pump();

      expect(find.textContaining('8985732912'), findsOneWidget);
      expect(find.textContaining('8985732911'), findsNothing);
      expect(find.textContaining('@dentaguru.internal'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
