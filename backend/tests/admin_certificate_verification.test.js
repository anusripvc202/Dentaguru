const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_admin_cert_verification_secret_2026';

const app = require('../src/app');
const { User, Dentist, Clinic, Notification } = require('../src/models/Schemas');
const { supabaseAdmin } = require('../src/config/supabase');
const { _localPrivateCertStore } = require('../src/utils/certificateVerificationHelper');

const SAMPLE_PDF_2PAGE = Buffer.from(
    '%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n' +
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>\nendobj\n' +
    '3 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n' +
    '4 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n%%EOF'
);
const SAMPLE_PNG = Buffer.from([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
]);

function signToken(payload) {
    return jwt.sign(payload, process.env.JWT_SECRET, { expiresIn: '1h' });
}

function httpRequest(port, method, path, { token, body } = {}) {
    return new Promise((resolve, reject) => {
        const payload = body !== undefined ? JSON.stringify(body) : null;
        const headers = { 'Content-Type': 'application/json' };
        if (token) headers.Authorization = `Bearer ${token}`;
        if (payload) headers['Content-Length'] = Buffer.byteLength(payload);
        const req = http.request({ hostname: '127.0.0.1', port, method, path, headers }, (res) => {
            const chunks = [];
            res.on('data', (c) => chunks.push(c));
            res.on('end', () => {
                const raw = Buffer.concat(chunks);
                let json = null;
                try {
                    json = JSON.parse(raw.toString('utf8'));
                } catch (_) {}
                resolve({ status: res.statusCode, headers: res.headers, raw, json });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('Admin Certificate Verification: PDF/Image preview & download, approval gating, missing-cert block, upload request, rejection audit & RBAC', async () => {
    const adminToken = signToken({ id: 'admin-review-1', role: 'Admin', name: 'Chief Admin', email: 'admin@gshealth.test' });
    const doctorToken = signToken({ id: 'doc-user-1', role: 'Dentist', name: 'Dr. Ananya', email: 'ananya@gshealth.test' });
    const patientToken = signToken({ id: 'patient-user-1', role: 'Patient', name: 'Karthik', email: 'karthik@gshealth.test' });

    // Pre-store private certificates in local private store (test mode)
    const docPdfPath = 'certificates/doctor/doc-with-pdf/council_reg_2026.pdf';
    _localPrivateCertStore.set(docPdfPath, {
        buffer: SAMPLE_PDF_2PAGE,
        mimeType: 'application/pdf',
        fileName: 'council_reg_2026.pdf',
        bucket: 'local-private-certificates',
    });
    const clinicPngPath = 'certificates/clinic/clinic-with-png/dmho_certificate.png';
    _localPrivateCertStore.set(clinicPngPath, {
        buffer: SAMPLE_PNG,
        mimeType: 'image/png',
        fileName: 'dmho_certificate.png',
        bucket: 'local-private-certificates',
    });

    const db = {
        users: [
            { id: 'admin-review-1', name: 'Chief Admin', email: 'admin@gshealth.test', role: 'Admin', status: 'ACTIVE', device_token: '{}' },
            {
                id: 'doc-user-1',
                name: 'Dr. Ananya',
                email: 'ananya@gshealth.test',
                phone: '9876543210',
                role: 'Dentist',
                status: 'ACTIVE',
                device_token: JSON.stringify({
                    verificationMeta: {
                        verificationStatus: 'PENDING_VERIFICATION',
                        certificateType: 'Medical / Dental Council Registration Certificate',
                        certificateFileName: 'council_reg_2026.pdf',
                        certificateMimeType: 'application/pdf',
                        certificateStoragePath: docPdfPath,
                        certificateUploadedAt: '2026-12-01T10:00:00.000Z',
                        submittedAt: '2026-12-01T10:00:00.000Z',
                        auditHistory: [],
                    },
                }),
            },
            {
                id: 'doc-user-legacy',
                name: 'Dr. Legacy NoCert',
                email: 'legacy@gshealth.test',
                phone: '9123456780',
                role: 'Dentist',
                status: 'ACTIVE',
                device_token: '{}',
            },
            {
                id: 'doc-user-missing-blob',
                name: 'Dr. Broken Storage',
                email: 'broken@gshealth.test',
                phone: '9123456789',
                role: 'Dentist',
                status: 'ACTIVE',
                device_token: JSON.stringify({
                    verificationMeta: {
                        verificationStatus: 'PENDING_VERIFICATION',
                        certificateType: 'Medical / Dental Council Registration Certificate',
                        certificateFileName: 'lost_file.pdf',
                        certificateMimeType: 'application/pdf',
                        certificateStoragePath: 'certificates/doctor/doc-missing-blob/does-not-exist.pdf',
                        submittedAt: '2026-12-01T10:00:00.000Z',
                        auditHistory: [],
                    },
                }),
            },
            {
                id: 'clinic-user-1',
                name: 'Sunrise Dental Care',
                email: 'sunrise@gshealth.test',
                phone: '9988776655',
                role: 'Clinic',
                status: 'ACTIVE',
                device_token: JSON.stringify({
                    verificationMeta: {
                        verificationStatus: 'PENDING_VERIFICATION',
                        certificateType: 'DM&HO Registration Certificate',
                        certificateFileName: 'dmho_certificate.png',
                        certificateMimeType: 'image/png',
                        certificateStoragePath: clinicPngPath,
                        certificateUploadedAt: '2026-12-01T11:00:00.000Z',
                        submittedAt: '2026-12-01T11:00:00.000Z',
                        auditHistory: [],
                    },
                }),
            },
            {
                id: 'clinic-user-legacy',
                name: 'Old Town Clinic',
                email: 'oldtown@gshealth.test',
                phone: '9988776600',
                role: 'Clinic',
                status: 'ACTIVE',
                device_token: '{}',
            },
        ],
        dentists: [
            {
                id: 'doc-with-pdf',
                user_id: 'doc-user-1',
                name: 'Dr. Ananya',
                speciality: 'Neurology',
                qualifications: 'DM Neurology',
                license_number: 'TMC-2026-101',
                phone: '9876543210',
                verification_status: 'PENDING_VERIFICATION',
                certificate_file_name: 'council_reg_2026.pdf',
                certificate_mime_type: 'application/pdf',
                certificate_storage_path: docPdfPath,
                certificate_storage_bucket: 'local-private-certificates',
                created_at: '2026-12-01T10:00:00.000Z',
            },
            {
                id: 'doc-legacy-nocert',
                user_id: 'doc-user-legacy',
                name: 'Dr. Legacy NoCert',
                speciality: 'General Medicine',
                qualifications: 'MBBS',
                license_number: 'TMC-OLD-55',
                phone: '9123456780',
                verification_status: 'PENDING_VERIFICATION',
                created_at: '2025-06-01T10:00:00.000Z',
            },
            {
                id: 'doc-missing-blob',
                user_id: 'doc-user-missing-blob',
                name: 'Dr. Broken Storage',
                speciality: 'Dental',
                qualifications: 'BDS',
                license_number: 'DCI-ERR-01',
                phone: '9123456789',
                verification_status: 'PENDING_VERIFICATION',
                certificate_file_name: 'lost_file.pdf',
                certificate_mime_type: 'application/pdf',
                certificate_storage_path: 'certificates/doctor/doc-missing-blob/does-not-exist.pdf',
                certificate_storage_bucket: 'local-private-certificates',
                created_at: '2026-12-01T10:05:00.000Z',
            },
        ],
        clinics: [
            {
                id: 'clinic-with-png',
                user_id: 'clinic-user-1',
                clinic_name: 'Sunrise Dental Care',
                clinic_address: 'Banjara Hills Road 12, Hyderabad',
                location: 'Hyderabad',
                phone: '9988776655',
                verified: false,
                status: 'ACTIVE',
                certificate_file_name: 'dmho_certificate.png',
                certificate_mime_type: 'image/png',
                certificate_storage_path: clinicPngPath,
                certificate_storage_bucket: 'local-private-certificates',
                created_at: '2026-12-01T11:00:00.000Z',
            },
            {
                id: 'clinic-legacy-nocert',
                user_id: 'clinic-user-legacy',
                clinic_name: 'Old Town Clinic',
                clinic_address: 'Charminar Main Road, Hyderabad',
                location: 'Hyderabad',
                phone: '9988776600',
                verified: false,
                status: 'ACTIVE',
                created_at: '2025-05-01T11:00:00.000Z',
            },
        ],
        notifications: [],
        verification_audit_logs: [],
    };

    const originals = {
        userFindById: User.findById,
        userUpdate: User.findByIdAndUpdate,
        dentistFind: Dentist.find,
        dentistFindById: Dentist.findById,
        clinicFind: Clinic.find,
        clinicFindById: Clinic.findById,
        notifCreate: Notification.create,
        sbFrom: supabaseAdmin.from,
    };

    const withUser = (row) => {
        if (!row) return null;
        const u = db.users.find((x) => x.id === row.user_id);
        return { ...row, users: u || {} };
    };

    User.findById = async (id) => db.users.find((u) => u.id === id) || null;
    User.findByIdAndUpdate = async (id, patch) => {
        const i = db.users.findIndex((u) => u.id === id);
        if (i >= 0) db.users[i] = { ...db.users[i], ...patch };
        return db.users[i] || null;
    };
    Dentist.find = async () => db.dentists.map(withUser);
    Dentist.findById = async (id) => withUser(db.dentists.find((d) => d.id === id || d.user_id === id));
    Clinic.find = async () => db.clinics.map(withUser);
    Clinic.findById = async (id) => withUser(db.clinics.find((c) => c.id === id || c.user_id === id));
    Notification.create = async (n) => {
        db.notifications.push(n);
        return n;
    };

    supabaseAdmin.from = (table) => ({
        select() {
            const filters = [];
            return {
                eq(col, val) { filters.push([col, val]); return this; },
                order() { return this; },
                async maybeSingle() {
                    const found = (db[table] || []).find((r) => filters.every(([c, v]) => String(r[c] ?? '') === String(v ?? ''))) || null;
                    return { data: found, error: null };
                },
                then(resolve) {
                    const matched = (db[table] || []).filter((r) => filters.every(([c, v]) => String(r[c] ?? '') === String(v ?? '')));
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
                },
            };
        },
        async insert(rows) {
            if (!db[table]) db[table] = [];
            db[table].push(...rows);
            return { data: rows, error: null };
        },
    });

    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address();

    try {
        // 1. Security: Unauthenticated (401) and Non-Admin (403) cannot access certificates, lists, approval, or request-upload
        const unauthRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/certificate/doctor/doc-with-pdf?format=json');
        assert.equal(unauthRes.status, 401);

        const patientCertRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/certificate/doctor/doc-with-pdf?format=json', { token: patientToken });
        assert.equal(patientCertRes.status, 403);

        const docCertRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/certificate/clinic/clinic-with-png', { token: doctorToken });
        assert.equal(docCertRes.status, 403);

        const nonAdminReqUpload = await httpRequest(port, 'POST', '/api/v1/admin/verification/request-upload/doctor/doc-legacy-nocert', {
            token: doctorToken,
            body: { note: 'Unauthorized' },
        });
        assert.equal(nonAdminReqUpload.status, 403);

        // 2. Admin lists doctors & clinics — verifies no public certificate URLs are leaked
        const docsListRes = await httpRequest(port, 'GET', '/api/v1/admin/dentists/verification', { token: adminToken });
        assert.equal(docsListRes.status, 200);
        assert.equal(docsListRes.json.doctors.length, 3);
        const docItem = docsListRes.json.doctors.find((d) => d.id === 'doc-with-pdf');
        assert.equal(docItem.certificateFileName, 'council_reg_2026.pdf');
        assert.equal(docItem.licenseNumber, 'TMC-2026-101');
        assert.equal(docItem.qualification, 'DM Neurology');
        assert.equal(docItem.certificateUrl, undefined, 'Must never expose public certificate URL');
        assert.equal(docItem.certificateStoragePath, undefined, 'Must never leak raw storage path');

        const clinicsListRes = await httpRequest(port, 'GET', '/api/v1/admin/clinics/verification', { token: adminToken });
        assert.equal(clinicsListRes.status, 200);
        assert.equal(clinicsListRes.json.clinics.length, 2);
        const clinicItem = clinicsListRes.json.clinics.find((c) => c.id === 'clinic-with-png');
        assert.equal(clinicItem.clinicName, 'Sunrise Dental Care');
        assert.equal(clinicItem.clinicAddress, 'Banjara Hills Road 12, Hyderabad');
        assert.equal(clinicItem.certificateFileName, 'dmho_certificate.png');

        // 3. Admin views & downloads real Doctor PDF (JSON base64 + private binary download stream)
        const docJsonRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/certificate/doctor/doc-with-pdf?format=json', { token: adminToken });
        assert.equal(docJsonRes.status, 200);
        assert.equal(docJsonRes.json.mimeType, 'application/pdf');
        assert.equal(docJsonRes.json.fileName, 'council_reg_2026.pdf');
        assert.equal(Buffer.from(docJsonRes.json.base64, 'base64').toString('utf8'), SAMPLE_PDF_2PAGE.toString('utf8'));

        const docDownloadRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/certificate/doctor/doc-with-pdf?download=1', { token: adminToken });
        assert.equal(docDownloadRes.status, 200);
        assert.equal(docDownloadRes.headers['content-type'], 'application/pdf');
        assert.ok(String(docDownloadRes.headers['cache-control']).includes('private'));
        assert.ok(String(docDownloadRes.headers['content-disposition']).includes('attachment'));
        assert.deepEqual(docDownloadRes.raw, SAMPLE_PDF_2PAGE);

        // 4. Admin views & downloads real Clinic PNG DM&HO certificate
        const clinicJsonRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/certificate/clinic/clinic-with-png?format=json', { token: adminToken });
        assert.equal(clinicJsonRes.status, 200);
        assert.equal(clinicJsonRes.json.mimeType, 'image/png');
        assert.deepEqual(Buffer.from(clinicJsonRes.json.base64, 'base64'), SAMPLE_PNG);

        // 5. Missing certificate & inaccessible storage blob return clear 404 errors (never dummy files)
        const noCertRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/certificate/doctor/doc-legacy-nocert?format=json', { token: adminToken });
        assert.equal(noCertRes.status, 404);
        assert.equal(noCertRes.json.code, 'CERTIFICATE_NOT_UPLOADED');

        const missingBlobRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/certificate/doctor/doc-missing-blob?format=json', { token: adminToken });
        assert.equal(missingBlobRes.status, 404);
        assert.equal(missingBlobRes.json.code, 'CERTIFICATE_FILE_MISSING');

        // 6. Existing accounts WITHOUT certificate CANNOT be approved (both Doctor & Clinic)
        const approveLegacyDocRes = await httpRequest(port, 'PATCH', '/api/v1/admin/dentists/doc-legacy-nocert/verify', {
            token: adminToken,
            body: { status: 'APPROVED' },
        });
        assert.equal(approveLegacyDocRes.status, 400);
        assert.equal(approveLegacyDocRes.json.code, 'CERTIFICATE_REQUIRED_FOR_APPROVAL');

        const approveLegacyClinicRes = await httpRequest(port, 'PATCH', '/api/v1/admin/clinics/clinic-legacy-nocert/verify', {
            token: adminToken,
            body: { status: 'APPROVED' },
        });
        assert.equal(approveLegacyClinicRes.status, 400);
        assert.equal(approveLegacyClinicRes.json.code, 'CERTIFICATE_REQUIRED_FOR_APPROVAL');

        // Also block approval when certificate storage blob is missing/unreadable
        const approveBrokenDocRes = await httpRequest(port, 'PATCH', '/api/v1/admin/dentists/doc-missing-blob/verify', {
            token: adminToken,
            body: { status: 'APPROVED' },
        });
        assert.equal(approveBrokenDocRes.status, 400);
        assert.equal(approveBrokenDocRes.json.code, 'CERTIFICATE_FILE_INACCESSIBLE');

        // 7. Request Certificate Upload for legacy Doctor & Clinic keeps account pending, sends notification & logs audit entry
        const reqUploadDocRes = await httpRequest(port, 'POST', '/api/v1/admin/verification/request-upload/doctor/doc-legacy-nocert', {
            token: adminToken,
            body: { note: 'Please upload a clear scan of your State Medical Council certificate.' },
        });
        assert.equal(reqUploadDocRes.status, 200);
        assert.equal(reqUploadDocRes.json.verificationStatus, 'PENDING_VERIFICATION');
        assert.ok(db.notifications.some((n) => (n.recipient_id || n.user_id) === 'doc-user-legacy' && n.type === 'verification_upload_requested'));

        const reqUploadClinicRes = await httpRequest(port, 'POST', '/api/v1/admin/verification/request-upload/clinic/clinic-legacy-nocert', {
            token: adminToken,
            body: { note: 'Upload valid DM&HO registration certificate.' },
        });
        assert.equal(reqUploadClinicRes.status, 200);
        assert.equal(reqUploadClinicRes.json.verificationStatus, 'PENDING_VERIFICATION');
        assert.ok(db.notifications.some((n) => (n.recipient_id || n.user_id) === 'clinic-user-legacy' && n.type === 'verification_upload_requested'));

        // 8. Rejection enforces mandatory reason and saves Reviewer ID, Review Date, Status & Rejection Reason in Audit Log
        const rejectWithoutReason = await httpRequest(port, 'PATCH', '/api/v1/admin/dentists/doc-with-pdf/verify', {
            token: adminToken,
            body: { status: 'REJECTED', rejectionReason: '   ' },
        });
        assert.equal(rejectWithoutReason.status, 400);
        assert.equal(rejectWithoutReason.json.code, 'REJECTION_REASON_REQUIRED');

        const rejectDocRes = await httpRequest(port, 'PATCH', '/api/v1/admin/dentists/doc-with-pdf/verify', {
            token: adminToken,
            body: { status: 'REJECTED', rejectionReason: 'Registration validity expired' },
        });
        assert.equal(rejectDocRes.status, 200);
        assert.equal(rejectDocRes.json.doctor.verificationStatus, 'REJECTED');

        // 9. Valid Doctor & Clinic approvals succeed and record Reviewer ID + Date in Audit Log
        const approveDocRes = await httpRequest(port, 'PATCH', '/api/v1/admin/dentists/doc-with-pdf/verify', {
            token: adminToken,
            body: { status: 'APPROVED' },
        });
        assert.equal(approveDocRes.status, 200);
        assert.equal(approveDocRes.json.doctor.verificationStatus, 'APPROVED');

        const approveClinicRes = await httpRequest(port, 'PATCH', '/api/v1/admin/clinics/clinic-with-png/verify', {
            token: adminToken,
            body: { status: 'APPROVED' },
        });
        assert.equal(approveClinicRes.status, 200);
        assert.equal(approveClinicRes.json.clinic.verificationStatus, 'APPROVED');

        // 10. Audit History endpoint returns full entries with reviewer_id, review date, status, and rejection reason
        const docAuditRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/audit-history/doctor/doc-with-pdf', { token: adminToken });
        assert.equal(docAuditRes.status, 200);
        assert.ok(docAuditRes.json.auditHistory.length >= 2);
        const rejAudit = docAuditRes.json.auditHistory.find((a) => (a.action || a.new_status) === 'REJECTED');
        assert.ok(rejAudit, 'Rejected audit entry must exist');
        assert.equal(rejAudit.reviewer_id || rejAudit.reviewerId, 'admin-review-1');
        assert.equal(rejAudit.rejection_reason || rejAudit.rejectionReason, 'Registration validity expired');
        assert.ok(rejAudit.created_at || rejAudit.createdAt);

        const legacyAuditRes = await httpRequest(port, 'GET', '/api/v1/admin/verification/audit-history/doctor/doc-legacy-nocert', { token: adminToken });
        assert.equal(legacyAuditRes.status, 200);
        assert.ok(legacyAuditRes.json.auditHistory.some((a) => a.action === 'CERTIFICATE_UPLOAD_REQUESTED'));
    } finally {
        await new Promise((resolve) => server.close(resolve));
        _localPrivateCertStore.clear();
        User.findById = originals.userFindById;
        User.findByIdAndUpdate = originals.userUpdate;
        Dentist.find = originals.dentistFind;
        Dentist.findById = originals.dentistFindById;
        Clinic.find = originals.clinicFind;
        Clinic.findById = originals.clinicFindById;
        Notification.create = originals.notifCreate;
        supabaseAdmin.from = originals.sbFrom;
    }
});
