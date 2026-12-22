'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://example.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret';
process.env.REFRESH_SECRET = process.env.REFRESH_SECRET || 'test-refresh-secret';

const Schemas = require('../src/models/Schemas');
const recordController = require('../src/controllers/recordController');
const authController = require('../src/controllers/authController');
const clinicController = require('../src/controllers/clinicController');
const { computeAdminDashboardMetrics } = require('../src/controllers/adminDashboardMetricsController');
const supabaseStorageService = require('../src/services/supabaseStorageService');

function makeRes() {
    const out = { statusCode: 200, body: null };
    return {
        status(code) {
            out.statusCode = code;
            return this;
        },
        json(payload) {
            out.body = payload;
            return this;
        },
        set() {
            return this;
        },
        get result() {
            return out;
        },
    };
}

test('H-14/H-15: mapUserRoleToChatRole maps clinic_manager -> CLINIC and main_admin -> ADMIN', () => {
    assert.equal(Schemas.mapUserRoleToChatRole('clinic_manager'), 'CLINIC');
    assert.equal(Schemas.mapUserRoleToChatRole('CLINIC_MANAGER'), 'CLINIC');
    assert.equal(Schemas.mapUserRoleToChatRole('clinic-manager'), 'CLINIC');
    assert.equal(Schemas.mapUserRoleToChatRole('main_admin'), 'ADMIN');
    assert.equal(Schemas.mapUserRoleToChatRole('coordinator'), 'SUB_ADMIN');
});

test('H-15: computeAdminDashboardMetrics strictly district-scopes doctors, clinics & assignments for Sub-Admins', () => {
    const hydDistrict = { id: 'dist-hyd', name: 'Hyderabad', state: 'Telangana' };
    const wglDistrict = { id: 'dist-wgl', name: 'Warangal', state: 'Telangana' };

    const users = [
        { id: 'pat-1', role: 'Patient', status: 'ACTIVE', district_id: 'dist-hyd', district: 'Hyderabad', city: 'Hyderabad', state: 'Telangana', pincode: '500001' },
        { id: 'pat-2', role: 'Patient', status: 'ACTIVE', district_id: 'dist-wgl', district: 'Warangal', city: 'Warangal', state: 'Telangana', pincode: '506001' },
        { id: 'doc-u1', role: 'Doctor', status: 'ACTIVE', district_id: 'dist-hyd', district: 'Hyderabad', city: 'Hyderabad' },
        { id: 'doc-u2', role: 'Doctor', status: 'ACTIVE', district_id: 'dist-wgl', district: 'Warangal', city: 'Warangal' },
        { id: 'cli-u1', role: 'Clinic', status: 'ACTIVE', district_id: 'dist-hyd', district: 'Hyderabad', city: 'Hyderabad' },
        { id: 'cli-u2', role: 'Clinic', status: 'ACTIVE', district_id: 'dist-wgl', district: 'Warangal', city: 'Warangal' },
    ];
    const clinics = [
        { id: 'cli-1', user_id: 'cli-u1', clinic_name: 'Hyd Clinic', district_id: 'dist-hyd', district: 'Hyderabad', city: 'Hyderabad', verification_status: 'APPROVED' },
        { id: 'cli-2', user_id: 'cli-u2', clinic_name: 'Wgl Clinic', district_id: 'dist-wgl', district: 'Warangal', city: 'Warangal', verification_status: 'APPROVED' },
    ];
    const dentists = [
        { id: 'doc-1', user_id: 'doc-u1', clinic_id: 'cli-1', district_id: 'dist-hyd', district: 'Hyderabad', city: 'Hyderabad', verification_status: 'APPROVED', status: 'ACTIVE' },
        { id: 'doc-2', user_id: 'doc-u2', clinic_id: 'cli-2', district_id: 'dist-wgl', district: 'Warangal', city: 'Warangal', verification_status: 'APPROVED', status: 'ACTIVE' },
    ];
    const assignments = [
        { id: 'asg-1', patient_id: 'pat-1', doctor_id: 'doc-1', district_id: 'dist-hyd', district_name: 'Hyderabad' },
        { id: 'asg-2', patient_id: 'pat-2', doctor_id: 'doc-2', district_id: 'dist-wgl', district_name: 'Warangal' },
    ];

    const subMetrics = computeAdminDashboardMetrics({
        users,
        dentists,
        clinics,
        districts: [hydDistrict, wglDistrict],
        assignments,
        isSubAdmin: true,
        assignedDistricts: [hydDistrict],
    });
    assert.equal(subMetrics.patients, 1);
    assert.equal(subMetrics.doctors, 1);
    assert.equal(subMetrics.clinics, 1);
    assert.equal(subMetrics.assignments, 1);
    assert.equal(subMetrics.districts, 1);
    assert.equal(subMetrics.activeCoordinators, null);

    const mainMetrics = computeAdminDashboardMetrics({
        users,
        dentists,
        clinics,
        districts: [hydDistrict, wglDistrict],
        assignments,
        isSubAdmin: false,
        assignedDistricts: [],
    });
    assert.equal(mainMetrics.patients, 2);
    assert.equal(mainMetrics.doctors, 2);
    assert.equal(mainMetrics.clinics, 2);
    assert.equal(mainMetrics.assignments, 2);
});

