const test = require('node:test');
const assert = require('node:assert/strict');
const { validateOptionalDoctorRegistrationFields } = require('../src/utils/doctorClinicLocationHelper');

const baseDoctor = {
  name: 'Dr. Test Specialist',
  qualification: 'MBBS, MD',
  languages: ['English'],
  city: 'Hyderabad',
  pincode: '500100',
};

test('1. Blocks doctor registration with empty, null, or placeholder specialization', () => {
  for (const bad of ['', '   ', null, undefined, 'null', 'none', 'N/A', 'All', 'Not Available', 'Specialization not available']) {
    const res = validateOptionalDoctorRegistrationFields({ ...baseDoctor, specialty: bad });
    assert.equal(res.ok, false, `Expected failure for specialty=${String(bad)}`);
    assert.equal(res.message, 'Please select your specialization.');
  }
});

test('2. Allows doctor registration with valid specializations and preserves exact value', () => {
  for (const valid of ['Cardiology', 'Dermatology', 'General Medicine', 'Neurology', 'Dentistry']) {
    const res = validateOptionalDoctorRegistrationFields({ ...baseDoctor, specialty: valid });
    assert.equal(res.ok, true, `Expected success for specialty=${valid}`);
    assert.equal(res.specialty, valid);
  }
});
