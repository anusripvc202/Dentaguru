const test = require('node:test');
const assert = require('node:assert/strict');
const {
  classifyProblemToSpecialty,
  doctorMatchesSpecialtyConfig,
  isDoctorVerifiedForProblemMatch,
} = require('../src/config/specialtyClinicalConfig');

test('1. Skin problem maps to Dermatology', () => {
  const res = classifyProblemToSpecialty('Skin allergy, itching, rashes');
  assert.equal(res.specialty, 'Dermatology');
  assert.equal(res.specialtyCode, 'DERM');
  assert.equal(res.isEmergency, false);
  assert.match(res.disclaimer, /NOT a medical diagnosis/i);
});

test('2. Heart-related concern maps to Cardiology and flags emergency warning signs', () => {
  const routine = classifyProblemToSpecialty('Heart palpitations and high blood pressure');
  assert.equal(routine.specialty, 'Cardiology');
  assert.equal(routine.specialtyCode, 'CARDIO');

  const emergency = classifyProblemToSpecialty('Severe chest pain and shortness of breath');
  assert.equal(emergency.specialty, 'Cardiology');
  assert.equal(emergency.isEmergency, true);
  assert.ok(emergency.emergencyWarning);
});

test('3. Dental problem maps to Dentistry', () => {
  const res = classifyProblemToSpecialty('Sharp tooth pain and bleeding gums');
  assert.equal(res.specialty, 'Dentistry');
  assert.equal(res.specialtyCode, 'DENTAL');
});

test('4. General health problem maps to General Medicine', () => {
  const res = classifyProblemToSpecialty('Fever and weakness for 2 days');
  assert.equal(res.specialty, 'General Medicine');
  assert.equal(res.specialtyCode, 'GEN_MED');
});

test('5. Uncertain problem description safely routes to General Medicine', () => {
  const res = classifyProblemToSpecialty('Feeling uneasy since yesterday');
  assert.equal(res.specialty, 'General Medicine');
  assert.equal(res.specialtyCode, 'GEN_MED');
  assert.equal(res.confidence, 'uncertain');
  assert.equal(res.fallbackToGeneralMedicine, true);
});

test('6. Specialty matching rejects unrelated specialists and accepts canonical aliases', () => {
  assert.equal(doctorMatchesSpecialtyConfig('Dermatologist', 'Dermatology'), true);
  assert.equal(doctorMatchesSpecialtyConfig('General Physician / MBBS', 'General Medicine'), true);
  assert.equal(doctorMatchesSpecialtyConfig('Periodontist', 'Dentistry'), true);
  assert.equal(doctorMatchesSpecialtyConfig('Neurology', 'Dermatology'), false);
  assert.equal(doctorMatchesSpecialtyConfig('Dentistry', 'Cardiology'), false);
});

test('7. Verification & online eligibility filter rejects pending, rejected, suspended, deleted, and offline-only doctors', () => {
  assert.equal(isDoctorVerifiedForProblemMatch({ verification_status: 'VERIFIED', account_status: 'ACTIVE', online_consultation_enabled: true }), true);
  assert.equal(isDoctorVerifiedForProblemMatch({ verification_status: 'PENDING_VERIFICATION', account_status: 'ACTIVE' }), false);
  assert.equal(isDoctorVerifiedForProblemMatch({ verification_status: 'REJECTED', account_status: 'ACTIVE' }), false);
  assert.equal(isDoctorVerifiedForProblemMatch({ verification_status: 'VERIFIED', account_status: 'SUSPENDED' }), false);
  assert.equal(isDoctorVerifiedForProblemMatch({ verification_status: 'VERIFIED', online_consultation_enabled: false }), false);
});