test('C-3: Doctor A can attach a file to a Doctor-to-Doctor referral (unregistered patient) & both Doctor A and Doctor B can view it, while Doctor C gets 403', async () => {
    const docAUserId = '11111111-1111-4111-8111-111111111111';
    const docADentistId = '11111111-2222-4111-8111-111111111111';
    const docBUserId = '22222222-1111-4222-8222-222222222222';
    const docBDentistId = '22222222-2222-4222-8222-222222222222';
    const docCUserId = '33333333-1111-4333-8333-333333333333';
    const refId = '44444444-1111-4444-8444-444444444444';
    const recId = '55555555-1111-4555-8555-555555555555';

    const origReferralFindById = Schemas.Referral.findById;
    const origUserFindById = Schemas.User.findById;
    const origDentistFindById = Schemas.Dentist.findById;
    const origMedicalRecordCreate = Schemas.MedicalRecord.create;
    const origMedicalRecordFind = Schemas.MedicalRecord.find;
    const origMedicalRecordFindById = Schemas.MedicalRecord.findById;
    const origGetSignedUrlWithFallback = supabaseStorageService.getSignedUrlWithFallback;
    const origResolveUserUuid = Schemas.resolveUserUuid;
    const origResolveDentistIds = Schemas.resolveDentistIds;

    let savedRecord = null;
    try {
        Schemas.Referral.findById = async (id) => (id === refId ? {
            id: refId,
            referrer_patient_id: docAUserId,
            referrer_id: docAUserId,
            referred_patient_id: null,
            doctor_id: docBDentistId,
            assigned_doctor_id: docBDentistId,
            clinic_id: null,
        } : null);
        Schemas.User.findById = async (id) => ({ id, name: id === docAUserId ? 'Dr. A' : 'Dr. B' });
        Schemas.Dentist.findById = async (id) => {
            if (id === docBDentistId || id === docBUserId) {
                return { id: docBDentistId, user_id: docBUserId, speciality: 'Cardiology', users: { name: 'Dr. B', email: 'drb@example.com' } };
            }
            if (id === docADentistId || id === docAUserId) {
                return { id: docADentistId, user_id: docAUserId, speciality: 'General', users: { name: 'Dr. A', email: 'dra@example.com' } };
            }
            return null;
        };
        Schemas.MedicalRecord.create = async (payload) => {
            savedRecord = {
                id: recId,
                patient_id: payload.patient_id,
                dentist_id: payload.dentist_id,
                diagnosis: payload.diagnosis,
                notes: payload.notes,
                xray_urls: payload.xray_urls || [],
                lab_report_urls: payload.lab_report_urls || [],
                created_at: new Date().toISOString(),
            };
            return savedRecord;
        };
        Schemas.MedicalRecord.find = async () => (savedRecord ? [savedRecord] : []);
        Schemas.MedicalRecord.findById = async (id) => (id === recId ? savedRecord : null);
        supabaseStorageService.getSignedUrlWithFallback = async (key) => ({
            success: true,
            signedUrl: `https://signed.example.com/${encodeURIComponent(key)}`,
            bucket: 'medical-records-phi',
        });

        // 1. Doctor A uploads referral attachment (empty patientId for unregistered referred patient)
        const createRes = makeRes();
        await recordController.createRecord(
            {
                user: { id: docAUserId, role: 'Doctor', name: 'Dr. A', email: 'dra@example.com' },
                body: {
                    patientId: '',
                    patientName: 'Unregistered Referred Patient',
                    doctorId: docBDentistId,
                    referralId: refId,
                    title: 'Referral Document: scan.pdf',
                    category: 'Dental Report',
                    fileName: 'scan.pdf',
                    fileType: 'pdf',
                    mimeType: 'application/pdf',
                    fileSize: 12345,
                    storageKey: 'documents/1700000_scan.pdf',
                    storageBucket: 'medical-records-phi',
                },
            },
            createRes
        );

        assert.equal(createRes.result.statusCode, 201, `Expected 201, got ${createRes.result.statusCode}: ${JSON.stringify(createRes.result.body)}`);
        assert.equal(createRes.result.body.success, true);
        assert.ok(savedRecord, 'Record should be created');
        const notes = JSON.parse(savedRecord.notes);
        const sharedDoctorIds = (notes.sharedWith || []).map((s) => s.doctorId);
        assert.ok(sharedDoctorIds.includes(docBDentistId), 'Destination Doctor B must be in sharedWith');
        assert.ok(
            sharedDoctorIds.includes(docADentistId) || sharedDoctorIds.includes(docAUserId),
            'Referring Doctor A must be in sharedWith'
        );

        // 2. Doctor A can list referral attachments
        const attResA = makeRes();
        await recordController.getReferralAttachments(
            { params: { referralId: refId }, user: { id: docAUserId, role: 'Doctor' } },
            attResA
        );
        assert.equal(attResA.result.statusCode, 200);
        assert.equal(attResA.result.body.count, 1);

        // 3. Doctor B can list referral attachments & get signed URL
        const attResB = makeRes();
        await recordController.getReferralAttachments(
            { params: { referralId: refId }, user: { id: docBUserId, role: 'Doctor' } },
            attResB
        );
        assert.equal(attResB.result.statusCode, 200);
        assert.equal(attResB.result.body.count, 1);

        const accessResB = makeRes();
        await recordController.getRecordFileAccess(
            { params: { id: recId }, user: { id: docBUserId, role: 'Doctor' } },
            accessResB
        );
        assert.equal(accessResB.result.statusCode, 200);
        assert.equal(accessResB.result.body.authorized, true);
        assert.ok(accessResB.result.body.signedUrl);

        // 4. Unrelated Doctor C is rejected with 403
        const attResC = makeRes();
        await recordController.getReferralAttachments(
            { params: { referralId: refId }, user: { id: docCUserId, role: 'Doctor' } },
            attResC
        );
        assert.equal(attResC.result.statusCode, 403);

        const accessResC = makeRes();
        await recordController.getRecordFileAccess(
            { params: { id: recId }, user: { id: docCUserId, role: 'Doctor' } },
            accessResC
        );
        assert.equal(accessResC.result.statusCode, 403);
    } finally {
        Schemas.Referral.findById = origReferralFindById;
        Schemas.User.findById = origUserFindById;
        Schemas.Dentist.findById = origDentistFindById;
        Schemas.MedicalRecord.create = origMedicalRecordCreate;
        Schemas.MedicalRecord.find = origMedicalRecordFind;
        Schemas.MedicalRecord.findById = origMedicalRecordFindById;
        supabaseStorageService.getSignedUrlWithFallback = origGetSignedUrlWithFallback;
        Schemas.resolveUserUuid = origResolveUserUuid;
        Schemas.resolveDentistIds = origResolveDentistIds;
    }
});

