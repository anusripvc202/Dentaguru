const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_doctor_approval_persistence_secret_2026';

const app = require('../src/app');
const { User, Dentist, Clinic, Notification } = require('../src/models/Schemas');
const { supabaseAdmin } = require('../src/config/supabase');
const { _localPrivateCertStore } = require('../src/utils/certificateVerificationHelper');

const SAMPLE_PDF = Buffer.from(
    '%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n' +
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n' +
    '3 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n%%EOF'
);

// Simulates @supabase/postgrest-js PostgrestFilterBuilder: a PromiseLike (.then) WITHOUT .catch()
function makePostgrestThenable(resolver) {
    return {
        then(onFulfilled, onRejected) {
            return Promise.resolve().then(resolver).then(onFulfilled, onRejected);
        },
    };
}

function signToken(payload) {
    return jwt.sign(payload, process.env.JWT_SECRET, { expiresIn: '1h' });
}

function httpRequest(port, method, reqPath, { token, body } = {}) {
    return new Promise((resolve, reject) => {
        const payload = body !== undefined ? JSON.stringify(body) : null;
        const headers = { 'Content-Type': 'application/json' };
        if (token) headers.Authorization = `Bearer ${token}`;
        if (payload) headers['Content-Length'] = Buffer.byteLength(payload);
        const req = http.request({ hostname: '127.0.0.1', port, method, path: reqPath, headers }, (res) => {
            const chunks = [];
            res.on('data', (c) => chunks.push(c));
            res.on('end', () => {
                const raw = Buffer.concat(chunks).toString('utf8');
                let json = null;
                try { json = JSON.parse(raw); } catch (_) { }
                resolve({ status: res.statusCode, headers: res.headers, json, raw });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

// Pre-migration staging columns on public.dentists (no certificate_* columns yet)
const STAGING_DENTIST_COLUMNS = new Set([
    'id', 'user_id', 'clinic_id', 'speciality', 'license_number',
    'experience_years', 'qualifications', 'availability_status',
    'verification_status', 'rating', 'reviews_count', 'state', 'city',
    'pincode', 'latitude', 'longitude', 'created_at', 'updated_at',
    'specialty_id', 'department', 'sub_specialty', 'bio',
    'consultation_fee', 'languages', 'district_id', 'district',
]);

test('Tests A-F: Doctor approval persists on pre-migration PostgrestFilterBuilder (no .catch), survives restart/re-login, updates patient visibility, and rejects failed DB writes', async () => {
    const adminToken1 = signToken({ id: 'admin-1', role: 'Admin', name: 'GS HEALTH Admin', email: 'admin@gshealth.test' });
    const adminToken2 = signToken({ id: 'admin-1', role: 'Admin', name: 'GS HEALTH Admin', email: 'admin@gshealth.test', session: 'fresh-relogin' });
    const patientToken = signToken({ id: 'patient-1', role: 'Patient', name: 'Riya Patient', email: 'riya@gshealth.test' });

    const certApprovePath = 'private-verification/doctors/doc-approve-1/cert.pdf';
    const certRejectPath = 'private-verification/doctors/doc-reject-1/cert.pdf';
    const certPendingPath = 'private-verification/doctors/doc-pending-1/cert.pdf';

    for (const p of [certApprovePath, certRejectPath, certPendingPath]) {
        _localPrivateCertStore.set(p, {
            buffer: SAMPLE_PDF,
            mimeType: 'application/pdf',
            fileName: 'council_cert.pdf',
            bucket: 'local-private-certificates',
        });
    }

    const db = {
        users: [
            { id: 'admin-1', name: 'GS HEALTH Admin', email: 'admin@gshealth.test', role: 'Admin', status: 'ACTIVE', device_token: '{}' },
            { id: 'patient-1', name: 'Riya Patient', email: 'riya@gshealth.test', role: 'Patient', status: 'ACTIVE', device_token: '{}' },
            {
                id: 'u-doc-approve-1',
                name: 'Dr. Jai Test',
                email: 'jai.test@gshealth.test',
                phone: '+91 8985732911',
                role: 'Dentist',
                status: 'ACTIVE',
                device_token: JSON.stringify({
                    doctorContacts: {
                        personal_phone: '8985732911',
                        personal_phone_country_code: '+91',
                        clinic_phone: '8985732912',
                        clinic_phone_country_code: '+91',
                        use_same_contact_number: false,
                    },
                    doctorCertificateVerification: {
                        entityId: 'doc-approve-1',
                        verificationStatus: 'PENDING_VERIFICATION',
                        storagePath: certApprovePath,
                        storageBucket: 'local-private-certificates',
                        fileName: 'council_cert.pdf',
                        mimeType: 'application/pdf',
                        submittedAt: '2026-12-04T09:00:00.000Z',
                        auditHistory: [],
                    },
                }),
            },
            {
                id: 'u-doc-reject-1',
                name: 'Dr. Reject Test',
                email: 'reject.test@gshealth.test',
                phone: '+91 9000011111',
                role: 'Dentist',
                status: 'ACTIVE',
                device_token: JSON.stringify({
                    doctorCertificateVerification: {
                        entityId: 'doc-reject-1',
                        verificationStatus: 'PENDING_VERIFICATION',
                        storagePath: certRejectPath,
                        storageBucket: 'local-private-certificates',
                        fileName: 'council_cert.pdf',
                        mimeType: 'application/pdf',
                        submittedAt: '2026-12-04T09:01:00.000Z',
                        auditHistory: [],
                    },
                }),
            },
            {
                id: 'u-doc-pending-1',
                name: 'Dr. Pending Test',
                email: 'pending.test@gshealth.test',
                phone: '+91 9000022222',
                role: 'Dentist',
                status: 'ACTIVE',
                device_token: JSON.stringify({
                    doctorCertificateVerification: {
                        entityId: 'doc-pending-1',
                        verificationStatus: 'PENDING_VERIFICATION',
                        storagePath: certPendingPath,
                        storageBucket: 'local-private-certificates',
                        fileName: 'council_cert.pdf',
                        mimeType: 'application/pdf',
                        submittedAt: '2026-12-04T09:02:00.000Z',
                        auditHistory: [],
                    },
                }),
            },
        ],
        dentists: [
            {
                id: 'doc-approve-1',
                user_id: 'u-doc-approve-1',
                speciality: 'Cardiology',
                qualifications: 'MBBS, MD, DM (Cardiology)',
                license_number: 'MED-LIC-TEST-001',
                verification_status: 'PENDING_VERIFICATION',
                availability_status: 'Available',
                city: 'Hyderabad',
                state: 'Telangana',
                created_at: '2026-12-04T09:00:00.000Z',
                updated_at: '2026-12-04T09:00:00.000Z',
            },
            {
                id: 'doc-reject-1',
                user_id: 'u-doc-reject-1',
                speciality: 'Dental',
                qualifications: 'BDS',
                license_number: 'DEN-LIC-TEST-002',
                verification_status: 'PENDING_VERIFICATION',
                availability_status: 'Available',
                city: 'Hyderabad',
                state: 'Telangana',
                created_at: '2026-12-04T09:01:00.000Z',
                updated_at: '2026-12-04T09:01:00.000Z',
            },
            {
                id: 'doc-pending-1',
                user_id: 'u-doc-pending-1',
                speciality: 'Dermatology',
                qualifications: 'MBBS, MD',
                license_number: 'MED-LIC-TEST-003',
                verification_status: 'PENDING_VERIFICATION',
                availability_status: 'Available',
                city: 'Hyderabad',
                state: 'Telangana',
                created_at: '2026-12-04T09:02:00.000Z',
                updated_at: '2026-12-04T09:02:00.000Z',
            },
        ],
    };

    let forceDbUpdateFailure = false;

    const originals = {
        userFind: User.find,
        userFindById: User.findById,
        dentistFind: Dentist.find,
        dentistFindById: Dentist.findById,
        dentistFindOne: Dentist.findOne,
        clinicFind: Clinic.find,
        notifCreate: Notification.create,
        sbFrom: supabaseAdmin.from,
    };

    const withUser = (d) => {
        if (!d) return null;
        const u = db.users.find((x) => x.id === d.user_id) || {};
        return { ...d, users: { ...u } };
    };

    User.find = async () => db.users.map((u) => ({ ...u }));
    User.findById = async (id) => db.users.find((u) => u.id === id) || null;
    Dentist.find = async () => db.dentists.map(withUser);
    Dentist.findById = async (id) => withUser(db.dentists.find((d) => d.id === id));
    Dentist.findOne = async (q) => withUser(db.dentists.find((d) => (q.user_id ? d.user_id === q.user_id : false)));
    Clinic.find = async () => [];
    Notification.create = async (n) => ({ id: `notif-${Date.now()}`, ...n });

    // Strict staging-like Supabase Postgrest mock:
    // - Returns PromiseLike WITHOUT .catch()
    // - Rejects any unknown column (PGRST204) on dentists update, forcing minimalUpdate fallback!
    supabaseAdmin.from = (table) => ({
        select() {
            return {
                eq(col, val) {
                    return {
                        maybeSingle: () => makePostgrestThenable(() => {
                            const rows = table === 'users' ? db.users : (table === 'dentists' ? db.dentists : []);
                            const found = rows.find((r) => r[col] === val) || null;
                            return { data: found ? { ...found } : null, error: null };
                        }),
                    };
                },
            };
        },
        update(patch) {
            return {
                eq(col, val) {
                    return makePostgrestThenable(() => {
                        if (table === 'dentists') {
                            if (forceDbUpdateFailure) {
                                return { data: null, error: { code: '42501', message: 'RLS policy blocked update' } };
                            }
                            const unknownCols = Object.keys(patch).filter((k) => !STAGING_DENTIST_COLUMNS.has(k));
                            if (unknownCols.length > 0) {
                                return {
                                    data: null,
                                    error: {
                                        code: 'PGRST204',
                                        message: `Could not find the '${unknownCols[0]}' column of 'dentists' in the schema cache`,
                                    },
                                };
                            }
                            const idx = db.dentists.findIndex((r) => r[col] === val);
                            if (idx >= 0) {
                                db.dentists[idx] = { ...db.dentists[idx], ...patch };
                                return { data: [db.dentists[idx]], error: null };
                            }
                            return { data: [], error: null };
                        }
                        if (table === 'users') {
                            const idx = db.users.findIndex((r) => r[col] === val);
                            if (idx >= 0) {
                                db.users[idx] = { ...db.users[idx], ...patch };
                                return { data: [db.users[idx]], error: null };
                            }
                            return { data: [], error: null };
                        }
                        return { data: null, error: null };
                    });
                },
            };
        },
        insert() {
            return makePostgrestThenable(() => ({
                data: null,
                error: { code: 'PGRST205', message: 'Table verification_audit_logs not migrated yet' },
            }));
        },
    });

    const server = app.listen(0);
    await new Promise((r) => server.once('listening', r));
    const port = server.address().port;

    try {
        // ─── TEST A: Approve Pending Doctor ───
        const beforeList = await httpRequest(port, 'GET', '/api/v1/admin/dentists/verification', { token: adminToken1 });
        assert.equal(beforeList.status, 200);
        assert.equal(beforeList.json.summary.pending, 3);
        assert.equal(beforeList.json.summary.approved, 0);

        const approveRes = await httpRequest(port, 'PATCH', '/api/v1/admin/dentists/doc-approve-1/verify', {
            token: adminToken1,
            body: { status: 'APPROVED' },
        });
        assert.equal(approveRes.status, 200);
        assert.equal(approveRes.json.success, true);
        assert.equal(approveRes.json.verificationStatus, 'APPROVED');
        assert.equal(approveRes.json.doctor.verificationStatus, 'APPROVED');
        assert.equal(approveRes.json.doctor.statusLabel, 'Approved');
        assert.equal(approveRes.json.doctor.isApproved, true);
        assert.equal(approveRes.json.reviewedBy, 'admin-1');
        assert.ok(approveRes.json.reviewedAt);

        // Verify PRIMARY database table column actually updated!
        assert.equal(db.dentists.find((d) => d.id === 'doc-approve-1').verification_status, 'APPROVED');

        // Verify Admin Verification list immediately reflects Approved (not Pending)
        const afterApproveList = await httpRequest(port, 'GET', '/api/v1/admin/dentists/verification', { token: adminToken1 });
        assert.equal(afterApproveList.status, 200);
        assert.equal(afterApproveList.json.summary.approved, 1);
        assert.equal(afterApproveList.json.summary.pending, 2);
        const approvedRow = afterApproveList.json.doctors.find((d) => d.id === 'doc-approve-1');
        assert.equal(approvedRow.verificationStatus, 'APPROVED');
        assert.equal(approvedRow.statusLabel, 'Approved');
        assert.equal(approvedRow.reviewedBy, 'admin-1');

        // ─── TEST B & C: App Restart & Logout/Login (fresh Admin token) ───
        const afterReloginVerifyList = await httpRequest(port, 'GET', '/api/v1/admin/dentists/verification', { token: adminToken2 });
        assert.equal(afterReloginVerifyList.status, 200);
        assert.equal(afterReloginVerifyList.json.doctors.find((d) => d.id === 'doc-approve-1').verificationStatus, 'APPROVED');

        const adminDoctorsList = await httpRequest(port, 'GET', '/api/v1/admin/dentists', { token: adminToken2 });
        assert.equal(adminDoctorsList.status, 200);
        const adminDocEntry = (adminDoctorsList.json.dentists || adminDoctorsList.json.doctors || adminDoctorsList.json)
            .find((d) => d.id === 'doc-approve-1');
        assert.equal(adminDocEntry.verificationStatus, 'APPROVED');
        assert.equal(adminDocEntry.isApproved, true);

        // ─── TEST E (Part 1): Reject a Doctor ───
        const rejectRes = await httpRequest(port, 'PATCH', '/api/v1/admin/dentists/doc-reject-1/verify', {
            token: adminToken2,
            body: { status: 'REJECTED', rejectionReason: 'Council number blurred' },
        });
        assert.equal(rejectRes.status, 200);
        assert.equal(rejectRes.json.verificationStatus, 'REJECTED');
        assert.equal(db.dentists.find((d) => d.id === 'doc-reject-1').verification_status, 'REJECTED');
        assert.equal(db.dentists.find((d) => d.id === 'doc-pending-1').verification_status, 'PENDING_VERIFICATION');

        // ─── TEST D & E (Part 2): Patient Visibility vs Hidden Pending/Rejected ───
        const publicDoctorsRes = await httpRequest(port, 'GET', '/api/v1/dentists', { token: patientToken });
        assert.equal(publicDoctorsRes.status, 200);
        const publicList = Array.isArray(publicDoctorsRes.json)
            ? publicDoctorsRes.json
            : (publicDoctorsRes.json.dentists || publicDoctorsRes.json.doctors || []);
        const publicIds = publicList.map((d) => d.id);
        assert.deepEqual(publicIds, ['doc-approve-1'], 'ONLY Approved doctor should appear in Patient Find Doctors');
        // Bonus privacy check: Patient still never receives personal phone
        assert.equal(publicList[0].personalPhone, undefined);
        assert.equal(publicList[0].clinicPhone, '8985732912');

        const publicApprovedDetail = await httpRequest(port, 'GET', '/api/v1/dentists/doc-approve-1', { token: patientToken });
        assert.equal(publicApprovedDetail.status, 200);
        const publicPendingDetail = await httpRequest(port, 'GET', '/api/v1/dentists/doc-pending-1', { token: patientToken });
        assert.equal(publicPendingDetail.status, 403);
        const publicRejectedDetail = await httpRequest(port, 'GET', '/api/v1/dentists/doc-reject-1', { token: patientToken });
        assert.equal(publicRejectedDetail.status, 403);

        // Admin still sees ALL 3 (1 Approved, 1 Rejected, 1 Pending)
        const finalAdminVerifyList = await httpRequest(port, 'GET', '/api/v1/admin/dentists/verification', { token: adminToken2 });
        assert.equal(finalAdminVerifyList.json.summary.total, 3);
        assert.equal(finalAdminVerifyList.json.summary.approved, 1);
        assert.equal(finalAdminVerifyList.json.summary.rejected, 1);
        assert.equal(finalAdminVerifyList.json.summary.pending, 1);

        // ─── TEST F: DB Update Failure NEVER returns fake 200 OK ───
        forceDbUpdateFailure = true;
        const failedApproveRes = await httpRequest(port, 'PATCH', '/api/v1/admin/dentists/doc-pending-1/verify', {
            token: adminToken2,
            body: { status: 'APPROVED' },
        });
        assert.equal(failedApproveRes.status, 500);
        assert.equal(failedApproveRes.json.success, false);
        assert.equal(db.dentists.find((d) => d.id === 'doc-pending-1').verification_status, 'PENDING_VERIFICATION');
    } finally {
        server.close();
        User.find = originals.userFind;
        User.findById = originals.userFindById;
        Dentist.find = originals.dentistFind;
        Dentist.findById = originals.dentistFindById;
        Dentist.findOne = originals.dentistFindOne;
        Clinic.find = originals.clinicFind;
        Notification.create = originals.notifCreate;
        supabaseAdmin.from = originals.sbFrom;
    }
});
