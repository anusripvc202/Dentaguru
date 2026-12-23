const test = require('node:test');
const assert = require('node:assert/strict');
const {
  matchesDoctorSearchQuery,
  matchesClinicSearchQuery,
  classifySearchIntent,
  filterDoctorsBySearchIntent,
  filterClinicsBySearchIntent,
} = require('../src/utils/doctorSearchHelper');

const devisClinic = {
  id: 'clinic-devis',
  clinicName: 'Devis Clinic',
  clinicAddress: 'Kompally',
  city: 'Hyd',
  pincode: '500100',
  phone: '8985732915',
  associatedDoctors: [
    { name: 'Loke', specialty: 'General Dentistry', status: 'ACTIVE' },
    { name: 'Dr. Nikhil', specialty: 'Orthodontics', status: 'ACTIVE' },
    { name: 'Dr. Ghost', specialty: 'Cardiology', status: 'REMOVED' },
  ],
};

const smileClinic = {
  id: 'clinic-smile',
  clinicName: 'Smile Care Center',
  clinicAddress: 'Banjara Hills',
  city: 'Hyderabad',
  pincode: '500034',
  phone: '9123456780',
  associatedDoctors: [
    { name: 'Dr. Ananya', specialty: 'Cardiology', status: 'ACTIVE' },
  ],
};

test('matchesDoctorSearchQuery matches "Dr. Loke" even when stored name omits "Dr." prefix', () => {
  const docNoPrefix = { name: 'Loke', fullName: 'Loke', specialty: 'General Dentistry' };
  const docWithPrefix = { name: 'Dr. Loke', fullName: 'Dr. Loke', specialty: 'General Dentistry' };
  const otherDoc = { name: 'Dr. Nikhil', fullName: 'Dr. Nikhil', specialty: 'Orthodontics' };

  assert.equal(matchesDoctorSearchQuery(docNoPrefix, 'Dr. Loke'), true);
  assert.equal(matchesDoctorSearchQuery(docNoPrefix, 'loke'), true);
  assert.equal(matchesDoctorSearchQuery(docWithPrefix, 'Dr. Loke'), true);
  assert.equal(matchesDoctorSearchQuery(docWithPrefix, 'loke'), true);
  assert.equal(matchesDoctorSearchQuery(otherDoc, 'Dr. Loke'), false);
});

test('matchesClinicSearchQuery matches "Dr. Loke" only on clinic with active Loke and excludes unrelated clinic', () => {
  assert.equal(matchesClinicSearchQuery(devisClinic, 'Dr. Loke'), true);
  assert.equal(matchesClinicSearchQuery(smileClinic, 'Dr. Loke'), false);
});

test('matchesClinicSearchQuery rejects cross-doctor multi-token combinations', () => {
  // Loke is General Dentistry, Nikhil is Orthodontics -> neither single doctor satisfies both.
  assert.equal(matchesClinicSearchQuery(devisClinic, 'Loke Orthodontics'), false);
  // Nikhil IS Orthodontics -> single doctor satisfies both.
  assert.equal(matchesClinicSearchQuery(devisClinic, 'Dr. Nikhil Orthodontics'), true);
  // Clinic city + single doctor -> valid.
  assert.equal(matchesClinicSearchQuery(devisClinic, 'Loke Hyd'), true);
});

test('matchesClinicSearchQuery excludes REMOVED associated doctors', () => {
  assert.equal(matchesClinicSearchQuery(devisClinic, 'Dr. Ghost'), false);
  assert.equal(matchesClinicSearchQuery(devisClinic, 'Ghost'), false);
});

test('matchesClinicSearchQuery preserves clinic name, pincode, and phone searches', () => {
  assert.equal(matchesClinicSearchQuery(devisClinic, 'Devis Clinic'), true);
  assert.equal(matchesClinicSearchQuery(devisClinic, '500100'), true);
  assert.equal(matchesClinicSearchQuery(devisClinic, '8985732915'), true);
  assert.equal(matchesClinicSearchQuery(smileClinic, '500100'), false);
  assert.equal(matchesClinicSearchQuery(smileClinic, '8985732915'), false);
});

test('classifySearchIntent detects phone/pincode, doctorPrefix, clinic, and plainText deterministically', () => {
  const clinicNames = new Set(['srinus clinic', 'devis clinic', 'apollo heart']);
  assert.equal(classifySearchIntent('', clinicNames), 'none');
  assert.equal(classifySearchIntent('500100', clinicNames), 'phoneOrPincode');
  assert.equal(classifySearchIntent('7095015195', clinicNames), 'phoneOrPincode');
  assert.equal(classifySearchIntent('+91 91234 56780', clinicNames), 'phoneOrPincode');
  assert.equal(classifySearchIntent('Dr. Sri', clinicNames), 'doctorPrefix');
  assert.equal(classifySearchIntent('Doctor Loke', clinicNames), 'doctorPrefix');
  assert.equal(classifySearchIntent('Srinus Clinic', clinicNames), 'clinic');
  assert.equal(classifySearchIntent('apollo heart', clinicNames), 'clinic');
  assert.equal(classifySearchIntent('sri', clinicNames), 'plainText');
  assert.equal(classifySearchIntent('rag', clinicNames), 'plainText');
});