test('H-4 + M-2: authController.updatePatientProfile removes profilePhoto cleanly and updates profileCompleted', async () => {
    const patientId = '66666666-1111-4666-8666-666666666666';
    const origFindById = Schemas.User.findById;
    const origFindByIdAndUpdate = Schemas.User.findByIdAndUpdate;
    const origDeleteFile = supabaseStorageService.deleteFile;

    let capturedUpdate = null;
    let deletedStoragePath = null;

    try {
        Schemas.User.findById = async () => ({
            id: patientId,
            role: 'Patient',
            name: 'Asha Reddy',
            email: 'asha@example.com',
            phone: '9876543210',
            age: '31',
            gender: 'Female',
            pincode: '500032',
            city: 'Hyderabad',
            state: 'Telangana',
            address: 'Gachibowli',
            blood_group: 'B+',
            languages: ['English'],
            biometric_token: `https://wskeaqayzyyuvuupeiis.supabase.co/storage/v1/object/public/dentaguru-storage/avatars/${patientId}/old.jpg`,
            device_token: JSON.stringify({
                profilePhoto: `https://wskeaqayzyyuvuupeiis.supabase.co/storage/v1/object/public/dentaguru-storage/avatars/${patientId}/old.jpg`,
                age: '31',
                gender: 'Female',
                pincode: '500032',
            }),
        });
        Schemas.User.findByIdAndUpdate = async (id, patch) => {
            capturedUpdate = patch;
            return {
                id,
                role: 'Patient',
                name: patch.name || 'Asha Reddy',
                email: patch.email || 'asha@example.com',
                phone: '9876543210',
                age: patch.age || '31',
                gender: patch.gender || 'Female',
                pincode: patch.pincode || '500032',
                city: patch.city || 'Hyderabad',
                state: patch.state || 'Telangana',
                address: patch.address || 'Gachibowli',
                blood_group: patch.blood_group || 'B+',
                languages: patch.languages || ['English'],
                biometric_token: patch.biometric_token,
                device_token: patch.device_token,
            };
        };
        supabaseStorageService.deleteFile = async (p) => {
            deletedStoragePath = p;
            return { success: true };
        };

        const res = makeRes();
        await authController.updatePatientProfile(
            {
                user: { id: patientId, role: 'Patient' },
                body: {
                    name: 'Asha Reddy',
                    removeProfilePhoto: true,
                    profilePhoto: '',
                    completeProfile: false,
                },
            },
            res
        );

        assert.equal(res.result.statusCode, 200);
        assert.equal(res.result.body.success, true);
        assert.equal(capturedUpdate.biometric_token, null);
        const savedMeta = JSON.parse(capturedUpdate.device_token);
        assert.equal(savedMeta.profilePhoto, undefined);
        assert.equal(typeof savedMeta.profileCompleted, 'boolean');
        assert.equal(deletedStoragePath, `avatars/${patientId}/old.jpg`);
    } finally {
        Schemas.User.findById = origFindById;
        Schemas.User.findByIdAndUpdate = origFindByIdAndUpdate;
        supabaseStorageService.deleteFile = origDeleteFile;
    }
});

