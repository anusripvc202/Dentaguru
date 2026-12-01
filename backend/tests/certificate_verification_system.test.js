const test = require('node:test');
const assert = require('node:assert/strict');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_certificate_verification_secret_001';

const { User, Dentist, Clinic, Notification, Appointment, Referral, ClinicDoctor } = require('../src/models/Schemas');
const authController = require('../src/controllers/authController');
const clinicController = require('../src/controllers/clinicController');
const verificationController = require('../src/controllers/verificationController');
const appointmentController = require('../src/controllers/appointmentController');
const { _localPrivateCertStore } = require('../src/utils/certificateVerificationHelper');

const SAMPLE_PDF_B64 = Buffer.from('%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF').toString('base64');
const SAMPLE_PNG_B64 = Buffer.from([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89
]).toString('base64');
const SPOOFED_TXT_B64 = Buffer.from('Not actually a PDF or image').toString('base64');

function createMockRes() {
    const headers = {};
    return {
        statusCode: 200,
        body: null,
        rawBuffer: null,
        headers,
        setHeader(k, v) {
            headers[k.toLowerCase()] = v;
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
            this.rawBuffer = payload;
            return this;
        },
    };
}

test('1-5. End-to-end Doctor & Clinic Certificate Verification, Approval Visibility, Security, Re-upload, and Legacy Account Safety', async () => {
    const db = {
        users: [
            { id: 'admin-1', name: 'Primary Admin', email: 'admin@gshealth.test', phone: '9000000000', role: 'Admin', status: 'ACTIVE', device_token: '{}' },
            { id: 'patient-1', name: 'Rohan Patient', email: 'rohan@gshealth.test', phone: '9888800001', role: 'Patient', status: 'ACTIVE', device_token: '{}' },
            { id: 'legacy-doc-user', name: 'Dr. Legacy Account', email: 'legacy@gshealth.test', phone: '9777700001', role: 'Dentist', status: 'ACTIVE', device_token: '{}' },
            { id: 'legacy-clinic-user', name: 'Legacy Care Clinic', email: 'legacyclinic@gshealth.test', phone: '9777700002', role: 'Clinic', status: 'ACTIVE', device_token: '{}' },
        ],
        dentists: [
            {
                id: 'legacy-doc-1',
                user_id: 'legacy-doc-user',
                name: 'Dr. Legacy Account',
                speciality: 'General Medicine',
                qualifications: 'MBBS',
                license_number: 'OLD-1001',
                phone: '9777700001',
                availability_status: 'Available',
                verification_status: 'VERIFIED', // Legacy record WITHOUT certificate or Admin reviewer -> must NOT auto-approve!
                users: { id: 'legacy-doc-user', name: 'Dr. Legacy Account', phone: '9777700001', device_token: '{}' },
            }
        ],
        clinics: [
            {
                id: 'legacy-clinic-1',
                user_id: 'legacy-clinic-user',
                clinic_name: 'Legacy Care Clinic',
                clinic_address: 'Old Town Road',
                location: 'Hyderabad',
                city: 'Hyderabad',
                state: 'Telangana',
                pincode: '500001',
                phone: '9777700002',
                verified: true, // Legacy clinic WITHOUT certificate or Admin reviewer -> must NOT auto-approve!
                status: 'ACTIVE',
                users: { id: 'legacy-clinic-user', name: 'Legacy Care Clinic', phone: '9777700002', device_token: '{}' },
            }
        ],
        notifications: [],
        appointments: [
            {
                id: 'appt-legacy-1',
                patient_id: 'patient-1',
                dentist_id: 'legacy-doc-1',
                clinic_id: 'legacy-clinic-1',
                date: '2026-12-12T00:00:00.000Z',
                time_slot: '11:00 AM',
                status: 'CONFIRMED',
                treatment: 'Follow-up Checkup',
                patient: { id: 'patient-1', name: 'Rohan Patient', phone: '9888800001' },
                dentist: { id: 'legacy-doc-1', user_id: 'legacy-doc-user', name: 'Dr. Legacy Account', speciality: 'General Medicine' },
                clinic: { id: 'legacy-clinic-1', clinic_name: 'Legacy Care Clinic', location: 'Hyderabad' },
            }
        ],
    };

    // Patch models & supabaseAdmin update calls cleanly in memory
    const { supabaseAdmin } = require('../src/config/supabase');
    const originals = {
        userFind: User.find,
        userFindOne: User.findOne,
        userFindByMobile: User.findByMobile,
        userFindById: User.findById,
        userCreate: User.create,
        userUpdate: User.findByIdAndUpdate,
        dentistFind: Dentist.find,
        dentistFindOne: Dentist.findOne,
        dentistFindById: Dentist.findById,
        dentistCreate: Dentist.create,
        clinicFind: Clinic.find,
        clinicFindOne: Clinic.findOne,
        clinicFindById: Clinic.findById,
        clinicCreate: Clinic.create,
        clinicUpdate: Clinic.findByIdAndUpdate,
        notifCreate: Notification.create,
        apptFind: Appointment.find,
        refFind: Referral.find,
        clinicDocAssoc: ClinicDoctor.associate,
        clinicDocIds: ClinicDoctor.getDoctorIdsForClinic,
        sbFrom: supabaseAdmin.from,
    };

    const syncUserJoin = (row) => {
        if (!row) return row;
        const u = db.users.find((x) => x.id === row.user_id);
        return { ...row, users: u || row.users || {} };
    };

    User.find = async (q = {}) => {
        if (q?.role) return db.users.filter((u) => String(u.role).toLowerCase() === String(q.role).toLowerCase());
        return [...db.users];
    };
    User.findOne = async (q = {}) => db.users.find((u) => Object.entries(q).every(([k, v]) => String(u[k] ?? '').toLowerCase() === String(v ?? '').toLowerCase())) || null;
    User.findByMobile = async (ph) => db.users.find((u) => String(u.phone || '').endsWith(String(ph || '').slice(-10))) || null;
    User.findById = async (id) => db.users.find((u) => u.id === id) || null;
    User.create = async (data) => {
        const created = { id: `user-${db.users.length + 1}`, ...data, status: 'ACTIVE', device_token: data.device_token || '{}' };
        db.users.push(created);
        return created;
    };
    User.findByIdAndUpdate = async (id, patch) => {
        const idx = db.users.findIndex((u) => u.id === id);
        if (idx >= 0) db.users[idx] = { ...db.users[idx], ...patch };
        return db.users[idx] || null;
    };

    Dentist.find = async () => db.dentists.map(syncUserJoin);
    Dentist.findOne = async (q = {}) => {
        const found = db.dentists.find((d) => Object.entries(q).every(([k, v]) => String(d[k] ?? '') === String(v ?? '')));
        return found ? syncUserJoin(found) : null;
    };
    Dentist.findById = async (id) => {
        const found = db.dentists.find((d) => d.id === id || d.user_id === id);
        return found ? syncUserJoin(found) : null;
    };
    Dentist.create = async (data) => {
        const created = { id: `doc-new-${db.dentists.length + 1}`, created_at: new Date().toISOString(), ...data };
        db.dentists.push(created);
        return syncUserJoin(created);
    };

    Clinic.find = async () => db.clinics.map(syncUserJoin);
    Clinic.findOne = async (q = {}) => {
        const found = db.clinics.find((c) => Object.entries(q).every(([k, v]) => String(c[k] ?? '').toLowerCase() === String(v ?? '').toLowerCase()));
        return found ? syncUserJoin(found) : null;
    };
    Clinic.findById = async (id) => {
        const found = db.clinics.find((c) => c.id === id || c.user_id === id);
        return found ? syncUserJoin(found) : null;
    };
    Clinic.create = async (data) => {
        const created = { id: `clinic-new-${db.clinics.length + 1}`, created_at: new Date().toISOString(), status: 'ACTIVE', ...data };
        db.clinics.push(created);
        return syncUserJoin(created);
    };
    Clinic.findByIdAndUpdate = async (id, patch) => {
        const idx = db.clinics.findIndex((c) => c.id === id);
        if (idx >= 0) db.clinics[idx] = { ...db.clinics[idx], ...patch };
        return db.clinics[idx] ? syncUserJoin(db.clinics[idx]) : null;
    };

    Notification.create = async (n) => {
        db.notifications.push(n);
        return n;
    };
    Appointment.find = async () => [...db.appointments];
    Referral.find = async () => [];
    ClinicDoctor.associate = async () => ({ success: true });
    ClinicDoctor.getDoctorIdsForClinic = async () => [];

    supabaseAdmin.from = (table) => ({
        select() {
            const filters = [];
            return {
                eq(col, val) { filters.push([col, val]); return this; },
                order() { return this; },
                async maybeSingle() {
                    const list = db[table] || [];
                    const found = list.find((r) => filters.every(([c, v]) => String(r[c] ?? '') === String(v ?? ''))) || null;
                    return { data: found, error: null };
                },
                then(resolve) {
                    const list = db[table] || [];
                    const matched = list.filter((r) => filters.every(([c, v]) => String(r[c] ?? '') === String(v ?? '')));
                    resolve({ data: matched, error: null });
                },
            };
        },
        update(patch) {
            return {
                async eq(col, val) {
                    const list = db[table] || [];
                    for (let i = 0; i < list.length; i++) {
                        if (String(list[i][col] ?? '') === String(val ?? '')) {
                            list[i] = { ...list[i], ...patch };
                        }
                    }
                    return { data: null, error: null };
                }
            };
        },
        async insert(rows) {
            if (!db[table]) db[table] = [];
            db[table].push(...rows);
            return { data: rows, error: null };
        },
    });

    try {
        // ── A0. Doctor registration rejects missing pincode ──
        const missingPinRes = createMockRes();
        await authController.register({
            body: {
                name: 'Dr. Kavya Rao',
                email: 'kavya@gshealth.test',
                phone: '9111100001',
                role: 'Dentist',
                specialty: 'Orthodontics',
                qualification: 'MDS Orthodontics',
                city: 'Hyderabad',
                languages: ['English'],
                certificateFileBase64: SAMPLE_PDF_B64,
                certificateFileName: 'dci_registration.pdf',
                certificateMimeType: 'application/pdf',
            }
        }, missingPinRes);
        assert.equal(missingPinRes.statusCode, 400);
        assert.match(missingPinRes.body.message, /6-digit pincode/i);

        // ── A. Doctor registration rejects missing or spoofed certificate ──
        const missingDocCertRes = createMockRes();
        await authController.register({
            body: {
                name: 'Dr. Kavya Rao',
                email: 'kavya@gshealth.test',
                phone: '9111100001',
                role: 'Dentist',
                specialty: 'Orthodontics',
                qualification: 'MDS Orthodontics',
                city: 'Hyderabad',
                pincode: '500034',
                languages: ['English'],
                licenseNumber: 'DCI-2026-881',
            }
        }, missingDocCertRes);
        assert.equal(missingDocCertRes.statusCode, 400);
        assert.equal(missingDocCertRes.body.code, 'CERTIFICATE_REQUIRED', `Got: ${JSON.stringify(missingDocCertRes.body)}`);

        const spoofedDocCertRes = createMockRes();
        await authController.register({
            body: {
                name: 'Dr. Kavya Rao',
                email: 'kavya@gshealth.test',
                phone: '9111100001',
                role: 'Dentist',
                specialty: 'Orthodontics',
                qualification: 'MDS Orthodontics',
                city: 'Hyderabad',
                pincode: '500034',
                languages: ['English'],
                certificateFileBase64: SPOOFED_TXT_B64,
                certificateFileName: 'fake.pdf',
                certificateMimeType: 'application/pdf',
            }
        }, spoofedDocCertRes);
        assert.equal(spoofedDocCertRes.statusCode, 400);
        assert.equal(spoofedDocCertRes.body.code, 'INVALID_CERTIFICATE_FILE', `Got: ${JSON.stringify(spoofedDocCertRes.body)}`);

        // ── B. Doctor registration WITH valid PDF certificate succeeds as PENDING_VERIFICATION ──
        const docRegRes = createMockRes();
        await authController.register({
            body: {
                name: 'Dr. Kavya Rao',
                email: 'kavya@gshealth.test',
                phone: '9111100001',
                role: 'Dentist',
                specialty: 'Orthodontics',
                qualification: 'MDS Orthodontics',
                licenseNumber: 'DCI-2026-881',
                city: 'Hyderabad',
                pincode: '500034',
                languages: ['English'],
                certificateFileBase64: SAMPLE_PDF_B64,
                certificateFileName: 'dci_registration.pdf',
                certificateMimeType: 'application/pdf',
            }
        }, docRegRes);
        assert.equal(docRegRes.statusCode, 201);
        assert.equal(docRegRes.body.user.verificationStatus, 'PENDING_VERIFICATION');
        assert.equal(docRegRes.body.user.hasCertificate, true);
        const newDoctorId = docRegRes.body.user.dentistId;
        const newDoctorUserId = docRegRes.body.user.id;
        assert.ok(newDoctorId);

        // ── C. Clinic registration rejects missing DM&HO certificate; succeeds WITH PNG certificate as PENDING_VERIFICATION ──
        const missingClinicCertRes = createMockRes();
        await authController.register({
            body: {
                name: 'Lotus Dental Hospital',
                clinicName: 'Lotus Dental Hospital',
                clinicAddress: 'Jubilee Hills Road 36',
                city: 'Hyderabad',
                state: 'Telangana',
                pincode: '500033',
                latitude: 17.4326,
                longitude: 78.4071,
                phone: '9222200001',
                role: 'Clinic',
            }
        }, missingClinicCertRes);
        assert.equal(missingClinicCertRes.statusCode, 400);
        assert.equal(missingClinicCertRes.body.code, 'CERTIFICATE_REQUIRED');

        const clinicRegRes = createMockRes();
        await authController.register({
            body: {
                name: 'Lotus Dental Hospital',
                clinicName: 'Lotus Dental Hospital',
                clinicAddress: 'Jubilee Hills Road 36',
                city: 'Hyderabad',
                state: 'Telangana',
                pincode: '500033',
                latitude: 17.4326,
                longitude: 78.4071,
                phone: '9222200001',
                role: 'Clinic',
                certificateFileBase64: SAMPLE_PNG_B64,
                certificateFileName: 'dmho_cert.png',
                certificateMimeType: 'image/png',
            }
        }, clinicRegRes);
        assert.equal(clinicRegRes.statusCode, 201);
        assert.equal(clinicRegRes.body.user.verificationStatus, 'PENDING_VERIFICATION');
        assert.equal(clinicRegRes.body.user.verified, false);
        const newClinicId = clinicRegRes.body.user.clinicId;
        const newClinicUserId = clinicRegRes.body.user.id;
        assert.ok(newClinicId);

        // ── D. Approval-Based Visibility: Pending AND unverified Legacy accounts are HIDDEN from Patient & Public APIs ──
        const patDocsRes = createMockRes();
        await clinicController.getAllDentists({ query: {}, user: { id: 'patient-1', role: 'Patient' } }, patDocsRes);
        assert.equal(patDocsRes.statusCode, 200);
        assert.equal(patDocsRes.body.dentists.length, 0, 'Pending & unverified legacy doctors MUST NOT appear in patient listings');

        const patClinicsRes = createMockRes();
        await clinicController.getClinics({ query: {}, user: { id: 'patient-1', role: 'Patient' } }, patClinicsRes);
        assert.equal(patClinicsRes.statusCode, 200);
        assert.equal(patClinicsRes.body.clinics.length, 0, 'Pending & unverified legacy clinics MUST NOT appear in patient listings');

        const patRefSearchRes = createMockRes();
        await clinicController.searchDoctorsAndClinicsForReferral({ query: { q: 'Kavya' }, user: { id: 'patient-1', role: 'Patient' } }, patRefSearchRes);
        assert.equal(patRefSearchRes.body.doctors.length, 0);
        assert.equal(patRefSearchRes.body.clinics.length, 0);

        // Direct API access cannot bypass approval!
        const directDocRes = createMockRes();
        await clinicController.getDoctorById({ params: { id: newDoctorId }, user: { id: 'patient-1', role: 'Patient' } }, directDocRes);
        assert.equal(directDocRes.statusCode, 403);
        assert.equal(directDocRes.body.code, 'DOCTOR_NOT_APPROVED');

        const directClinicDocsRes = createMockRes();
        await clinicController.getClinicDentists({ params: { clinicId: newClinicId }, query: {}, user: { id: 'patient-1', role: 'Patient' } }, directClinicDocsRes);
        assert.equal(directClinicDocsRes.statusCode, 403);
        assert.equal(directClinicDocsRes.body.code, 'CLINIC_NOT_APPROVED');

        // Self-approval tampering via profile update is blocked (403)
        const tamperDocRes = createMockRes();
        await clinicController.updateDoctorProfile(
            { params: { id: newDoctorId }, body: { verificationStatus: 'APPROVED' }, user: { id: newDoctorUserId, role: 'Dentist' } },
            tamperDocRes
        );
        assert.equal(tamperDocRes.statusCode, 403);
        assert.equal(tamperDocRes.body.code, 'VERIFICATION_STATUS_FORBIDDEN');

        const tamperClinicRes = createMockRes();
        await clinicController.updateClinicDepartments(
            { params: { id: newClinicId }, body: { verified: true }, user: { id: newClinicUserId, role: 'Clinic' } },
            tamperClinicRes
        );
        assert.equal(tamperClinicRes.statusCode, 403);
        assert.equal(tamperClinicRes.body.code, 'VERIFICATION_STATUS_FORBIDDEN');

        // ── E. Non-Admin CANNOT view certificates or approve/reject ──
        const nonAdminViewCertRes = createMockRes();
        await verificationController.viewOrDownloadCertificate(
            { params: { entityType: 'doctor', id: newDoctorId }, query: {}, user: { id: 'patient-1', role: 'Patient' } },
            nonAdminViewCertRes
        );
        assert.equal(nonAdminViewCertRes.statusCode, 403);

        const nonAdminApproveRes = createMockRes();
        await verificationController.verifyDentist(
            { params: { id: newDoctorId }, body: { status: 'APPROVED' }, user: { id: newDoctorUserId, role: 'Dentist' } },
            nonAdminApproveRes
        );
        assert.equal(nonAdminApproveRes.statusCode, 403);

        // ── F. Admin Verification Queue identifies BOTH new submissions AND legacy unverified accounts without certificates ──
        const adminDocsQueueRes = createMockRes();
        await verificationController.getDentistsForVerification({ query: {}, user: { id: 'admin-1', role: 'Admin' } }, adminDocsQueueRes);
        assert.equal(adminDocsQueueRes.statusCode, 200);
        assert.equal(adminDocsQueueRes.body.doctors.length, 2);
        const legacyDocItem = adminDocsQueueRes.body.doctors.find((d) => d.id === 'legacy-doc-1');
        assert.equal(legacyDocItem.isLegacyUnverified, true);
        assert.equal(legacyDocItem.hasCertificate, false);
        assert.equal(legacyDocItem.verificationStatus, 'PENDING_VERIFICATION');

        // Admin securely views & downloads private certificate (no public URL!)
        const adminViewCertRes = createMockRes();
        await verificationController.viewOrDownloadCertificate(
            { params: { entityType: 'doctor', id: newDoctorId }, query: { download: '1' }, user: { id: 'admin-1', role: 'Admin' } },
            adminViewCertRes
        );
        assert.equal(adminViewCertRes.statusCode, 200);
        assert.equal(adminViewCertRes.headers['content-type'], 'application/pdf');
        assert.ok(adminViewCertRes.headers['cache-control'].includes('private'));
        assert.ok(Buffer.isBuffer(adminViewCertRes.rawBuffer));

        // ── G. Admin Rejection requires reason; keeps doctor hidden; Re-upload transitions to RESUBMITTED (NOT auto-approved!) ──
        const rejectNoReasonRes = createMockRes();
        await verificationController.verifyDentist(
            { params: { id: newDoctorId }, body: { status: 'REJECTED' }, user: { id: 'admin-1', role: 'Admin' } },
            rejectNoReasonRes
        );
        assert.equal(rejectNoReasonRes.statusCode, 400);
        assert.equal(rejectNoReasonRes.body.code, 'REJECTION_REASON_REQUIRED');

        const rejectDocRes = createMockRes();
        await verificationController.verifyDentist(
            { params: { id: newDoctorId }, body: { status: 'REJECTED', rejectionReason: 'Council seal is cropped' }, user: { id: 'admin-1', role: 'Admin', name: 'Primary Admin' } },
            rejectDocRes
        );
        assert.equal(rejectDocRes.statusCode, 200);
        assert.equal(rejectDocRes.body.doctor.verificationStatus, 'REJECTED');
        assert.equal(rejectDocRes.body.doctor.rejectionReason, 'Council seal is cropped');

        // Doctor checks own status & sees rejection reason
        const myStatusRes = createMockRes();
        await verificationController.getMyVerificationStatus({ user: { id: newDoctorUserId, role: 'Dentist' } }, myStatusRes);
        assert.equal(myStatusRes.statusCode, 200);
        assert.equal(myStatusRes.body.verification.verificationStatus, 'REJECTED');
        assert.equal(myStatusRes.body.verification.rejectionReason, 'Council seal is cropped');

        // Doctor re-uploads corrected certificate -> RESUBMITTED (NEVER auto-approved!)
        const reuploadRes = createMockRes();
        const uploadHandler = verificationController.uploadDoctorCertificate[1];
        await uploadHandler(
            {
                params: { id: newDoctorId },
                user: { id: newDoctorUserId, role: 'Dentist', name: 'Dr. Kavya Rao' },
                body: {
                    certificateFileBase64: SAMPLE_PNG_B64,
                    certificateFileName: 'dci_corrected.png',
                    certificateMimeType: 'image/png',
                }
            },
            reuploadRes
        );
        assert.equal(reuploadRes.statusCode, 200);
        assert.equal(reuploadRes.body.verification.verificationStatus, 'RESUBMITTED');

        // Still hidden until Admin approves!
        const stillHiddenDocsRes = createMockRes();
        await clinicController.getAllDentists({ query: {}, user: { id: 'patient-1', role: 'Patient' } }, stillHiddenDocsRes);
        assert.equal(stillHiddenDocsRes.body.dentists.length, 0);

        // ── H. Admin approves Doctor independently -> Doctor visible, Clinic STILL hidden until approved independently! ──
        const approveDocRes = createMockRes();
        await verificationController.verifyDentist(
            { params: { id: newDoctorId }, body: { status: 'APPROVED' }, user: { id: 'admin-1', role: 'Admin', name: 'Primary Admin' } },
            approveDocRes
        );
        assert.equal(approveDocRes.statusCode, 200);
        assert.equal(approveDocRes.body.doctor.verificationStatus, 'APPROVED');

        const visibleDocsRes = createMockRes();
        await clinicController.getAllDentists({ query: {}, user: { id: 'patient-1', role: 'Patient' } }, visibleDocsRes);
        assert.equal(visibleDocsRes.body.dentists.length, 1);
        assert.equal(visibleDocsRes.body.dentists[0].id, newDoctorId);

        const stillHiddenClinicsRes = createMockRes();
        await clinicController.getClinics({ query: {}, user: { id: 'patient-1', role: 'Patient' } }, stillHiddenClinicsRes);
        assert.equal(stillHiddenClinicsRes.body.clinics.length, 0, 'Clinic verification must remain independent of doctor verification');

        // Now Admin approves Clinic -> Clinic becomes visible!
        const approveClinicRes = createMockRes();
        await verificationController.verifyClinic(
            { params: { id: newClinicId }, body: { status: 'APPROVED' }, user: { id: 'admin-1', role: 'Admin', name: 'Primary Admin' } },
            approveClinicRes
        );
        assert.equal(approveClinicRes.statusCode, 200);
        assert.equal(approveClinicRes.body.clinic.verificationStatus, 'APPROVED');

        const visibleClinicsRes = createMockRes();
        await clinicController.getClinics({ query: {}, user: { id: 'patient-1', role: 'Patient' } }, visibleClinicsRes);
        assert.equal(visibleClinicsRes.body.clinics.length, 1);
        assert.equal(visibleClinicsRes.body.clinics[0].id, newClinicId);

        // Audit history recorded full lifecycle
        const auditRes = createMockRes();
        await verificationController.getVerificationAuditHistory(
            { params: { entityType: 'doctor', id: newDoctorId }, user: { id: 'admin-1', role: 'Admin' } },
            auditRes
        );
        assert.equal(auditRes.statusCode, 200);
        const actions = auditRes.body.auditHistory.map((e) => e.action);
        assert.ok(actions.includes('SUBMITTED'));
        assert.ok(actions.includes('REJECTED'));
        assert.ok(actions.includes('RESUBMITTED'));
        assert.ok(actions.includes('APPROVED'));

        // Notifications were emitted for submit, reject, resubmit, and approve
        const notifTypes = db.notifications.map((n) => n.type);
        assert.ok(notifTypes.includes('verification_submitted'));
        assert.ok(notifTypes.includes('verification_rejected'));
        assert.ok(notifTypes.includes('verification_approved'));

        // ── I. Existing appointments for legacy accounts remain 100% preserved! ──
        const legacyApptRes = createMockRes();
        await appointmentController.getAppointments({ query: {}, user: { id: 'patient-1', role: 'Patient' } }, legacyApptRes);
        assert.equal(legacyApptRes.statusCode, 200);
        assert.equal(legacyApptRes.body.appointments.length, 1);
        assert.equal(legacyApptRes.body.appointments[0].id, 'appt-legacy-1');
    } finally {
        _localPrivateCertStore.clear();
        User.find = originals.userFind;
        User.findOne = originals.userFindOne;
        User.findByMobile = originals.userFindByMobile;
        User.findById = originals.userFindById;
        User.create = originals.userCreate;
        User.findByIdAndUpdate = originals.userUpdate;
        Dentist.find = originals.dentistFind;
        Dentist.findOne = originals.dentistFindOne;
        Dentist.findById = originals.dentistFindById;
        Dentist.create = originals.dentistCreate;
        Clinic.find = originals.clinicFind;
        Clinic.findOne = originals.clinicFindOne;
        Clinic.findById = originals.clinicFindById;
        Clinic.create = originals.clinicCreate;
        Clinic.findByIdAndUpdate = originals.clinicUpdate;
        Notification.create = originals.notifCreate;
        Appointment.find = originals.apptFind;
        Referral.find = originals.refFind;
        ClinicDoctor.associate = originals.clinicDocAssoc;
        ClinicDoctor.getDoctorIdsForClinic = originals.clinicDocIds;
        supabaseAdmin.from = originals.sbFrom;
    }
});
