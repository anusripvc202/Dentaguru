const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const Schemas = require('../src/models/Schemas');
const referralController = require('../src/controllers/referralController');

test('1. Backend & Edge referralController declare explicitNewPatientRequested before first use', () => {
  const files = [
    path.join(__dirname, '../src/controllers/referralController.js'),
    path.join(__dirname, '../../supabase/functions/_shared/core/controllers/referralController.js'),
  ];
  for (const file of files) {
    const src = fs.readFileSync(file, 'utf8');
    const declIdx = src.indexOf('const explicitNewPatientRequested =');
    const useIdx = src.indexOf('!explicitReferredPatientId || explicitNewPatientRequested');
    assert.ok(declIdx > 0, `Declaration missing in ${file}`);
    assert.ok(useIdx > 0, `Usage missing in ${file}`);
    assert.ok(
      declIdx < useIdx,
      `explicitNewPatientRequested must be declared before first use in ${file}`
    );
  }
});

test('2. Clinic referring an existing patient with explicit referredPatientId never throws TDZ ReferenceError', async () => {
  const clinicUserId = '11111111-1111-4111-8111-111111111111';
  const clinicId = '22222222-2222-4222-8222-222222222222';
  const patientId = '33333333-3333-4333-8333-333333333333';
  const destClinicId = '44444444-4444-4444-8444-444444444444';

  const origUserFindById = Schemas.User.findById;
  const origClinicFindById = Schemas.Clinic.findById;
  const origClinicFindOne = Schemas.Clinic.findOne;
  const origApptFind = Schemas.Appointment.find;
  const origRefFind = Schemas.Referral.find;
  const origReqFind = Schemas.PatientProblemRequest?.find;
  const origRefCheckDup = Schemas.Referral.checkDuplicate;
  const origRefCreate = Schemas.Referral.create;
  const origNotifCreate = Schemas.Notification.create;

  Schemas.User.findById = async (id) => {
    if (id === clinicUserId) {
      return { id: clinicUserId, role: 'Clinic', name: 'srinus clinic', status: 'Active', phone: '9063296182' };
    }
    if (id === patientId) {
      return { id: patientId, role: 'Patient', name: 'Anu', status: 'Active', phone: '9876543210' };
    }
    return null;
  };
  Schemas.Clinic.findById = async (id) => {
    if (id === clinicId) {
      return { id: clinicId, user_id: clinicUserId, clinic_name: 'srinus clinic', phone: '9063296182', status: 'Active' };
    }
    if (id === destClinicId) {
      return { id: destClinicId, user_id: '55555555-5555-4555-8555-555555555555', clinic_name: 'Devis Clinic', phone: '8985732915', status: 'Active' };
    }
    return null;
  };
  Schemas.Clinic.findOne = async (q) => {
    if (q?.user_id === clinicUserId) {
      return { id: clinicId, user_id: clinicUserId, clinic_name: 'srinus clinic', phone: '9063296182', status: 'Active' };
    }
    return null;
  };
  Schemas.Appointment.find = async () => [];
  Schemas.Referral.find = async () => [];
  if (Schemas.PatientProblemRequest) Schemas.PatientProblemRequest.find = async () => [];
  Schemas.Referral.checkDuplicate = async () => null;
  Schemas.Referral.create = async (p) => ({ ...p, id: '66666666-6666-4666-8666-666666666666' });
  Schemas.Notification.create = async () => ({ id: 'notif-1' });

  try {
    let statusCode = 200;
    let payload = null;
    await referralController.createReferral(
      {
        user: { id: clinicUserId, role: 'Clinic', name: 'srinus clinic' },
        headers: {},
        body: {
          referrerPatientId: clinicUserId,
          referredPatientId: patientId,
          referredPatientName: 'Anu',
          referredPatientMobile: '9876543210',
          clinicId: destClinicId,
          requiredSpecialist: 'Clinic Referral',
          clinicalComplaint: 'Needs specialist review',
          referralReason: 'Needs specialist review',
          sendWhatsApp: false,
        },
      },
      {
        status(code) {
          statusCode = code;
          return this;
        },
        json(data) {
          payload = data;
          return data;
        },
      }
    );

    assert.notEqual(statusCode, 500, `Expected non-500 response, got 500: ${JSON.stringify(payload)}`);
    assert.equal(statusCode, 403);
    assert.equal(payload?.code, 'CLINIC_PATIENT_ACCESS_DENIED');
  } finally {
    Schemas.User.findById = origUserFindById;
    Schemas.Clinic.findById = origClinicFindById;
    Schemas.Clinic.findOne = origClinicFindOne;
    Schemas.Appointment.find = origApptFind;
    Schemas.Referral.find = origRefFind;
    if (Schemas.PatientProblemRequest) Schemas.PatientProblemRequest.find = origReqFind;
    Schemas.Referral.checkDuplicate = origRefCheckDup;
    Schemas.Referral.create = origRefCreate;
    Schemas.Notification.create = origNotifCreate;
  }
});
