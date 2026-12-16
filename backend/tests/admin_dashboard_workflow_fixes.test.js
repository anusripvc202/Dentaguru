const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const { supabaseAdmin } = require('../src/config/supabase');
const assignmentController = require('../src/controllers/assignmentController');
const referralController = require('../src/controllers/referralController');
const authController = require('../src/controllers/authController');
const clinicController = require('../src/controllers/clinicController');
const appointmentController = require('../src/controllers/appointmentController');
const specialtyController = require('../src/controllers/specialtyController');
const adminActivityCalendarController = require('../src/controllers/adminActivityCalendarController');
const adminDataExportController = require('../src/controllers/adminDataExportController');

function createMockRes() {
  return {
    statusCode: 200,
    headers: {},
    body: null,
    setHeader(k, v) {
      this.headers[k] = v;
    },
    set(k, v) {
      this.headers[k] = v;
    },
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
    send(payload) {
      this.body = payload;
      return this;
    },
  };
}

async function run() {
  let passed = 0;

  const originals = {
    prFindById: Schemas.PatientProblemRequest.findById,
    prFind: Schemas.PatientProblemRequest.find,
    prFindByIdAndUpdate: Schemas.PatientProblemRequest.findByIdAndUpdate,
    prAtomicAssign: Schemas.PatientProblemRequest.atomicAssignDoctor,
    dentistFindById: Schemas.Dentist.findById,
    dentistFindByIdAndUpdate: Schemas.Dentist.findByIdAndUpdate,
    dentistFindOne: Schemas.Dentist.findOne,
    dentistFind: Schemas.Dentist.find,
    userFindById: Schemas.User.findById,
    userFindByIdAndUpdate: Schemas.User.findByIdAndUpdate,
    userFind: Schemas.User.find,
    suggCreate: Schemas.DentistSuggestion.create,
    suggFind: Schemas.DentistSuggestion.find,
    suggFindByIdAndUpdate: Schemas.DentistSuggestion.findByIdAndUpdate,
    suggMarkReassigned: Schemas.DentistSuggestion.markPreviousReassigned,
    histRecord: Schemas.PatientAssignmentHistory.recordAssignment,
    histGet: Schemas.PatientAssignmentHistory.getHistory,
    notifCreate: Schemas.Notification.create,
    districtFind: Schemas.District.find,
    districtFindById: Schemas.District.findById,
    subAdminDistGet: Schemas.SubAdminDistrict.getDistrictsForSubAdmin,
    subAdminDistForDist: Schemas.SubAdminDistrict.getSubAdminsForDistrict,
    clinicFind: Schemas.Clinic.find,
    refFindById: Schemas.Referral.findById,
    refFind: Schemas.Referral.find,
    refFindByIdAndUpdate: Schemas.Referral.findByIdAndUpdate,
    refCheckDup: Schemas.Referral.checkDuplicate,
    refUpdateForUser: Schemas.Referral.updateStatusForReferredUser,
    apptFindById: Schemas.Appointment.findById,
    apptFindByIdAndUpdate: Schemas.Appointment.findByIdAndUpdate,
    apptFind: Schemas.Appointment.find,
    apptStatusLog: Schemas.AppointmentStatusHistory.logTransition,
    medCreate: Schemas.MedicalRecord.create,
    medFind: Schemas.MedicalRecord.find,
    specFind: Schemas.MedicalSpecialty.find,
    auditCreate: Schemas.AuditLog?.create,
    supabaseFrom: supabaseAdmin.from,
  };

  const restore = () => {
    Schemas.PatientProblemRequest.findById = originals.prFindById;
    Schemas.PatientProblemRequest.find = originals.prFind;
    Schemas.PatientProblemRequest.findByIdAndUpdate = originals.prFindByIdAndUpdate;
    Schemas.PatientProblemRequest.atomicAssignDoctor = originals.prAtomicAssign;
    Schemas.Dentist.findById = originals.dentistFindById;
    Schemas.Dentist.findByIdAndUpdate = originals.dentistFindByIdAndUpdate;
    Schemas.Dentist.findOne = originals.dentistFindOne;
    Schemas.Dentist.find = originals.dentistFind;
    Schemas.User.findById = originals.userFindById;
    Schemas.User.findByIdAndUpdate = originals.userFindByIdAndUpdate;
    Schemas.User.find = originals.userFind;
    Schemas.DentistSuggestion.create = originals.suggCreate;
    Schemas.DentistSuggestion.find = originals.suggFind;
    Schemas.DentistSuggestion.findByIdAndUpdate = originals.suggFindByIdAndUpdate;
    Schemas.DentistSuggestion.markPreviousReassigned = originals.suggMarkReassigned;
    Schemas.PatientAssignmentHistory.recordAssignment = originals.histRecord;
    Schemas.PatientAssignmentHistory.getHistory = originals.histGet;
    Schemas.Notification.create = originals.notifCreate;
    Schemas.District.find = originals.districtFind;
    Schemas.District.findById = originals.districtFindById;
    Schemas.SubAdminDistrict.getDistrictsForSubAdmin = originals.subAdminDistGet;
    Schemas.SubAdminDistrict.getSubAdminsForDistrict = originals.subAdminDistForDist;
    Schemas.Clinic.find = originals.clinicFind;
    Schemas.Referral.findById = originals.refFindById;
    Schemas.Referral.find = originals.refFind;
    Schemas.Referral.findByIdAndUpdate = originals.refFindByIdAndUpdate;
    Schemas.Referral.checkDuplicate = originals.refCheckDup;
    Schemas.Referral.updateStatusForReferredUser = originals.refUpdateForUser;
    Schemas.Appointment.findById = originals.apptFindById;
    Schemas.Appointment.findByIdAndUpdate = originals.apptFindByIdAndUpdate;
    Schemas.Appointment.find = originals.apptFind;
    Schemas.AppointmentStatusHistory.logTransition = originals.apptStatusLog;
    Schemas.MedicalRecord.create = originals.medCreate;
    Schemas.MedicalRecord.find = originals.medFind;
    Schemas.MedicalSpecialty.find = originals.specFind;
    if (Schemas.AuditLog && originals.auditCreate) Schemas.AuditLog.create = originals.auditCreate;
    supabaseAdmin.from = originals.supabaseFrom;
  };

  const test = async (name, fn) => {
    try {
      await fn();
      passed++;
      console.log(`  PASS: ${name}`);
    } catch (err) {
      console.error(`  FAIL: ${name}`);
      console.error(err);
      process.exitCode = 1;
    } finally {
      restore();
    }
  };

  console.log('Running Admin Dashboard Workflow Fixes Backend Regression Suite...');

  // 1. Assignments & Audit Reassignment
  await test('1. reassignPatient rejects audit-only request_id=null and performs full atomic request reassignment when linked', async () => {
    const reqUuid = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const docAId = 'd1111111-1111-4111-8111-111111111111';
    const docBId = 'd2222222-2222-4222-8222-222222222222';
    const patientId = 'p1111111-1111-4111-8111-111111111111';

    Schemas.PatientAssignmentHistory.getHistory = async () => [];
    const missingReqRes = createMockRes();
    await assignmentController.reassignPatient(
      {
        user: { id: 'admin-1', role: 'ADMIN', name: 'Main Admin' },
        body: { patientId, newDoctorId: docBId, reason: 'No request linked' },
      },
      missingReqRes
    );
    assert.strictEqual(missingReqRes.statusCode, 400);
    assert.strictEqual(missingReqRes.body.code, 'REQUEST_ID_REQUIRED');

    let problemReqState = {
      id: reqUuid,
      patient_id: patientId,
      problem_category: 'Endodontics',
      status: 'DENTIST_ASSIGNED',
      suggested_dentist_id: docAId,
      city: 'Hyderabad',
      district: 'Hyderabad',
      state: 'Telangana',
      updated_at: '2026-12-15T10:00:00.000Z',
    };

    const reassignedCalls = [];
    const createdSuggestions = [];
    const createdNotifs = [];
    const createdHistory = [];

    Schemas.PatientProblemRequest.findById = async (id) => (id === reqUuid ? { ...problemReqState } : null);
    Schemas.PatientProblemRequest.atomicAssignDoctor = async (id, { updateData }) => {
      if (id !== reqUuid) return null;
      problemReqState = { ...problemReqState, ...updateData };
      return { ...problemReqState };
    };
    Schemas.Dentist.findById = async (id) => {
      if (id === docAId) {
        return {
          id: docAId,
          user_id: 'u-doc-a',
          name: 'Dr. Alpha',
          verification_status: 'APPROVED',
          availability_status: 'Available',
          users: { id: 'u-doc-a', name: 'Dr. Alpha', status: 'ACTIVE' },
        };
      }
      if (id === docBId) {
        return {
          id: docBId,
          user_id: 'u-doc-b',
          name: 'Dr. Beta',
          verification_status: 'APPROVED',
          availability_status: 'Available',
          users: { id: 'u-doc-b', name: 'Dr. Beta', status: 'ACTIVE' },
        };
      }
      return null;
    };
    Schemas.User.findById = async (id) => {
      if (id === patientId) {
        return { id: patientId, name: 'Test Patient', role: 'Patient', city: 'Hyderabad', district: 'Hyderabad', state: 'Telangana', status: 'ACTIVE' };
      }
      return null;
    };
    Schemas.District.find = async () => [{ id: '11111111-1111-4111-8111-111111111199', name: 'Hyderabad', state: 'Telangana', is_active: true }];
    Schemas.DentistSuggestion.markPreviousReassigned = async (rid, opts) => {
      reassignedCalls.push({ rid, ...opts });
      return [];
    };
    Schemas.DentistSuggestion.create = async (row) => {
      createdSuggestions.push(row);
      return row;
    };
    Schemas.PatientAssignmentHistory.recordAssignment = async (row) => {
      createdHistory.push(row);
      return { id: 'hist-new-1', ...row };
    };
    Schemas.Notification.create = async (row) => {
      createdNotifs.push(row);
      return row;
    };

    const okRes = createMockRes();
    await assignmentController.reassignPatient(
      {
        user: { id: 'admin-1', role: 'ADMIN', name: 'Main Admin' },
        body: {
          patientId,
          newDentistId: docBId,
          requestId: reqUuid,
          previousAssignmentId: 'aaaaaaaa-0000-4000-8000-000000000001',
          reason: 'Patient prefers Dr. Beta',
        },
      },
      okRes
    );

    assert.strictEqual(okRes.statusCode, 200);
    assert.strictEqual(okRes.body.success, true);
    assert.strictEqual(okRes.body.reassigned, true);
    assert.strictEqual(problemReqState.suggested_dentist_id, docBId);
    assert.strictEqual(reassignedCalls.length, 1);
    assert.strictEqual(createdSuggestions[0].dentist_id, docBId);
    assert.strictEqual(createdSuggestions[0].status, 'SUGGESTED');
    assert.strictEqual(createdHistory[0].requestId, reqUuid);
    assert.strictEqual(createdNotifs.some((n) => n.recipient_id === patientId && n.type === 'dentist_reassigned'), true);
    assert.strictEqual(createdNotifs.some((n) => n.recipient_id === 'u-doc-a' && n.type === 'referral_reassigned'), true);
    assert.strictEqual(createdNotifs.some((n) => n.recipient_id === 'u-doc-b' && n.type === 'referral_received'), true);
  });

  // 2. Referral Status Transitions (Accepted -> Contacted -> Completed + Backward/Terminal Blocks + Repeat after Completed)
  await test('2. updateReferralStatus supports Accepted->Contacted->Completed, blocks backward/duplicate/terminal, and checkDuplicate allows repeat after Completed', async () => {
    let refState = {
      id: 'ref-1',
      referrer_patient_id: 'pat-referrer',
      referred_patient_name: 'Riya',
      referred_patient_mobile: '9876543210',
      assigned_doctor_id: 'doc-1',
      doctor_id: 'doc-1',
      status: 'Accepted',
    };
    const sentNotifs = [];

    Schemas.Referral.findById = async (id) => (id === 'ref-1' ? { ...refState } : null);
    Schemas.Referral.findByIdAndUpdate = async (id, patch) => {
      if (id === 'ref-1') {
        refState = { ...refState, ...patch };
        return { ...refState };
      }
      return null;
    };
    Schemas.Dentist.findById = async () => ({ id: 'doc-1', user_id: 'doc-u1', name: 'Dr. One' });
    Schemas.Dentist.findOne = async () => ({ id: 'doc-1', user_id: 'doc-u1', name: 'Dr. One' });
    Schemas.User.findById = async () => ({ id: 'pat-referrer', name: 'Referrer', role: 'Patient' });
    Schemas.Notification.create = async (n) => {
      sentNotifs.push(n);
      return n;
    };

    // Duplicate Accepted -> Accepted must still reject cleanly
    const dupAcceptRes = createMockRes();
    await referralController.updateReferralStatus(
      { user: { id: 'doc-u1', role: 'Dentist' }, params: { referralId: 'ref-1' }, body: { status: 'Accepted' }, headers: {} },
      dupAcceptRes
    );
    assert.strictEqual(dupAcceptRes.statusCode, 409);
    assert.strictEqual(dupAcceptRes.body.code, 'REFERRAL_ALREADY_ACCEPTED');

    // Accepted -> Contacted succeeds
    const contactedRes = createMockRes();
    await referralController.updateReferralStatus(
      { user: { id: 'doc-u1', role: 'Dentist' }, params: { referralId: 'ref-1' }, body: { status: 'Contacted' }, headers: {} },
      contactedRes
    );
    assert.strictEqual(contactedRes.statusCode, 200);
    assert.strictEqual(refState.status, 'Contacted');

    // Backward Contacted -> Accepted rejected
    const backwardRes = createMockRes();
    await referralController.updateReferralStatus(
      { user: { id: 'doc-u1', role: 'Dentist' }, params: { referralId: 'ref-1' }, body: { status: 'Accepted' }, headers: {} },
      backwardRes
    );
    assert.strictEqual(backwardRes.statusCode, 409);
    assert.strictEqual(backwardRes.body.code, 'INVALID_STATUS_TRANSITION');

    // Contacted -> Completed succeeds
    const completedRes = createMockRes();
    await referralController.updateReferralStatus(
      { user: { id: 'doc-u1', role: 'Dentist' }, params: { referralId: 'ref-1' }, body: { status: 'Completed' }, headers: {} },
      completedRes
    );
    assert.strictEqual(completedRes.statusCode, 200);
    assert.strictEqual(refState.status, 'Completed');
    assert.strictEqual(sentNotifs.length, 2);

    // Terminal Completed -> Contacted rejected
    const postCompleteRes = createMockRes();
    await referralController.updateReferralStatus(
      { user: { id: 'doc-u1', role: 'Dentist' }, params: { referralId: 'ref-1' }, body: { status: 'Contacted' }, headers: {} },
      postCompleteRes
    );
    assert.strictEqual(postCompleteRes.statusCode, 409);
    assert.strictEqual(postCompleteRes.body.code, 'REFERRAL_ALREADY_FINALIZED');

    // checkDuplicate ignores Completed referral so repeat referral succeeds
    supabaseAdmin.from = () => ({
      select: () => ({
        or: () => ({
          limit: async () => ({
            data: [{ ...refState, status: 'Completed' }],
            error: null,
          }),
        }),
      }),
    });
    const dupAfterComplete = await originals.refCheckDup('pat-referrer', '9876543210', 'doc-1');
    assert.strictEqual(dupAfterComplete, null, 'Completed referral should not block repeat referral');

    supabaseAdmin.from = () => ({
      select: () => ({
        or: () => ({
          limit: async () => ({
            data: [{ ...refState, status: 'Contacted' }],
            error: null,
          }),
        }),
      }),
    });
    const dupWhileActive = await originals.refCheckDup('pat-referrer', '9876543210', 'doc-1');
    assert.ok(dupWhileActive, 'Active Contacted referral must still block duplicates');
  });

  // 3. Patient Directory Deletion Safety (Clinical record preservation)
  await test('3. deletePatientAccount soft-deactivates patients with clinical history while preserving medical records', async () => {
    let userRow = { id: 'pat-1', name: 'Asha', role: 'Patient', status: 'ACTIVE', is_deleted: false };
    const auditLogs = [];

    Schemas.User.findById = async (id) => (id === 'pat-1' ? { ...userRow } : null);
    Schemas.User.findByIdAndUpdate = async (id, patch) => {
      if (id === 'pat-1') userRow = { ...userRow, ...patch };
      return { ...userRow };
    };
    Schemas.Appointment.find = async () => [{ id: 'appt-1', patient_id: 'pat-1' }];
    Schemas.PatientProblemRequest.find = async () => [];
    Schemas.MedicalRecord.find = async () => [{ id: 'rec-1', patient_id: 'pat-1', diagnosis: 'Root Canal' }];
    Schemas.Referral.find = async () => [];
    Schemas.PatientAssignmentHistory.getHistory = async () => [];
    if (Schemas.AuditLog) {
      Schemas.AuditLog.create = async (entry) => {
        auditLogs.push(entry);
        return entry;
      };
    }

    // Permanent delete must be rejected when clinical records exist
    const blockedPermRes = createMockRes();
    await authController.deletePatientAccount(
      { user: { id: 'admin-1', role: 'ADMIN' }, params: { id: 'pat-1' }, query: { permanent: 'true' } },
      blockedPermRes
    );
    assert.strictEqual(blockedPermRes.statusCode, 409);
    assert.strictEqual(blockedPermRes.body.code, 'PATIENT_HAS_CLINICAL_RECORDS');

    // Default delete safely soft-deactivates while preserving medical records & appointments
    const safeRes = createMockRes();
    await authController.deletePatientAccount(
      { user: { id: 'admin-1', role: 'ADMIN' }, params: { id: 'pat-1' }, query: {} },
      safeRes
    );
    assert.strictEqual(safeRes.statusCode, 200);
    assert.strictEqual(safeRes.body.softDeleted, true);
    assert.strictEqual(safeRes.body.deactivated, true);
    assert.strictEqual(safeRes.body.preservedClinicalRecords, 2);
    assert.strictEqual(userRow.status, 'DEACTIVATED');
    assert.strictEqual(userRow.is_deleted, true);
    assert.strictEqual(auditLogs.length, 1);
  });

  // 4. Doctor Account Status (Activate/Deactivate/Suspend) without Verification Bypass
  await test('4. updateDoctorAccountStatus suspends/reactivates doctor cleanly while preserving verification_status and blocking public search & assignments', async () => {
    let docRow = {
      id: 'doc-1',
      user_id: 'doc-u1',
      name: 'Dr. Kavya',
      verification_status: 'PENDING_VERIFICATION',
      availability_status: 'Available',
      is_available: true,
    };
    let docUser = {
      id: 'doc-u1',
      name: 'Dr. Kavya',
      role: 'Doctor',
      status: 'ACTIVE',
      refresh_tokens: ['rt-1'],
    };

    Schemas.Dentist.findById = async (id) => (id === 'doc-1' ? { ...docRow, users: { ...docUser } } : null);
    Schemas.Dentist.findOne = async () => null;
    Schemas.Dentist.findByIdAndUpdate = async (id, patch) => {
      if (id === 'doc-1') docRow = { ...docRow, ...patch };
      return { ...docRow };
    };
    Schemas.User.findById = async (id) => (id === 'doc-u1' ? { ...docUser } : null);
    Schemas.User.findByIdAndUpdate = async (id, patch) => {
      if (id === 'doc-u1') docUser = { ...docUser, ...patch };
      return { ...docUser };
    };
    Schemas.Notification.create = async () => ({});
    if (Schemas.AuditLog) Schemas.AuditLog.create = async () => ({});

    const suspRes = createMockRes();
    await clinicController.updateDoctorAccountStatus(
      {
        user: { id: 'admin-1', role: 'ADMIN' },
        params: { id: 'doc-1' },
        body: { status: 'SUSPENDED', reason: 'Temporary leave audit' },
      },
      suspRes
    );
    assert.strictEqual(suspRes.statusCode, 200);
    assert.strictEqual(suspRes.body.accountStatus, 'SUSPENDED');
    assert.strictEqual(suspRes.body.verificationStatus, 'PENDING_VERIFICATION');
    assert.strictEqual(docUser.status, 'SUSPENDED');
    assert.deepStrictEqual(docUser.refresh_tokens, []);
    assert.strictEqual(docRow.verification_status, 'PENDING_VERIFICATION');

    const reactRes = createMockRes();
    await clinicController.updateDoctorAccountStatus(
      {
        user: { id: 'admin-1', role: 'ADMIN' },
        params: { id: 'doc-1' },
        body: { status: 'ACTIVE' },
      },
      reactRes
    );
    assert.strictEqual(reactRes.statusCode, 200);
    assert.strictEqual(reactRes.body.accountStatus, 'ACTIVE');
    assert.strictEqual(docRow.verification_status, 'PENDING_VERIFICATION');
  });

  // 5. Appointment Completion Linkage (Explicit request_id + No Accidental Closure of Unrelated Requests)
  await test('5. completeConsultation closes explicitly linked patient_problem_request without closing unrelated requests or other doctors referrals', async () => {
    const reqLinked = 'req-linked-1';
    const reqUnrelated = 'req-unrelated-2';
    const prStore = {
      [reqLinked]: {
        id: reqLinked,
        patient_id: 'pat-1',
        suggested_dentist_id: 'doc-1',
        status: 'DENTIST_ACCEPTED',
        district: 'Hyderabad',
      },
      [reqUnrelated]: {
        id: reqUnrelated,
        patient_id: 'pat-1',
        suggested_dentist_id: 'doc-other',
        status: 'DENTIST_ASSIGNED',
        district: 'Hyderabad',
      },
    };
    let suggRows = [
      { id: 'sug-1', request_id: reqLinked, status: 'ACCEPTED' },
      { id: 'sug-other', request_id: reqUnrelated, status: 'SUGGESTED' },
    ];
    let referrals = [
      { id: 'ref-doc1', referred_patient_id: 'pat-1', assigned_doctor_id: 'doc-1', status: 'Accepted' },
      { id: 'ref-doc2', referred_patient_id: 'pat-1', assigned_doctor_id: 'doc-other', status: 'Accepted' },
    ];

    Schemas.Appointment.findById = async (id) => (id === 'appt-100'
      ? {
          id: 'appt-100',
          patient_id: 'pat-1',
          dentist_id: 'doc-1',
          clinic_id: 'clinic-1',
          request_id: reqLinked,
          status: 'CONFIRMED',
          date: '2026-12-15T00:00:00.000Z',
          appointment_date: '2026-12-15',
          time_slot: '10:00 AM',
          treatment: 'Scaling',
        }
      : null);
    Schemas.Appointment.findByIdAndUpdate = async () => ({});
    Schemas.Appointment.find = async () => [];
    Schemas.Dentist.findById = async () => ({ id: 'doc-1', user_id: 'doc-u1', name: 'Dr. Linked' });
    Schemas.Dentist.findOne = async () => null;
    Schemas.User.findById = async () => ({ id: 'pat-1', name: 'Patient One', role: 'Patient' });
    Schemas.MedicalRecord.create = async (row) => ({ id: 'med-1', ...row });
    Schemas.AppointmentStatusHistory.logTransition = async () => ({});
    Schemas.Notification.create = async () => ({});
    Schemas.PatientAssignmentHistory.recordAssignment = async () => ({ id: 'hist-comp' });
    Schemas.PatientProblemRequest.findById = async (id) => (prStore[id] ? { ...prStore[id] } : null);
    Schemas.PatientProblemRequest.findByIdAndUpdate = async (id, patch) => {
      if (prStore[id]) prStore[id] = { ...prStore[id], ...patch };
      return prStore[id];
    };
    Schemas.DentistSuggestion.find = async ({ request_id }) => suggRows.filter((s) => s.request_id === request_id);
    Schemas.DentistSuggestion.findByIdAndUpdate = async (id, patch) => {
      const idx = suggRows.findIndex((s) => s.id === id);
      if (idx !== -1) suggRows[idx] = { ...suggRows[idx], ...patch };
      return suggRows[idx];
    };
    supabaseAdmin.from = (table) => {
      if (table === 'referrals') {
        return {
          select: () => ({
            or: async () => ({ data: referrals, error: null }),
          }),
          update: (patch) => ({
            eq: (_col, val) => ({
              select: () => ({
                single: async () => {
                  const idx = referrals.findIndex((r) => r.id === val);
                  if (idx !== -1) {
                    referrals[idx] = { ...referrals[idx], ...patch };
                    return { data: referrals[idx], error: null };
                  }
                  return { data: null, error: null };
                },
              }),
            }),
          }),
        };
      }
      return {
        update: () => ({ eq: async () => ({ data: null, error: null }) }),
        select: () => ({ eq: async () => ({ data: [], error: null }) }),
      };
    };

    const completeRes = createMockRes();
    await appointmentController.completeConsultation(
      {
        user: { id: 'doc-u1', role: 'Dentist' },
        params: { id: 'appt-100' },
        body: { diagnosis: 'Healthy gums', treatmentNotes: 'Cleaning completed' },
      },
      completeRes
    );

    assert.strictEqual(completeRes.statusCode, 200);
    assert.strictEqual(completeRes.body.closedProblemRequestId, reqLinked);
    assert.strictEqual(prStore[reqLinked].status, 'COMPLETED');
    assert.strictEqual(prStore[reqUnrelated].status, 'DENTIST_ASSIGNED', 'Unrelated problem request must remain open');
    assert.strictEqual(suggRows.find((s) => s.id === 'sug-1').status, 'COMPLETED');
    assert.strictEqual(suggRows.find((s) => s.id === 'sug-other').status, 'SUGGESTED');
    assert.strictEqual(referrals.find((r) => r.id === 'ref-doc1').status, 'CONSULTATION_COMPLETED');
    assert.strictEqual(referrals.find((r) => r.id === 'ref-doc2').status, 'Accepted', 'Other doctor referral must not be modified');
  });

  // 6. Reports, Sub-Admin Calendar Referral Filter, District Clinics & CSV/XLSX/PDF Data Export
  await test('6. Specialty report counts APPROVED+VERIFIED doctors, Sub-Admin calendar uses referred_patient_id, and CSV/XLSX/PDF exports map columns accurately', async () => {
    const patHyd = { id: 'p-hyd', name: 'Hyd Patient', phone: '9000011111', role: 'Patient', district_id: 'd-hyd', district: 'Hyderabad', city: 'Hyderabad', state: 'Telangana' };
    const patMum = { id: 'p-mum', name: 'Mum Patient', phone: '9000022222', role: 'Patient', district_id: 'd-mum', district: 'Mumbai', city: 'Mumbai', state: 'Maharashtra' };
    const docOne = {
      id: 'd-1',
      user_id: 'u-d1',
      name: 'Dr. Approved',
      speciality: 'Endodontics',
      verification_status: 'APPROVED',
      availability_status: 'Available',
      city: 'Hyderabad',
      district_id: 'd-hyd',
      district: 'Hyderabad',
    };
    const docTwo = {
      id: 'd-2',
      user_id: 'u-d2',
      name: 'Dr. Verified',
      speciality: 'Endodontics',
      verification_status: 'VERIFIED',
      availability_status: 'Available',
      city: 'Hyderabad',
      district_id: 'd-hyd',
      district: 'Hyderabad',
    };
    const sampleRefs = [
      {
        id: 'ref-hyd',
        referred_patient_id: 'p-hyd',
        referred_patient_name: 'Hyd Patient',
        referred_patient_mobile: '9000011111',
        referrer_id: 'u-d1',
        referrer_name: 'Dr. Approved',
        referrer_role: 'Doctor',
        assigned_doctor_id: 'd-2',
        status: 'Accepted',
        created_at: '2026-12-10T10:00:00.000Z',
      },
      {
        id: 'ref-mum',
        referred_patient_id: 'p-mum',
        referred_patient_name: 'Mum Patient',
        referred_patient_mobile: '9000022222',
        referrer_id: 'u-d2',
        referrer_name: 'Dr. Verified',
        referrer_role: 'Doctor',
        assigned_doctor_id: 'd-1',
        status: 'Pending',
        created_at: '2026-12-10T11:00:00.000Z',
      },
    ];
    const samplePrs = [
      {
        id: 'pr-1',
        patient_id: 'p-hyd',
        problem_category: 'Root Canal',
        severity: 'Severe',
        specialty: 'Endodontics',
        suggested_dentist_id: 'd-1',
        status: 'DENTIST_ASSIGNED',
        created_at: '2026-12-10T12:00:00.000Z',
      },
    ];

    Schemas.MedicalSpecialty.find = async () => [{ id: 'sp-1', code: 'ENDO', name: 'Endodontics', department: 'Dental', is_active: true }];
    Schemas.Dentist.find = async () => [docOne, docTwo];
    Schemas.Appointment.find = async () => [];
    Schemas.Referral.find = async () => sampleRefs;
    Schemas.PatientProblemRequest.find = async () => samplePrs;
    Schemas.User.find = async () => [patHyd, patMum, { id: 'u-d1', name: 'Dr. Approved', role: 'Doctor' }, { id: 'u-d2', name: 'Dr. Verified', role: 'Doctor' }];
    Schemas.Clinic.find = async () => [{ id: 'c-1', clinic_name: 'Hyd Care', district_id: 'd-hyd', district: 'Hyderabad', city: 'Hyderabad', state: 'Telangana' }];
    Schemas.PatientAssignmentHistory.getHistory = async () => [];
    Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async () => [{ id: 'd-hyd', name: 'Hyderabad', state: 'Telangana' }];
    Schemas.SubAdminDistrict.getSubAdminsForDistrict = async () => ['sa-1'];
    Schemas.District.find = async () => [{ id: 'd-hyd', name: 'Hyderabad', state: 'Telangana', is_active: true }];
    supabaseAdmin.from = (table) => ({
      select: () => ({
        range: async () => {
          const tableMap = {
            users: [patHyd, patMum],
            dentists: [docOne, docTwo],
            clinics: [{ id: 'c-1', clinic_name: 'Hyd Care', district_id: 'd-hyd', city: 'Hyderabad', state: 'Telangana' }],
            appointments: [],
            referrals: sampleRefs,
            patient_problem_requests: samplePrs,
            patient_assignment_history: [],
            appointment_status_history: [],
            audit_logs: [],
          };
          return { data: tableMap[table] || [], error: null };
        },
      }),
    });

    // Specialty Report counts BOTH APPROVED and VERIFIED
    const specRes = createMockRes();
    await specialtyController.getSpecialtyAnalyticsReport({ user: { id: 'admin-1', role: 'ADMIN' } }, specRes);
    assert.strictEqual(specRes.statusCode, 200);
    assert.strictEqual(specRes.body.report[0].totalDoctors, 2);
    assert.strictEqual(specRes.body.report[0].verifiedDoctors, 2, 'Both APPROVED and VERIFIED doctors must be counted');

    // District report includes total_clinics
    const distRes = createMockRes();
    await assignmentController.getDistrictReports({ user: { id: 'admin-1', role: 'ADMIN' } }, distRes);
    assert.strictEqual(distRes.statusCode, 200);
    assert.strictEqual(distRes.body.reports[0].total_clinics, 1);

    // Sub-Admin Activity Calendar includes Hyderabad referral and excludes Mumbai referral
    const calRes = createMockRes();
    await adminActivityCalendarController.getMonthlyActivityCalendar(
      { user: { id: 'sa-1', role: 'Sub-Admin' }, query: { month: '2026-12', date: '2026-12-10' } },
      calRes
    );
    assert.strictEqual(calRes.statusCode, 200);
    const dayTen = calRes.body.days?.['2026-12-10'];
    assert.ok(dayTen, '2026-12-10 summary must exist');
    assert.strictEqual(dayTen.referralsCount, 1, 'Sub-Admin referral scoping must match referred_patient_id district');

    // Data Export: referrals CSV, XLSX, PDF and problem_requests CSV
    for (const fmt of ['csv', 'xlsx', 'pdf']) {
      const expRes = createMockRes();
      await adminDataExportController.downloadExportFile(
        { user: { id: 'admin-1', role: 'ADMIN', name: 'Main Admin' }, query: { category: 'referrals', format: fmt } },
        expRes
      );
      assert.strictEqual(expRes.statusCode, 200, `Export format ${fmt} must return 200`);
      const buf = Buffer.isBuffer(expRes.body) ? expRes.body : Buffer.from(expRes.body);
      if (fmt === 'csv') {
        const csvStr = buf.toString('utf8');
        assert.ok(csvStr.includes('Hyd Patient'), 'Referrals CSV must include referred_patient_name');
        assert.ok(csvStr.includes('9000011111'), 'Referrals CSV must include referred_patient_mobile');
        assert.ok(csvStr.includes('Dr. Approved'), 'Referrals CSV must include referrer_name');
      } else if (fmt === 'xlsx') {
        assert.strictEqual(buf.slice(0, 2).toString('utf8'), 'PK', 'XLSX buffer must have valid ZIP header');
      } else if (fmt === 'pdf') {
        assert.strictEqual(buf.slice(0, 5).toString('ascii'), '%PDF-', 'PDF buffer must have valid %PDF- header');
      }
    }

    const prCsvRes = createMockRes();
    await adminDataExportController.downloadExportFile(
      { user: { id: 'admin-1', role: 'ADMIN', name: 'Main Admin' }, query: { category: 'problem_requests', format: 'csv', doctorId: 'd-1' } },
      prCsvRes
    );
    assert.strictEqual(prCsvRes.statusCode, 200);
    assert.ok(Buffer.from(prCsvRes.body).toString('utf8').includes('Dr. Approved'), 'Problem requests export must match suggested_dentist_id');
  });

  console.log(`\nAdmin Dashboard Workflow Fixes Backend Suite Completed: ${passed}/6 passed.`);
}

run().catch((err) => {
  console.error('❌ admin_dashboard_workflow_fixes.test.js crashed:', err);
  process.exit(1);
});