test('filterDoctorsBySearchIntent and filterClinicsBySearchIntent never match partial clinic name for "sri"', () => {
  const doctors = [
    { id: 'd1', name: 'Dr. Raghava', clinicName: 'Srinus Clinic', specialty: 'Dermatology', city: 'Hyd', pincode: '500100' },
    { id: 'd2', name: 'Dr. Sri', clinicName: 'Beta Dental', specialty: 'Neurology', city: 'Hyd', pincode: '500034' },
  ];
  const clinics = [
    {
      id: 'c1',
      clinicName: 'Srinus Clinic',
      city: 'Hyd',
      pincode: '500100',
      phone: '7095015195',
      associatedDoctors: [{ name: 'Dr. Raghava', specialty: 'Dermatology', status: 'ACTIVE' }],
    },
    {
      id: 'c2',
      clinicName: 'Beta Dental',
      city: 'Hyd',
      pincode: '500034',
      phone: '9000012345',
      associatedDoctors: [{ name: 'Dr. Sri', specialty: 'Neurology', status: 'ACTIVE' }],
    },
  ];

  // 1. "sri" with Dr. Sri present -> ONLY Dr. Sri & Beta Dental (NOT Srinus Clinic / Dr. Raghava!)
  assert.deepEqual(filterDoctorsBySearchIntent(doctors, 'sri').map((d) => d.id), ['d2']);
  assert.deepEqual(filterClinicsBySearchIntent(clinics, 'sri').map((c) => c.id), ['c2']);

  // 2. "sri" when NO doctor named *sri* exists falls back to partial clinic name -> Srinus Clinic & Dr. Raghava
  assert.deepEqual(filterDoctorsBySearchIntent([doctors[0]], 'sri').map((d) => d.id), ['d1']);
  assert.deepEqual(filterClinicsBySearchIntent([clinics[0]], 'sri').map((c) => c.id), ['c1']);

  // 3. "rag" -> ONLY Dr. Raghava & Srinus Clinic
  assert.deepEqual(filterDoctorsBySearchIntent(doctors, 'rag').map((d) => d.id), ['d1']);
  assert.deepEqual(filterClinicsBySearchIntent(clinics, 'rag').map((c) => c.id), ['c1']);

  // 4. "Srinus Clinic" (explicit clinic intent) -> Srinus Clinic & Dr. Raghava
  assert.deepEqual(filterClinicsBySearchIntent(clinics, 'Srinus Clinic').map((c) => c.id), ['c1']);
  assert.deepEqual(filterDoctorsBySearchIntent(doctors, 'Srinus Clinic').map((d) => d.id), ['d1']);

  // 5. Clinic contact & pincode preserved
  assert.deepEqual(filterClinicsBySearchIntent(clinics, '7095015195').map((c) => c.id), ['c1']);
  assert.deepEqual(filterClinicsBySearchIntent(clinics, '500100').map((c) => c.id), ['c1']);

  // 6. Partial clinic prefix "gls" finds GLS DENTAL LASER & IMPLANT CENTRE & its active doctors
  const glsDoctors = [
    ...doctors,
    { id: 'd3', name: 'Dr. G Pradeep', clinicName: 'GLS DENTAL LASER & IMPLANT CENTRE', specialty: 'Dentistry', city: 'Warangal', pincode: '506001' },
    {
      id: 'd4',
      name: 'Dr. Sana',
      clinicName: 'Devis Clinic',
      specialty: 'Dentistry',
      city: 'Hyd',
      pincode: '500100',
      associatedClinics: [{ clinicName: 'GLS DENTAL LASER & IMPLANT CENTRE', status: 'ACTIVE' }],
    },
  ];
  const glsClinics = [
    ...clinics,
    {
      id: 'c3',
      clinicName: 'GLS DENTAL LASER & IMPLANT CENTRE',
      city: 'Warangal',
      pincode: '506001',
      phone: '9550686566',
      associatedDoctors: [{ name: 'Dr. G Pradeep', specialty: 'Dentistry', status: 'ACTIVE' }],
    },
  ];
  assert.deepEqual(filterDoctorsBySearchIntent(glsDoctors, 'gls').map((d) => d.id), ['d3', 'd4']);
  assert.deepEqual(filterClinicsBySearchIntent(glsClinics, 'gls').map((c) => c.id), ['c3']);
});
