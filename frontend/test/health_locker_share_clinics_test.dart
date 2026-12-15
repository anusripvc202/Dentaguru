import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_shared_records_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  final service = PatientProblemService();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SessionService().saveSession(
      token: 'test-jwt-pat-1',
      userId: 'pat-test-1',
      name: 'Asha Patient',
      email: 'asha@test.com',
      phone: '+919999900001',
      role: 'Patient',
    );
    ApiService.debugShareRecordsWithClinicsOverride = null;
    ApiService.debugRevokeClinicRecordShareOverride = null;
    ApiService.debugFetchSharedRecordsForClinicOverride = null;

    service.currentPatient = PatientProfile(
      id: 'pat-test-1',
      name: 'Asha Patient',
      phone: '+919999900001',
      email: 'asha@test.com',
      age: '30',
      gender: 'Female',
      address: 'Road 1, Banjara Hills',
      city: 'Hyderabad',
      state: 'Telangana',
      district: 'Hyderabad',
      pincode: '500034',
    );

    final doc1 = DoctorModel(
      id: 'doc-loke-1',
      userId: 'doc-loke-u1',
      name: 'Dr. Loke',
      specialty: 'General Dentistry',
      qualification: 'BDS',
      experienceYears: 5,
      clinicName: 'Devis Clinic',
      phone: '+919123456780',
      email: 'loke@doc.test',
      status: 'Available',
      rating: 4.8,
      reviewCount: 12,
      nextAvailableSlots: const ['10:00 AM'],
      consultationFee: '500',
    );

    final clinic1 = ClinicModel(
      id: 'clinic-devis-1',
      userId: 'clinic-devis-u1',
      clinicName: 'Devis Clinic',
      location: 'Banjara Hills, Hyderabad',
      city: 'Hyderabad',
      email: 'devis@clinic.test',
    );
    final clinic2 = ClinicModel(
      id: 'clinic-raghu-2',
      userId: 'clinic-raghu-u2',
      clinicName: 'Raghu Hospital',
      location: 'MG Road, Vijayawada',
      city: 'Vijayawada',
      email: 'raghu@clinic.test',
    );

    service.setDoctorsForTesting([doc1], myDoctors: [doc1]);
    service.setClinicsForTesting([clinic1, clinic2], myFavouriteClinics: [clinic1, clinic2]);

    service.addMedicalRecord({
      'id': 'rec-rx-1',
      'patientId': 'pat-test-1',
      'patientName': 'Asha Patient',
      'title': 'prescription',
      'category': 'Prescription',
      'type': 'prescription',
      'date': '2026-12-14',
      'sharedWith': <Map<String, dynamic>>[],
      'sharedWithClinics': <Map<String, dynamic>>[],
    });
    service.addMedicalRecord({
      'id': 'rec-lab-2',
      'patientId': 'pat-test-1',
      'patientName': 'Asha Patient',
      'title': 'CBC Lab Report',
      'category': 'Lab Report',
      'type': 'document',
      'date': '2026-12-14',
      'sharedWith': <Map<String, dynamic>>[],
      'sharedWithClinics': <Map<String, dynamic>>[],
    });
  });

  tearDown(() {
    ApiService.debugShareRecordsWithClinicsOverride = null;
    ApiService.debugRevokeClinicRecordShareOverride = null;
    ApiService.debugFetchSharedRecordsForClinicOverride = null;
  });

  testWidgets('Health Locker Share popup supports switching between Favourite Doctors and Favourite Clinics with multi-select and dynamic CTA', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    List<String>? capturedRecordIds;
    List<Map<String, dynamic>>? capturedClinics;
    bool? capturedConsent;

    ApiService.debugShareRecordsWithClinicsOverride = ({
      required String patientId,
      required String patientName,
      required List<String> recordIds,
      required List<Map<String, dynamic>> clinics,
      required bool consentConfirmed,
    }) async {
      capturedRecordIds = List<String>.from(recordIds);
      capturedClinics = List<Map<String, dynamic>>.from(clinics);
      capturedConsent = consentConfirmed;
      return {
        'success': true,
        'message': 'Successfully shared ${recordIds.length} record(s) with ${clinics.length} clinics.',
        'records': [
          {
            'id': 'rec-rx-1',
            'patientId': 'pat-test-1',
            'patientName': 'Asha Patient',
            'recordSource': 'patient_upload',
            'title': 'prescription',
            'category': 'Prescription',
            'date': '2026-12-14',
            'sharedWith': <Map<String, dynamic>>[],
            'sharedWithClinics': clinics.map((c) => {
              'clinicId': c['clinicId'],
              'clinicName': c['clinicName'],
              'sharedByPatientId': patientId,
              'sharedByPatientName': patientName,
              'sharedAt': '2026-12-14T10:00:00.000Z',
            }).toList(),
          },
          {
            'id': 'rec-lab-2',
            'patientId': 'pat-test-1',
            'patientName': 'Asha Patient',
            'recordSource': 'patient_upload',
            'title': 'CBC Lab Report',
            'category': 'Lab Report',
            'date': '2026-12-14',
            'sharedWith': <Map<String, dynamic>>[],
            'sharedWithClinics': clinics.map((c) => {
              'clinicId': c['clinicId'],
              'clinicName': c['clinicName'],
              'sharedByPatientId': patientId,
              'sharedByPatientName': patientName,
              'sharedAt': '2026-12-14T10:00:00.000Z',
            }).toList(),
          },
        ],
      };
    };

    await tester.pumpWidget(
      const MaterialApp(
        home: PatientDashboardScreen(initialTabIndex: 3),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    // Scroll horizontally to Medical Reports subtab and tap
    await tester.ensureVisible(find.byKey(const Key('locker_tab_xrays_reports')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.ensureVisible(find.byKey(const Key('locker_tab_xrays_reports')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('locker_tab_xrays_reports')));
    await tester.pump(const Duration(milliseconds: 350));

    // Open Health Locker Share modal
    final openBtn = find.byKey(const Key('share_multiple_records_button'));
    expect(openBtn, findsOneWidget);
    await tester.tap(openBtn);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 500));

    // Default state: Favourite Doctors tab active, CTA says "with Doctor"
    expect(find.text('Favourite Doctors'), findsOneWidget);
    expect(find.text('Favourite Clinics'), findsOneWidget);
    expect(find.text('Dr. Loke'), findsWidgets);
    expect(find.text('Share Selected (0) with Doctor'), findsOneWidget);

    // Switch to Favourite Clinics tab
    await tester.tap(find.byKey(const Key('share_recipient_tab_clinics')));
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Share with Favourite Clinic'), findsOneWidget);
    expect(find.text('Devis Clinic'), findsOneWidget);
    expect(find.text('Raghu Hospital'), findsOneWidget);
    expect(find.text('Share Selected (0) with Clinic'), findsOneWidget);

    // Select second Favourite Clinic (Devis Clinic is preselected -> multi-select both!)
    await tester.tap(find.byKey(const Key('share_fav_clinic_tile_clinic-raghu-2')));
    await tester.pump(const Duration(milliseconds: 250));

    // Select both records (Prescription + Lab Report)
    await tester.tap(find.text('prescription').last);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('CBC Lab Report').last);
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Share Selected (2) with Clinic'), findsOneWidget);

    // Tap submit -> Consent confirmation dialog appears
    await tester.ensureVisible(find.byKey(const Key('submit_share_records_button')));
    await tester.tap(find.byKey(const Key('submit_share_records_button')));
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const Key('confirm_share_dialog_button')), findsOneWidget);
    expect(find.textContaining('Devis Clinic, Raghu Hospital'), findsOneWidget);

    // Confirm consent & share
    await tester.tap(find.byKey(const Key('confirm_share_dialog_button')));
    await tester.pump(const Duration(milliseconds: 400));

    expect(capturedConsent, isTrue);
    expect(capturedRecordIds, containsAll(['rec-rx-1', 'rec-lab-2']));
    expect(capturedClinics?.map((c) => c['clinicId']).toList(), containsAll(['clinic-devis-1', 'clinic-raghu-2']));
  });

  testWidgets('ClinicSharedRecordsScreen displays authorized patient records with patient identity and share date', (tester) async {
    ApiService.debugFetchSharedRecordsForClinicOverride = ({
      String? clinicId,
      String? clinicUserId,
      String? clinicEmail,
      String? patientId,
    }) async {
      return [
        {
          'id': 'rec-rx-1',
          'patientId': 'pat-test-1',
          'patientName': 'Asha Patient',
          'title': 'prescription',
          'category': 'Prescription',
          'date': '2026-12-14',
          'sharedAt': '2026-12-14T10:00:00.000Z',
          'sharedWithClinics': [
            {
              'clinicId': 'clinic-devis-1',
              'clinicName': 'Devis Clinic',
              'sharedByPatientId': 'pat-test-1',
              'sharedByPatientName': 'Asha Patient',
              'sharedAt': '2026-12-14T10:00:00.000Z',
            }
          ],
        },
      ];
    };

    await tester.pumpWidget(
      const MaterialApp(
        home: ClinicSharedRecordsScreen(
          clinicName: 'Devis Clinic',
          clinicId: 'clinic-devis-1',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Shared Patient Records'), findsOneWidget);
    expect(find.text('prescription'), findsOneWidget);
    expect(find.textContaining('Asha Patient'), findsOneWidget);
    expect(find.byKey(const Key('clinic_view_shared_record_rec-rx-1')), findsOneWidget);
  });

  testWidgets('Health Locker record card displays Shared with Favourite Clinics chip and supports one-tap Revoke', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    String? revokedRecordId;
    String? revokedClinicId;

    ApiService.debugRevokeClinicRecordShareOverride = ({
      required String recordId,
      required String patientId,
      required String clinicId,
    }) async {
      revokedRecordId = recordId;
      revokedClinicId = clinicId;
      return {
        'success': true,
        'message': 'Clinic sharing permission revoked successfully.',
        'record': {
          'id': recordId,
          'patientId': patientId,
          'patientName': 'Asha Patient',
          'recordSource': 'patient_upload',
          'title': 'CBC Lab Report',
          'category': 'Lab Report',
          'date': '2026-12-14',
          'sharedWith': [
            {
              'doctorId': 'doc-loke-1',
              'doctorName': 'Dr. Loke',
            }
          ],
          'sharedWithClinics': <Map<String, dynamic>>[],
        },
      };
    };

    service.addMedicalRecord({
      'id': 'rec-lab-revoke',
      'patientId': 'pat-test-1',
      'patientName': 'Asha Patient',
      'recordSource': 'patient_upload',
      'title': 'CBC Lab Report',
      'category': 'Lab Report',
      'type': 'document',
      'date': '2026-12-14',
      'sharedWith': [
        {
          'doctorId': 'doc-loke-1',
          'doctorName': 'Dr. Loke',
        }
      ],
      'sharedWithClinics': [
        {
          'clinicId': 'clinic-devis-1',
          'clinicName': 'Devis Clinic',
          'sharedAt': '2026-12-14T10:00:00.000Z',
        }
      ],
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: PatientDashboardScreen(initialTabIndex: 3),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.ensureVisible(find.byKey(const Key('locker_tab_xrays_reports')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('locker_tab_xrays_reports')));
    await tester.pump(const Duration(milliseconds: 350));

    final revokeFinder = find.byKey(const Key('revoke_clinic_share_rec-lab-revoke_clinic-devis-1'));
    expect(find.text('Shared with Favourite Clinics'), findsOneWidget);
    expect(revokeFinder, findsOneWidget);

    await tester.ensureVisible(revokeFinder);
    await tester.tap(revokeFinder);
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const Key('confirm_revoke_clinic_share_button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirm_revoke_clinic_share_button')));
    await tester.pump(const Duration(milliseconds: 400));

    expect(revokedRecordId, 'rec-lab-revoke');
    expect(revokedClinicId, 'clinic-devis-1');
  });
}
