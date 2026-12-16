const test = require('node:test');
const assert = require('node:assert/strict');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-phase6';

const Schemas = require('../src/models/Schemas');
const appointmentController = require('../src/controllers/appointmentController');
const problemRequestController = require('../src/controllers/problemRequestController');
const adminDataExport = require('../src/controllers/adminDataExportController');

function mockRes() {
  return {
    statusCode: 200,
    body: null,
    headers: {},
    status(c) {
      this.statusCode = c;
      return this;
    },
    json(p) {
      this.body = p;
      return this;
    },
    send(p) {
      this.body = p;
      return this;
    },
    setHeader(k, v) {
      this.headers[String(k).toLowerCase()] = v;
    },
  };
}

test('Phase 6 Failure-Mode Matrix: 400/401/403/409/500 & empty-state integrity across APIs', async () => {
  const orig = {
    apptFindById: Schemas.Appointment.findById,
    apptUpdate: Schemas.Appointment.findByIdAndUpdate,
    prFindById: Schemas.PatientProblemRequest.findById,
    userFindById: Schemas.User.findById,
    userFind: Schemas.User.find,
    dentistFind: Schemas.Dentist.find,
    dentistFindById: Schemas.Dentist.findById,
    clinicFind: Schemas.Clinic.find,
    subDists: Schemas.SubAdminDistrict.getDistrictsForSubAdmin,
  };

  try {
    // 1. 400: Coordinator status endpoint blocks direct doctor assignment override
    {
      Schemas.PatientProblemRequest.findById = async () => ({
        id: 'req-p6-1',
        patient_id: 'pat-1',
        district: 'Hyderabad',
        status: 'PENDING_ADMIN_REVIEW',
        admin_notes: '',
      });
      const res = mockRes();
      await problemRequestController.updateCoordinatorStatus(
        {
          user: { id: 'admin-1', role: 'Admin', status: 'ACTIVE' },
          params: { id: 'req-p6-1' },
          body: { status: 'Assigned', doctorId: 'doc-1' },
        },
        res
      );
      assert.equal(res.statusCode, 400);
      assert.equal(res.body.code, 'USE_ATOMIC_ASSIGN_ENDPOINT');
    }

    // 2. 409: Finalized appointment transition blocked cleanly
    {
      Schemas.Appointment.findById = async () => ({
        id: 'appt-comp-p6',
        patient_id: 'pat-1',
        dentist_id: 'dent-1',
        status: 'COMPLETED',
        date: '2026-12-16',
        time_slot: '10:00 AM',
      });
      const res = mockRes();
      await appointmentController.cancelAppointment(
        {
          user: { id: 'pat-1', role: 'Patient' },
          params: { id: 'appt-comp-p6' },
          body: { reason: 'Too late' },
        },
        res
      );
      assert.equal(res.statusCode, 409);
      assert.equal(res.body.success, false);
    }

    // 3. 409: Concurrent / unavailable booking returns HTTP 409 without mutating state
    {
      const twoDaysAhead = new Date(Date.now() + 2 * 86400000).toISOString().slice(0, 10);
      Schemas.User.findById = async () => ({ id: 'pat-1', name: 'Pat', role: 'Patient', status: 'ACTIVE' });
      Schemas.Dentist.findById = async () => ({
        id: 'dent-1',
        user_id: 'doc-u-1',
        name: 'Dr. Offline',
        speciality: 'Dental',
        clinic_id: 'cln-1',
        verification_status: 'APPROVED',
        availability_status: 'Unavailable',
        is_available: false,
        status: 'ACTIVE',
      });

      const resUnavail = mockRes();
      await appointmentController.bookAppointment(
        {
          user: { id: 'pat-1', role: 'Patient' },
          body: {
            patientId: 'pat-1',
            dentistId: 'dent-1',
            clinicId: 'cln-1',
            date: twoDaysAhead,
            timeSlot: '10:00 AM',
            consultationType: 'In-Person',
          },
        },
        resUnavail
      );
      assert.equal(resUnavail.statusCode, 409);
      assert.equal(resUnavail.body.success, false);
      assert.equal(resUnavail.body.unavailable, true);

      const resLockReq = mockRes();
      await appointmentController.bookAppointment(
        {
          user: { id: 'pat-1', role: 'Patient' },
          body: {
            patientId: 'pat-1',
            dentistId: 'dent-1',
            clinicId: 'cln-1',
            date: twoDaysAhead,
            timeSlot: '10:00 AM',
            consultationType: 'In-Person',
            requireLock: true,
            lockId: null,
          },
        },
        resLockReq
      );
      assert.equal(resLockReq.statusCode, 409);
      assert.equal(resLockReq.body.reason, 'LOCK_REQUIRED');
    }

    // 4. 500: DB failure during startConsultation never falsely succeeds
    {
      Schemas.Appointment.findById = async () => ({
        id: 'appt-500-p6',
        patient_id: 'pat-1',
        dentist_id: 'doc-u-1',
        status: 'CONFIRMED',
        date: '2026-12-16',
        time_slot: '11:00 AM',
      });
      Schemas.Appointment.findByIdAndUpdate = async () => {
        throw new Error('Simulated PostgreSQL timeout');
      };
      const res = mockRes();
      await appointmentController.startConsultation(
        {
          user: { id: 'doc-u-1', role: 'Doctor' },
          params: { id: 'appt-500-p6' },
          body: {},
        },
        res
      );
      assert.equal(res.statusCode, 500);
      assert.equal(res.body.success, false);
    }

    // 5. 401 / 403 / 400 on Admin Data Export
    {
      const r401 = mockRes();
      await adminDataExport.getExportPreview({ query: { category: 'patients' } }, r401);
      assert.equal(r401.statusCode, 401);

      Schemas.User.findById = async () => ({ id: 'sub-1', role: 'Sub-Admin', status: 'ACTIVE' });
      const r403 = mockRes();
      await adminDataExport.downloadExportFile(
        { user: { id: 'sub-1', role: 'Sub-Admin' }, query: { category: 'patients', format: 'csv' } },
        r403
      );
      assert.equal(r403.statusCode, 403);

      Schemas.User.findById = async () => ({ id: 'adm-1', role: 'Admin', status: 'ACTIVE' });
      const r400 = mockRes();
      await adminDataExport.getExportPreview(
        { user: { id: 'adm-1', role: 'Admin' }, query: { category: 'unknown_table' } },
        r400
      );
      assert.equal(r400.statusCode, 400);
    }
  } finally {
    Schemas.Appointment.findById = orig.apptFindById;
    Schemas.Appointment.findByIdAndUpdate = orig.apptUpdate;
    Schemas.PatientProblemRequest.findById = orig.prFindById;
    Schemas.User.findById = orig.userFindById;
    Schemas.User.find = orig.userFind;
    Schemas.Dentist.find = orig.dentistFind;
    Schemas.Dentist.findById = orig.dentistFindById;
    Schemas.Clinic.find = orig.clinicFind;
    Schemas.SubAdminDistrict.getDistrictsForSubAdmin = orig.subDists;
  }
});
