import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/doctor_search_helper.dart';

void main() {
  group('Universal Search Helper — Doctors, Clinics, Patients, Referrals & Records', () {
    final doctor = DoctorModel.fromJson({
      'id': 'doc-1',
      'name': 'Dr. Nikhil Sharma',
      'specialty': 'Cardiologist',
      'qualification': 'MD Cardiology',
      'clinicName': 'Devis Clinic',
      'clinicAddress': 'Banjara Hills Road 12',
      'city': 'Hyd',
      'district': 'Hyderabad',
      'state': 'Telangana',
      'pincode': '500100',
      'phone': '+91 8985732915',
      'email': 'nikhil@example.com',
      'status': 'Available',
      'clinicPhone': '8985732915',
      'rating': 4.8,
      'reviewCount': 42,
      'experienceYears': 10,
      'consultationFee': 600,
    });

    final clinic = ClinicModel(
      id: 'clinic-1',
      clinicName: 'Raghu Hospital',
      clinicAddress: 'Station Road, Hanumakonda',
      location: 'Hanumakonda',
      city: 'Hanumakonda',
      district: 'Warangal',
      state: 'Telangana',
      pincode: '506001',
      phone: '9849944530',
      email: 'raghu@example.com',
    );

    final referral = PatientReferral.fromJson({
      'id': 'REF-4455',
      'referral_code': 'REF-4455',
      'appointment_id': 'APT-8899',
      'referrer_patient_id': 'pat-1',
      'referrer_patient_name': 'Ramesh',
      'referred_patient_name': 'Suresh Kumar',
      'referred_patient_mobile': '9063663180',
      'referred_patient_city': 'Hyderabad',
      'referred_patient_pincode': '500100',
      'doctor_id': 'doc-1',
      'doctor_name': 'Dr. Nikhil Sharma',
      'doctor_specialty': 'Cardiologist',
      'clinic_id': 'clinic-1',
      'clinic_name': 'Devis Clinic',
      'destination_clinic_name': 'Devis Clinic',
      'destination_clinic_city': 'Hyderabad',
      'destination_clinic_pincode': '500100',
      'status': 'Pending',
      'created_at': '2026-12-17T10:00:00Z',
    });

    final sharedRecord = <String, dynamic>{
      'id': 'REC-7788',
      'patient_id': 'PAT-9001',
      'patient_name': 'Suresh Kumar',
      'patient_phone': '9063663180',
      'doctor_name': 'Dr. Nikhil Sharma',
      'clinic_name': 'Devis Clinic',
      'diagnosis': 'Hypertension Follow-up',
      'title': 'ECG Report',
      'city': 'Hyderabad',
      'district': 'Hyderabad',
      'pincode': '500100',
    };

    test('matchesDoctorModel matches name, specialty, clinic, district, pincode, and normalized phones', () {
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, 'Nikhil'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, 'Cardio'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, 'Devis'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, 'Hyderabad'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, '500100'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, '5001'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, '8985732915'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, '+91 89857 32915'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, '08985732915'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, '89857'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, 'Nikhil 500100'), isTrue);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, '506001'), isFalse);
      expect(DoctorSearchHelper.matchesDoctorModel(doctor, 'Dermatologist'), isFalse);
    });

    test('matchesClinicModel matches name, normalized clinic mobile, full/partial pincode, city, district, address', () {
      expect(DoctorSearchHelper.matchesClinicModel(clinic, 'Raghu'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, '9849944530'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, '+91 98499-44530'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, '98499'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, '506001'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, '506'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, 'Hanumakonda'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, 'Warangal'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, 'Station Road'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, 'Raghu 506001'), isTrue);
      expect(DoctorSearchHelper.matchesClinicModel(clinic, '500100'), isFalse);
    });

    test('matchesPatientFields matches name, ID, appointment/request IDs, normalized mobile, pincode, city, district', () {
      bool check(String q) => DoctorSearchHelper.matchesPatientFields(
            rawQuery: q,
            id: 'PAT-9001',
            name: 'Suresh Kumar',
            phone: '9063663180',
            city: 'Khammam',
            district: 'Khammam',
            state: 'Telangana',
            pincode: '507001',
            address: 'Wyra Road',
            extraIds: const ['APT-8899', 'REQ-3322'],
          );

      expect(check('Suresh'), isTrue);
      expect(check('PAT-9001'), isTrue);
      expect(check('APT-8899'), isTrue);
      expect(check('REQ-3322'), isTrue);
      expect(check('9063663180'), isTrue);
      expect(check('+91 90636 63180'), isTrue);
      expect(check('09063663180'), isTrue);
      expect(check('90636'), isTrue);
      expect(check('507001'), isTrue);
      expect(check('507'), isTrue);
      expect(check('Khammam'), isTrue);
      expect(check('Wyra'), isTrue);
      expect(check('Suresh 507001'), isTrue);
      expect(check('9999999999'), isFalse);
    });

    test('matchesReferralModel matches referral ID, appointment ID, patient name/phone, doctor, clinic, specialty, pincode', () {
      expect(DoctorSearchHelper.matchesReferralModel(referral, 'REF-4455'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, 'APT-8899'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, 'Suresh'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, '+91 90636 63180'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, '90636'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, 'Nikhil'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, 'Cardiologist'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, 'Devis Clinic'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, '500100'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, 'Hyderabad'), isTrue);
      expect(DoctorSearchHelper.matchesReferralModel(referral, '506001'), isFalse);
    });

    test('matchesSharedRecordMap matches record ID, patient name/mobile, doctor, clinic, diagnosis, city, pincode', () {
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, 'REC-7788'), isTrue);
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, 'PAT-9001'), isTrue);
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, 'Suresh'), isTrue);
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, '+91 90636 63180'), isTrue);
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, 'Nikhil'), isTrue);
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, 'Devis'), isTrue);
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, 'Hypertension'), isTrue);
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, '500100'), isTrue);
      expect(DoctorSearchHelper.matchesSharedRecordMap(sharedRecord, '506001'), isFalse);
    });
  });
}