test('Regression: authenticated GET /doctors (clinicController.getAllDentists) returns 200 without ReferenceError', async () => {
    const origDentistFind = Schemas.Dentist.find;
    const origUserFind = Schemas.User.find;
    const origClinicFind = Schemas.Clinic.find;
    try {
        Schemas.Dentist.find = async () => [{
            id: 'doc-1',
            user_id: 'doc-u1',
            speciality: 'Dentistry',
            verification_status: 'APPROVED',
            verified: true,
            status: 'ACTIVE',
            availability_status: 'Available',
            users: { id: 'doc-u1', name: 'Dr. Kavya', role: 'Doctor', status: 'ACTIVE' },
        }];
        Schemas.User.find = async () => [{ id: 'doc-u1', name: 'Dr. Kavya', role: 'Doctor', status: 'ACTIVE' }];
        Schemas.Clinic.find = async () => [];

        const res = makeRes();
        await clinicController.getAllDentists(
            { query: {}, user: { id: 'pat-1', role: 'Patient' } },
            res
        );
        assert.equal(res.result.statusCode, 200);
        assert.equal(res.result.body.success, true);
        assert.equal(res.result.body.dentists.length, 1);
    } finally {
        Schemas.Dentist.find = origDentistFind;
        Schemas.User.find = origUserFind;
        Schemas.Clinic.find = origClinicFind;
    }
});
