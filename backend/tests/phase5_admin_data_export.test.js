const test = require('node:test');
const assert = require('node:assert/strict');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-phase5';

const Schemas = require('../src/models/Schemas');
const adminDataExport = require('../src/controllers/adminDataExportController');

function mockRes() {
  const res = {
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
    getHeader(k) {
      return this.headers[String(k).toLowerCase()];
    },
  };
  return res;
}

test('Phase 5 Admin Data Export: accurate status, patient/doctor/clinic enrichment, medical_records visits & assignment_audit', async () => {
  const orig = {
    userFind: Schemas.User.find,
    userFindById: Schemas.User.findById,
    dentistFind: Schemas.Dentist.find,
    clinicFind: Schemas.Clinic.find,
    apptFind: Schemas.Appointment.find,
    refFind: Schemas.Referral.find,
    prFind: Schemas.PatientProblemRequest.find,
    histFind: Schemas.PatientAssignmentHistory.find,
    histGet: Schemas.PatientAssignmentHistory.getHistory,
    medFind: Schemas.MedicalRecord.find,
    subPerms: Schemas.SubAdminPermission.getPermissionsForUser,
    subDists: Schemas.SubAdminDistrict.getDistrictsForSubAdmin,
  };

  const users = [
    { id: 'adm-1', name: 'Main Admin', role: 'Admin', status: 'ACTIVE', created_at: '2026-12-01T00:00:00Z' },
    { id: 'pat-active', name: 'Aarav', phone: '9000000101', email: 'aarav@t.in', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', district: 'Hyderabad', created_at: '2026-12-10T05:00:00Z' },
    { id: 'pat-inactive', name: 'Inactive Pat', phone: '9000000102', email: 'inact@t.in', role: 'Patient', status: 'INACTIVE', city: 'Warangal', district: 'Warangal', created_at: '2026-12-10T06:00:00Z' },
    { id: 'pat-deleted', name: 'Deleted Pat', phone: '9000000103', role: 'Patient', status: 'DELETED', is_deleted: true, created_at: '2026-12-10T07:00:00Z' },
    { id: 'usr-doc-linked', name: 'Dr. Kavya', phone: '9999900001', email: 'kavya@t.in', role: 'Doctor', status: 'ACTIVE', created_at: '2026-12-02T00:00:00Z' },
    { id: 'usr-doc-unlinked', name: 'Dr. Unlinked', phone: '9999900002', email: 'unlinked@t.in', role: 'Doctor', status: 'ACTIVE', city: 'Vizag', created_at: '2026-12-03T00:00:00Z' },
    { id: 'usr-clinic-own', name: 'Owner Name', phone: '9888812345', email: 'owner@clinic.in', role: 'Clinic', status: 'ACTIVE', city: 'Hyderabad', district: 'Hyderabad', created_at: '2026-12-02T00:00:00Z' },
    { id: 'usr-dcoord', name: 'Dist Coord', phone: '9777700001', email: 'dc@t.in', role: 'district_coordinator', status: 'ACTIVE', created_at: '2026-12-04T00:00:00Z' },
  ];

  const dentists = [
    {
      id: 'dent-1',
      user_id: 'usr-doc-linked',
      name: 'Dr. Kavya',
      speciality: 'Endodontics',
      qualifications: 'MDS',
      experience_years: 8,
      clinic_id: 'cln-1',
      clinic_name: 'Smile Care Clinic',
      clinic_phone: '',
      verification_status: 'APPROVED',
      availability_status: 'Available',
      status: 'ACTIVE',
      created_at: '2026-12-02T00:00:00Z',
    },
    {
      id: 'dent-del',
      user_id: 'usr-doc-del',
      name: 'Dr. Removed',
      status: 'DELETED',
      is_deleted: true,
      created_at: '2026-12-02T00:00:00Z',
    },
  ];

  const clinics = [
    {
      id: 'cln-1',
      user_id: 'usr-clinic-own',
      clinic_name: 'Smile Care Clinic',
      city: '',
      district: '',
      phone: '',
      email: '',
      verification_status: 'APPROVED',
      status: 'ACTIVE',
      created_at: '2026-12-02T00:00:00Z',
    },
  ];

  const appts = [
    {
      id: 'appt-comp',
      patient_id: 'pat-active',
      dentist_id: 'dent-1',
      clinic_id: 'cln-1',
      date: '2026-12-11',
      time_slot: '10:00 AM',
      status: 'COMPLETED',
      actual_start_at: '2026-12-11T04:30:00Z',
      actual_end_at: '2026-12-11T05:00:00Z',
      created_at: '2026-12-11T04:00:00Z',
    },
  ];

  const medRecords = [
    {
      id: 'mr-linked',
      patient_id: 'pat-active',
      dentist_id: 'dent-1',
      appointment_id: 'appt-comp',
      diagnosis: 'Root Canal',
      created_at: '2026-12-11T05:05:00Z',
    },
    {
      id: 'mr-standalone',
      patient_id: 'pat-active',
      dentist_id: 'dent-1',
      appointment_id: null,
      diagnosis: 'Direct Rx Visit',
      created_at: '2026-12-12T06:00:00Z',
    },
  ];

  const hist = [
    {
      id: 'asgn-1',
      patient_id: 'pat-active',
      doctor_id: 'usr-doc-unlinked',
      district_name: 'Hyderabad',
      assignment_source: 'ADMIN_ASSIGNED',
      assigned_by_name: 'Main Admin',
      assignment_reason: 'Initial',
      status: 'REASSIGNED',
      created_at: '2026-12-10T09:00:00Z',
    },
    {
      id: 'asgn-2',
      patient_id: 'pat-active',
      doctor_id: 'dent-1',
      district_name: 'Hyderabad',
      previous_assignment_id: 'asgn-1',
      assignment_source: 'ADMIN_REASSIGNED',
      assigned_by_name: 'Main Admin',
      assignment_reason: 'Specialist match',
      status: 'DENTIST_ACCEPTED',
      created_at: '2026-12-10T10:00:00Z',
    },
  ];

  try {
    Schemas.User.find = async () => users;
    Schemas.User.findById = async (id) => users.find((u) => u.id === id) || null;
    Schemas.Dentist.find = async () => dentists;
    Schemas.Clinic.find = async () => clinics;
    Schemas.Appointment.find = async () => appts;
    Schemas.Referral.find = async () => [];
    Schemas.PatientProblemRequest.find = async () => [];
    Schemas.PatientAssignmentHistory.find = async () => hist;
    Schemas.PatientAssignmentHistory.getHistory = async () => hist;
    Schemas.MedicalRecord.find = async () => medRecords;
    Schemas.SubAdminPermission.getPermissionsForUser = async () => ['VIEW_PROBLEMS'];
    Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async () => [{ name: 'Hyderabad' }];

    // Reload controller cached defaultMedicalRecordFind check? adminDataExportController imports MedicalRecord once,
    // wait: MedicalRecord.find is a property on Schemas.MedicalRecord, wait: adminDataExportController destructured MedicalRecord object,
    // so MedicalRecord.find !== defaultMedicalRecordFind holds when Schemas.MedicalRecord.find is replaced!

    const authUser = { id: 'adm-1', role: 'Admin', status: 'ACTIVE', name: 'Main Admin' };

    // 1. Patients: 'ACTIVE' must NOT match 'INACTIVE'; 'Completed' matches trackingStatus; 'DELETED' excluded
    {
      const rActive = mockRes();
      await adminDataExport.getExportPreview({ user: authUser, query: { category: 'patients', status: 'ACTIVE' } }, rActive);
      assert.equal(rActive.statusCode, 200);
      assert.equal(rActive.body.totalRecords, 1, 'ACTIVE must match only pat-active (never pat-inactive or pat-deleted)');

      const rCompleted = mockRes();
      await adminDataExport.getExportPreview({ user: authUser, query: { category: 'patients', status: 'Completed' } }, rCompleted);
      assert.equal(rCompleted.body.totalRecords, 1, 'Completed patient tracking status should match');

      const rInactive = mockRes();
      await adminDataExport.getExportPreview({ user: authUser, query: { category: 'patients', status: 'INACTIVE' } }, rInactive);
      assert.equal(rInactive.body.totalRecords, 1);
    }

    // 2. Doctors: unlinked Doctor user included without duplicating dent-1, deleted dent-del excluded, clinic owner phone resolved
    {
      const rCsv = mockRes();
      await adminDataExport.downloadExportFile({ user: authUser, query: { category: 'doctors', format: 'csv' } }, rCsv);
      assert.equal(rCsv.statusCode, 200);
      assert.equal(rCsv.getHeader('x-export-record-count'), '2');
      const csv = rCsv.body.toString('utf8');
      assert(csv.includes('Dr. Kavya'));
      assert(csv.includes('Dr. Unlinked'));
      assert(!csv.includes('Dr. Removed'));
      assert(csv.includes('9888812345'), 'Doctor export must resolve clinic owner contact when clinic_phone is empty');
    }

    // 3. Clinics: joins owner phone/email/city/district when blank
    {
      const rCsv = mockRes();
      await adminDataExport.downloadExportFile({ user: authUser, query: { category: 'clinics', format: 'csv' } }, rCsv);
      assert.equal(rCsv.statusCode, 200);
      assert.equal(rCsv.getHeader('x-export-record-count'), '1');
      const csv = rCsv.body.toString('utf8');
      assert(csv.includes('owner@clinic.in'));
      assert(csv.includes('9888812345'));
      assert(csv.includes('Hyderabad'));
    }

    // 4. Consultations/Visits: includes completed appointment AND standalone medical_record (deduplicates mr-linked)
    {
      const rPrev = mockRes();
      await adminDataExport.getExportPreview({ user: authUser, query: { category: 'consultations_visits' } }, rPrev);
      assert.equal(rPrev.statusCode, 200);
      assert.equal(rPrev.body.totalRecords, 2, 'Must include 1 completed appointment + 1 standalone medical_record without duplicating appt-linked record');
    }

    // 5. Sub-Admins: includes district_coordinator
    {
      const rPrev = mockRes();
      await adminDataExport.getExportPreview({ user: authUser, query: { category: 'sub_admins' } }, rPrev);
      assert.equal(rPrev.statusCode, 200);
      assert.equal(rPrev.body.totalRecords, 1);
    }

    // 6. Assignments & Audit category: CSV + XLSX parity + Previous Doctor resolved
    {
      const rCsv = mockRes();
      await adminDataExport.downloadExportFile({ user: authUser, query: { category: 'assignment_audit', format: 'csv' } }, rCsv);
      assert.equal(rCsv.statusCode, 200);
      assert.equal(rCsv.getHeader('x-export-record-count'), '2');
      const csv = rCsv.body.toString('utf8');
      assert(csv.includes('Previous Doctor,Assigned Doctor'));
      assert(csv.includes('Dr. Unlinked,Dr. Kavya'));
      assert(csv.includes('Specialist match'));

      const rXlsx = mockRes();
      await adminDataExport.downloadExportFile({ user: authUser, query: { category: 'assignment_audit', format: 'xlsx' } }, rXlsx);
      assert.equal(rXlsx.statusCode, 200);
      assert.equal(rXlsx.getHeader('x-export-record-count'), '2');
    }
  } finally {
    Schemas.User.find = orig.userFind;
    Schemas.User.findById = orig.userFindById;
    Schemas.Dentist.find = orig.dentistFind;
    Schemas.Clinic.find = orig.clinicFind;
    Schemas.Appointment.find = orig.apptFind;
    Schemas.Referral.find = orig.refFind;
    Schemas.PatientProblemRequest.find = orig.prFind;
    Schemas.PatientAssignmentHistory.find = orig.histFind;
    Schemas.PatientAssignmentHistory.getHistory = orig.histGet;
    Schemas.MedicalRecord.find = orig.medFind;
    Schemas.SubAdminPermission.getPermissionsForUser = orig.subPerms;
    Schemas.SubAdminDistrict.getDistrictsForSubAdmin = orig.subDists;
  }
});
