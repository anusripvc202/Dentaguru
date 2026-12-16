const test = require('node:test');
const assert = require('node:assert/strict');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-mobile-search';

const { Dentist, Clinic, User } = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');

function createMockRes() {
  return {
    statusCode: 200,
    body: null,
    headers: {},
    set(k, v) {
      this.headers[String(k).toLowerCase()] = v;
      return this;
    },
    status(c) {
      this.statusCode = c;
      return this;
    },
    json(p) {
      this.body = p;
      return this;
    },
  };
}

test('Clinic-linked doctor without separate clinic_phone matches registered mobile on both /referrals/search and /dentists without exposing personalPhone', async () => {
  const orig = {
    dentistFind: Dentist.find,
    clinicFind: Clinic.find,
    userFind: User.find,
  };

  const clinicRow = {
    id: 'clinic-raghu-1',
    user_id: 'u-clinic-raghu-1',
    clinic_name: 'Raghu Hospital',
    location: 'Hanumakonda',
    city: 'Hanumakonda',
    state: 'Telangana',
    pincode: '506001',
    phone: '9849944530',
    verified: true,
    verification_status: 'APPROVED',
  };

  const doctorUser = {
    id: 'u-doc-linked-clinic',
    name: 'sri',
    role: 'DOCTOR',
    email: 'sri@gshealth.test',
    phone: '9000123456',
    status: 'ACTIVE',
    is_deleted: false,
    city: 'Hanumakonda',
    state: 'Telangana',
    pincode: '506001',
  };

  const doctorRow = {
    id: 'dent-linked-clinic-1',
    user_id: doctorUser.id,
    clinic_id: clinicRow.id,
    speciality: 'Neurology',
    availability_status: 'Busy – Online Consultation',
    verification_status: 'APPROVED',
    is_deleted: false,
    users: doctorUser,
    clinics: {
      id: clinicRow.id,
      clinic_name: clinicRow.clinic_name,
      location: clinicRow.location,
    },
  };

  const separatedDoctorUser = {
    id: 'u-doc-separated',
    name: 'Dr. Private Separated',
    role: 'DOCTOR',
    email: 'privsep@gshealth.test',
    phone: '9777766666',
    status: 'ACTIVE',
    is_deleted: false,
    device_token: JSON.stringify({
      doctorContacts: {
        personalPhone: '9777766666',
        personalPhoneCountryCode: '+91',
        clinicPhone: '9111122222',
        clinicPhoneCountryCode: '+91',
        useSameContactNumber: false,
      },
    }),
  };

  const separatedDoctorRow = {
    id: 'dent-sep-1',
    user_id: separatedDoctorUser.id,
    clinic_id: clinicRow.id,
    speciality: 'Cardiology',
    availability_status: 'Available',
    verification_status: 'APPROVED',
    is_deleted: false,
    users: separatedDoctorUser,
    clinics: {
      id: clinicRow.id,
      clinic_name: clinicRow.clinic_name,
      location: clinicRow.location,
    },
  };

  try {
    Dentist.find = async () => [doctorRow, separatedDoctorRow];
    Clinic.find = async () => [clinicRow];
    User.find = async () => [doctorUser, separatedDoctorUser];

    const patientCaller = { id: 'pat-search-1', role: 'Patient' };

    for (const q of ['9000123456', '123456', '3456', '+91 90001 23456', '90001-23456']) {
      const refRes = createMockRes();
      await clinicController.searchDoctorsAndClinicsForReferral({ query: { q }, user: patientCaller }, refRes);
      assert.equal(refRes.statusCode, 200);
      assert.equal(refRes.body.doctors.length, 1, `Expected /referrals/search match for "${q}"`);
      assert.equal(refRes.body.doctors[0].id, doctorRow.id);
      assert.equal(refRes.body.doctors[0].personalPhone, undefined);
      assert.ok(!JSON.stringify(refRes.body.doctors).includes('9000123456'), 'Must never leak unseparated personal phone in JSON');

      const dentRes = createMockRes();
      await clinicController.getAllDentists({ query: { search: q, includeUnavailable: 'true' }, user: patientCaller }, dentRes);
      assert.equal(dentRes.statusCode, 200);
      assert.equal(dentRes.body.dentists.length, 1, `Expected /dentists match for "${q}"`);
      assert.equal(dentRes.body.dentists[0].id, doctorRow.id);
      assert.equal(dentRes.body.dentists[0].personalPhone, undefined);
    }

    // Clinic phone search still finds clinic & clinic-linked doctors
    const byClinicRes = createMockRes();
    await clinicController.searchDoctorsAndClinicsForReferral({ query: { q: '9849944530' }, user: patientCaller }, byClinicRes);
    assert.equal(byClinicRes.statusCode, 200);
    assert.equal(byClinicRes.body.clinics.length, 1);
    assert.equal(byClinicRes.body.doctors.length, 2);

    // Doctor who explicitly separated clinic_phone != personalPhone must NOT match via private personal phone
    const privateBlockedRef = createMockRes();
    await clinicController.searchDoctorsAndClinicsForReferral({ query: { q: '9777766666' }, user: patientCaller }, privateBlockedRef);
    assert.equal(privateBlockedRef.statusCode, 200);
    assert.equal(privateBlockedRef.body.doctors.length, 0);

    // Public clinic_phone of separated doctor DOES match cleanly
    const publicClinicRef = createMockRes();
    await clinicController.searchDoctorsAndClinicsForReferral({ query: { q: '9111122222' }, user: patientCaller }, publicClinicRef);
    assert.equal(publicClinicRef.statusCode, 200);
    assert.equal(publicClinicRef.body.doctors.length, 1);
    assert.equal(publicClinicRef.body.doctors[0].id, separatedDoctorRow.id);
  } finally {
    Dentist.find = orig.dentistFind;
    Clinic.find = orig.clinicFind;
    User.find = orig.userFind;
  }
});
