const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_doctor_clinic_phone_login_secret_2026';
process.env.OTP_DELIVERY_MODE = 'on_screen';

const app = require('../src/app');
const { User, Dentist, Clinic } = require('../src/models/Schemas');
const { supabaseAdmin } = require('../src/config/supabase');
const { otpStoreService } = require('../src/services/otpStoreService');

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

test('Tests A-F: Doctor logs in with BOTH Personal Number and Clinic Contact Number to same Doctor account, preserves privacy & OTP security, handles same-number/ambiguity safely, and leaves other roles intact', async () => {
    const db = {
        users: [
            {
                id: 'u-dr-jai',
                name: 'Dr. jai',
                email: 'jai@doc.test',
                phone: '8985732911',
                role: 'DOCTOR',
                status: 'ACTIVE',
                city: 'Hyderabad',
                refresh_tokens: [],
                device_token: JSON.stringify({
                    clinicName: 'jais clinic',
                    doctorContacts: {
                        personal_phone: '8985732911',
                        personal_phone_country_code: '+91',
                        clinic_phone: '8985732912',
                        clinic_phone_country_code: '+91',
                        use_same_contact_number: false,
                    },
                }),
            },
            // Accidental empty auto-created Patient stub on Dr. jai's clinic phone (mirrors staging state without altering DB)
            {
                id: 'u-empty-stub-2912',
                name: 'Patient',
                email: 'user_8985732912@dentaguru.internal',
                phone: '8985732912',
                role: 'Patient',
                status: 'ACTIVE',
                city: '',
                refresh_tokens: [],
                device_token: JSON.stringify({ profileCompleted: false }),
            },
            // Doctor using the SAME number for both Personal and Clinic
            {
                id: 'u-dr-same',
                name: 'Dr. Same Number',
                email: 'same@doc.test',
                phone: '9777711111',
                role: 'Dentist',
                status: 'ACTIVE',
                city: 'Hyderabad',
                refresh_tokens: [],
                device_token: JSON.stringify({
                    doctorContacts: {
                        personal_phone: '9777711111',
                        personal_phone_country_code: '+91',
                        clinic_phone: '9777711111',
                        clinic_phone_country_code: '+91',
                        use_same_contact_number: true,
                    },
                }),
            },
            // Ambiguous clinic phone shared by two different doctors
            {
                id: 'u-dr-ambig-1',
                name: 'Dr. Ambig One',
                email: 'ambig1@doc.test',
                phone: '9666600001',
                role: 'DOCTOR',
                status: 'ACTIVE',
                refresh_tokens: [],
                device_token: JSON.stringify({
                    doctorContacts: {
                        personal_phone: '9666600001',
                        clinic_phone: '9666699999',
                    },
                }),
            },
            {
                id: 'u-dr-ambig-2',
                name: 'Dr. Ambig Two',
                email: 'ambig2@doc.test',
                phone: '9666600002',
                role: 'DOCTOR',
                status: 'ACTIVE',
                refresh_tokens: [],
                device_token: JSON.stringify({
                    doctorContacts: {
                        personal_phone: '9666600002',
                        clinic_phone: '9666699999',
                    },
                }),
            },
            // Regular Clinic, Patient, and Sub-Admin accounts (Test F)
            {
                id: 'u-clinic-devis',
                name: 'Devis Clinic',
                email: 'devis@clinic.test',
                phone: '8985732915',
                role: 'Clinic',
                status: 'ACTIVE',
                refresh_tokens: [],
                device_token: JSON.stringify({ clinicName: 'Devis Clinic' }),
            },
            {
                id: 'u-patient-satya',
                name: 'Satya',
                email: 'satya@patient.test',
                phone: '9063663179',
                role: 'Patient',
                status: 'ACTIVE',
                refresh_tokens: [],
                device_token: JSON.stringify({ profileCompleted: true }),
            },
            {
                id: 'u-subadmin-ravi',
                name: 'Ravi Coordinator',
                email: 'ravi@gshealth.test',
                phone: '9063663181',
                role: 'Sub-Admin',
                status: 'ACTIVE',
                permissions: ['DENTIST_MANAGE'],
                refresh_tokens: [],
                device_token: '{}',
            },
        ],
        dentists: [
            {
                id: 'dentist-jai',
                user_id: 'u-dr-jai',
                speciality: 'Cardiology',
                qualifications: 'MBBS, MD, DM (Cardiology)',
                license_number: 'MED-LIC-JAI',
                verification_status: 'APPROVED',
                availability_status: 'Available',
                city: 'Hyderabad',
            },
            {
                id: 'dentist-same',
                user_id: 'u-dr-same',
                speciality: 'Dental',
                qualifications: 'BDS',
                license_number: 'DEN-LIC-SAME',
                verification_status: 'APPROVED',
                availability_status: 'Available',
                city: 'Hyderabad',
            },
        ],
        clinics: [
            {
                id: 'clinic-devis',
                user_id: 'u-clinic-devis',
                clinic_name: 'Devis Clinic',
                phone: '8985732915',
                location: 'Kompally',
                city: 'Hyderabad',
                pincode: '500014',
                services: ['Dental'],
                verified: true,
                verification_status: 'APPROVED',
            },
        ],
    };

    const initialUserCount = db.users.length;
    const initialDentistCount = db.dentists.length;

    const originals = {
        userFind: User.find,
        userFindById: User.findById,
        userFindOne: User.findOne,
        userFindByMobile: User.findByMobile,
        userUpdate: User.findByIdAndUpdate,
        userCreate: User.create,
        dentistFind: Dentist.find,
        dentistFindById: Dentist.findById,
        dentistFindOne: Dentist.findOne,
        clinicFind: Clinic.find,
        clinicFindOne: Clinic.findOne,
        sbFrom: supabaseAdmin.from,
        otpVerify: otpStoreService.verifyOtp,
    };

    const withUser = (d) => {
        if (!d) return null;
        const u = db.users.find((x) => x.id === d.user_id) || {};
        return { ...d, users: { ...u } };
    };

    User.find = async () => db.users.map((u) => ({ ...u }));
    User.findById = async (id) => db.users.find((u) => u.id === id) || null;
    User.findOne = async (q) => db.users.find((u) => Object.entries(q).every(([k, v]) => String(u[k] || '').toLowerCase() === String(v || '').toLowerCase())) || null;
    User.findByMobile = async (phone) => {
        const clean10 = String(phone || '').replace(/[^0-9]/g, '').slice(-10);
        return db.users.find((u) => String(u.phone || '').replace(/[^0-9]/g, '').slice(-10) === clean10) || null;
    };
    User.findByIdAndUpdate = async (id, patch) => {
        const idx = db.users.findIndex((u) => u.id === id);
        if (idx >= 0) db.users[idx] = { ...db.users[idx], ...patch };
        return db.users[idx] || null;
    };
    User.create = async (row) => {
        const created = { id: `dup-user-${db.users.length + 1}`, ...row };
        db.users.push(created);
        return created;
    };
    Dentist.find = async () => db.dentists.map(withUser);
    Dentist.findById = async (id) => withUser(db.dentists.find((d) => d.id === id));
    Dentist.findOne = async (q) => withUser(db.dentists.find((d) => (q.user_id ? d.user_id === q.user_id : false)));
    Clinic.find = async () => db.clinics;
    Clinic.findOne = async (q) => db.clinics.find((c) => (q.user_id ? c.user_id === q.user_id : false)) || null;

    otpStoreService.verifyOtp = async (_key, code) => (
        String(code || '').trim() === '654321'
            ? { valid: true }
            : { valid: false, message: 'Invalid or expired OTP.' }
    );

    supabaseAdmin.from = (table) => ({
        select() {
            return {
                ilike(col, pattern) {
                    const needle = String(pattern || '').replace(/%/g, '').toLowerCase();
                    return {
                        limit: async () => {
                            const src = table === 'users' ? db.users : (table === 'clinics' ? db.clinics : []);
                            const matched = src.filter((r) => String(r[col] || '').toLowerCase().includes(needle));
                            return { data: matched, error: null };
                        },
                    };
                },
                or() {
                    return {
                        limit: async () => ({
                            data: null,
                            error: { code: '42703', message: 'column clinic_phone does not exist yet' },
                        }),
                    };
                },
            };
        },
    });

    const server = app.listen(0);
    await new Promise((r) => server.once('listening', r));
    const port = server.address().port;

    try {
        // ─── TEST A: Login using Personal Contact Number (+91 8985732911) ───
        const personalLogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '+91 8985732911', code: '654321', role: 'Dentist' },
        });
        assert.equal(personalLogin.status, 200);
        assert.equal(personalLogin.json.success, true);
        assert.equal(personalLogin.json.user.id, 'u-dr-jai');
        assert.equal(personalLogin.json.user.dentistId, 'dentist-jai');
        assert.equal(personalLogin.json.user.role, 'DOCTOR');
        assert.equal(personalLogin.json.user.personalPhone, '8985732911');
        assert.equal(personalLogin.json.user.clinicPhone, '8985732912');
        assert.ok(personalLogin.json.accessToken);

        // ─── TEST B: Login using Clinic Contact Number (+91 8985732912) -> SAME Doctor account! ───
        const clinicNumLogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '+91 89857 32912', code: '654321', role: 'Dentist' },
        });
        assert.equal(clinicNumLogin.status, 200);
        assert.equal(clinicNumLogin.json.success, true);
        assert.equal(clinicNumLogin.json.user.id, 'u-dr-jai', 'Clinic number must resolve to the SAME existing Doctor user ID');
        assert.equal(clinicNumLogin.json.user.dentistId, 'dentist-jai', 'Clinic number must resolve to the SAME existing Dentist profile ID');
        assert.equal(clinicNumLogin.json.user.role, 'DOCTOR');
        assert.equal(clinicNumLogin.json.user.phone, '8985732911', 'Original doctor account login phone remains preserved');
        assert.equal(clinicNumLogin.json.user.personalPhone, '8985732911');
        assert.equal(clinicNumLogin.json.user.clinicPhone, '8985732912');

        // Also if doctor leaves default Patient tab selected when entering Clinic Contact Number:
        // STILL resolves to Dr. jai, NEVER creates a Patient account or redirects to Patient Registration!
        const clinicNumDefaultTab = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '8985732912', code: '654321', role: 'Patient', autoCreatePatient: true },
        });
        assert.equal(clinicNumDefaultTab.status, 200);
        assert.equal(clinicNumDefaultTab.json.user.id, 'u-dr-jai');
        assert.equal(clinicNumDefaultTab.json.user.role, 'DOCTOR');

        // ─── TEST C: Login using Clinic Number after logout (/auth/otp/verify again) ───
        const afterLogoutLogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '918985732912', code: '654321', role: 'Dentist' },
        });
        assert.equal(afterLogoutLogin.status, 200);
        assert.equal(afterLogoutLogin.json.user.id, 'u-dr-jai');
        assert.equal(afterLogoutLogin.json.user.dentistId, 'dentist-jai');

        // ─── Security Guard: Invalid OTP with Clinic Number is REJECTED (never authenticates without OTP) ───
        const badOtpRes = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '8985732912', code: '000000', role: 'Dentist' },
        });
        assert.equal(badOtpRes.status, 400);
        assert.equal(badOtpRes.json.success, false);

        // ─── Same Number for Both Fields: deduplicated cleanly to single Doctor account ───
        const sameNumLogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '+91 9777711111', code: '654321', role: 'Dentist' },
        });
        assert.equal(sameNumLogin.status, 200);
        assert.equal(sameNumLogin.json.user.id, 'u-dr-same');
        assert.equal(sameNumLogin.json.user.dentistId, 'dentist-same');

        // ─── Ambiguous Clinic Number shared by 2 different doctors -> 409 AMBIGUOUS_ACCOUNT ───
        const ambigLogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '9666699999', code: '654321', role: 'Dentist' },
        });
        assert.equal(ambigLogin.status, 409);
        assert.equal(ambigLogin.json.code, 'AMBIGUOUS_ACCOUNT');

        // ─── Privacy Preservation: Patient public doctor listing STILL hides personalPhone ───
        const publicDoctors = await httpRequest(port, 'GET', '/api/v1/dentists');
        assert.equal(publicDoctors.status, 200);
        const list = Array.isArray(publicDoctors.json) ? publicDoctors.json : (publicDoctors.json.dentists || []);
        const jaiPublic = list.find((d) => d.id === 'dentist-jai');
        assert.ok(jaiPublic);
        assert.equal(jaiPublic.clinicPhone, '8985732912');
        assert.equal(jaiPublic.personalPhone, undefined, 'Personal phone MUST stay hidden from patients');
        assert.equal(publicDoctors.raw.includes('8985732911'), false, 'Personal phone must never appear in patient API payload');

        // ─── TEST F: Clinic, Patient, Coordinator logins remain unchanged ───
        const clinicLogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '8985732915', code: '654321', role: 'Clinic' },
        });
        assert.equal(clinicLogin.status, 200);
        assert.equal(clinicLogin.json.user.role, 'Clinic');
        assert.equal(clinicLogin.json.user.clinicId, 'clinic-devis');

        const patientLogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '9063663179', code: '654321', role: 'Patient', autoCreatePatient: true },
        });
        assert.equal(patientLogin.status, 200);
        assert.equal(patientLogin.json.user.role, 'Patient');

        const subAdminLogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '9063663181', code: '654321', role: 'Sub-Admin' },
        });
        assert.equal(subAdminLogin.status, 200);
        assert.equal(subAdminLogin.json.isSubAdmin, true);

        // ─── TEST E: Zero Patient or duplicate Doctor accounts created ───
        assert.equal(db.users.length, initialUserCount);
        assert.equal(db.dentists.length, initialDentistCount);
    } finally {
        server.close();
        User.find = originals.userFind;
        User.findById = originals.userFindById;
        User.findOne = originals.userFindOne;
        User.findByMobile = originals.userFindByMobile;
        User.findByIdAndUpdate = originals.userUpdate;
        User.create = originals.userCreate;
        Dentist.find = originals.dentistFind;
        Dentist.findById = originals.dentistFindById;
        Dentist.findOne = originals.dentistFindOne;
        Clinic.find = originals.clinicFind;
        Clinic.findOne = originals.clinicFindOne;
        supabaseAdmin.from = originals.sbFrom;
        otpStoreService.verifyOtp = originals.otpVerify;
    }
});
