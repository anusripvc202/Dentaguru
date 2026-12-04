const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_clinic_login_routing_secret_2026';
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

test('Scenarios 1-10: Clinic login resolves existing clinic profile, blocks role-mixing/public-contact auto-creation, handles incomplete profiles & ambiguity safely, and routes all roles accurately', async () => {
    const db = {
        users: [
            {
                id: 'u-clinic-1',
                name: 'Devis Clinic',
                email: 'devis@clinic.test',
                phone: '8985732915',
                role: 'Clinic',
                status: 'ACTIVE',
                city: 'Hyderabad',
                state: 'Telangana',
                pincode: '500014',
                refresh_tokens: [],
                device_token: JSON.stringify({ clinicName: 'Devis Clinic', departments: ['Dental', 'Cardiology'] }),
            },
            {
                id: 'u-clinic-by-clinic-phone',
                name: 'Sunrise Health Clinic',
                email: 'sunrise@clinic.test',
                phone: '9000099999',
                role: 'Clinic',
                status: 'ACTIVE',
                city: 'Warangal',
                state: 'Telangana',
                pincode: '506001',
                refresh_tokens: [],
                device_token: JSON.stringify({ clinicName: 'Sunrise Health Clinic' }),
            },
            {
                id: 'u-clinic-incomplete',
                name: 'Incomplete Care Clinic',
                email: 'incomplete@clinic.test',
                phone: '9550686566',
                role: 'Clinic',
                status: 'ACTIVE',
                city: '',
                state: '',
                pincode: '',
                refresh_tokens: [],
                device_token: JSON.stringify({ clinicName: 'Incomplete Care Clinic' }),
            },
            {
                id: 'u-clinic-dup-a',
                name: 'Duplicate Clinic A',
                email: 'dupa@clinic.test',
                phone: '9444411111',
                role: 'Clinic',
                status: 'ACTIVE',
                refresh_tokens: [],
                device_token: '{}',
            },
            {
                id: 'u-clinic-dup-b',
                name: 'Duplicate Clinic B',
                email: 'dupb@clinic.test',
                phone: '+91 9444411111',
                role: 'Clinic',
                status: 'ACTIVE',
                refresh_tokens: [],
                device_token: '{}',
            },
            {
                id: 'u-doctor-1',
                name: 'Dr. Jai',
                email: 'jai@doc.test',
                phone: '8985732911',
                role: 'DOCTOR',
                status: 'ACTIVE',
                city: 'Hyderabad',
                refresh_tokens: [],
                device_token: JSON.stringify({
                    specialty: 'Cardiology',
                    doctorContacts: {
                        personal_phone: '8985732911',
                        personal_phone_country_code: '+91',
                        clinic_phone: '8985732999',
                        clinic_phone_country_code: '+91',
                        use_same_contact_number: false,
                    },
                }),
            },
            {
                id: 'u-patient-1',
                name: 'Satya Patient',
                email: 'satya@patient.test',
                phone: '9063663179',
                role: 'Patient',
                status: 'ACTIVE',
                city: 'Hyderabad',
                refresh_tokens: [],
                device_token: '{}',
            },
        ],
        clinics: [
            {
                id: 'clinic-1',
                user_id: 'u-clinic-1',
                clinic_name: 'Devis Clinic',
                phone: '8985732915',
                location: 'Kompally, Hyderabad',
                clinic_address: 'Kompally, Hyderabad',
                city: 'Hyderabad',
                state: 'Telangana',
                pincode: '500014',
                services: ['Dental', 'Cardiology'],
                departments: ['Dental', 'Cardiology'],
                verified: true,
                verification_status: 'APPROVED',
            },
            {
                id: 'clinic-2',
                user_id: 'u-clinic-by-clinic-phone',
                clinic_name: 'Sunrise Health Clinic',
                phone: '+91 9849944530',
                location: 'Hanumakonda',
                clinic_address: 'Hanumakonda',
                city: 'Warangal',
                state: 'Telangana',
                pincode: '506001',
                services: ['General Medicine'],
                departments: ['General Medicine'],
                verified: true,
                verification_status: 'APPROVED',
            },
            {
                id: 'clinic-3',
                user_id: 'u-clinic-incomplete',
                clinic_name: 'Incomplete Care Clinic',
                phone: '',
                location: '',
                clinic_address: '',
                city: '',
                state: '',
                pincode: '',
                services: [],
                departments: [],
                verified: false,
                verification_status: 'PENDING_VERIFICATION',
            },
        ],
        dentists: [
            {
                id: 'dentist-1',
                user_id: 'u-doctor-1',
                speciality: 'Cardiology',
                qualifications: 'MBBS, MD',
                license_number: 'MED-LIC-001',
                verification_status: 'APPROVED',
                availability_status: 'Available',
            },
        ],
    };

    const initialUserCount = db.users.length;
    const initialClinicCount = db.clinics.length;

    const originals = {
        userFindById: User.findById,
        userFindOne: User.findOne,
        userFindByMobile: User.findByMobile,
        userUpdate: User.findByIdAndUpdate,
        userCreate: User.create,
        dentistFindById: Dentist.findById,
        dentistFindOne: Dentist.findOne,
        clinicFindOne: Clinic.findOne,
        clinicCreate: Clinic.create,
        sbFrom: supabaseAdmin.from,
        otpVerify: otpStoreService.verifyOtp,
    };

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
        const created = { id: `created-user-${db.users.length + 1}`, ...row };
        db.users.push(created);
        return created;
    };
    Dentist.findById = async (id) => db.dentists.find((d) => d.id === id) || null;
    Dentist.findOne = async (q) => db.dentists.find((d) => (q.user_id ? d.user_id === q.user_id : false)) || null;
    Clinic.findOne = async (q) => db.clinics.find((c) => {
        if (q.user_id) return c.user_id === q.user_id;
        if (q.clinic_name) return String(c.clinic_name || '').toLowerCase() === String(q.clinic_name || '').toLowerCase();
        return false;
    }) || null;
    Clinic.create = async (row) => {
        const created = { id: `created-clinic-${db.clinics.length + 1}`, ...row };
        db.clinics.push(created);
        return created;
    };

    // Mock OTP verification as valid for code '123456'
    otpStoreService.verifyOtp = async (_key, code) => (
        String(code || '').trim() === '123456'
            ? { valid: true }
            : { valid: false, message: 'Invalid OTP' }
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
            };
        },
    });

    const server = app.listen(0);
    await new Promise((r) => server.once('listening', r));
    const port = server.address().port;

    try {
        // 1. Registered Clinic login (with +91 and spaces) -> resolves existing Clinic Dashboard profile
        const c1Res = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '+91 89857 32915', code: '123456', role: 'Clinic' },
        });
        assert.equal(c1Res.status, 200);
        assert.equal(c1Res.json.success, true);
        assert.equal(c1Res.json.user.role, 'Clinic');
        assert.equal(c1Res.json.user.clinicId, 'clinic-1');
        assert.equal(c1Res.json.user.clinicName, 'Devis Clinic');
        assert.equal(c1Res.json.user.clinicAddress, 'Kompally, Hyderabad');
        assert.equal(c1Res.json.user.hasClinicProfile, true);
        assert.equal(c1Res.json.user.isClinicProfileComplete, true);
        assert.ok(c1Res.json.accessToken);

        // 1b. Registered Clinic login via clinics.phone (when different from users.phone) -> resolves linked Clinic account!
        const c2Res = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '9849944530', code: '123456', role: 'Clinic' },
        });
        assert.equal(c2Res.status, 200);
        assert.equal(c2Res.json.success, true);
        assert.equal(c2Res.json.user.id, 'u-clinic-by-clinic-phone');
        assert.equal(c2Res.json.user.role, 'Clinic');
        assert.equal(c2Res.json.user.clinicId, 'clinic-2');
        assert.equal(c2Res.json.user.clinicName, 'Sunrise Health Clinic');

        // 3. Logout & re-login -> returns exact same existing clinic record (no duplicates)
        const c1Relogin = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '8985732915', code: '123456', role: 'Clinic' },
        });
        assert.equal(c1Relogin.status, 200);
        assert.equal(c1Relogin.json.user.clinicId, 'clinic-1');

        // 6. Individual Doctor login -> Doctor Dashboard; trying Doctor phone on Clinic tab -> 403 ROLE_MISMATCH (never mixed!)
        const docRes = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '8985732911', code: '123456', role: 'Dentist' },
        });
        assert.equal(docRes.status, 200);
        assert.equal(docRes.json.user.role, 'DOCTOR');
        assert.equal(docRes.json.user.dentistId, 'dentist-1');

        const docOnClinicTab = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '8985732911', code: '123456', role: 'Clinic' },
        });
        assert.equal(docOnClinicTab.status, 403);
        assert.equal(docOnClinicTab.json.code, 'ROLE_MISMATCH');

        // 7. Patient login -> Patient Dashboard
        const patRes = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '9063663179', code: '123456', role: 'Patient', autoCreatePatient: true },
        });
        assert.equal(patRes.status, 200);
        assert.equal(patRes.json.user.role, 'Patient');

        // 8. Genuinely unregistered mobile number -> accountExists: false, isNewUser: true (Registration option appears)
        const newNumRes = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '9911223344', code: '123456', role: 'Clinic' },
        });
        assert.equal(newNumRes.status, 200);
        assert.equal(newNumRes.json.success, true);
        assert.equal(newNumRes.json.accountExists, false);
        assert.equal(newNumRes.json.isNewUser, true);
        assert.equal(newNumRes.json.user, undefined);

        // 8b. Doctor's Clinic Contact Number (8985732999) resolves to the same existing Doctor account (NEVER creates a Patient account!)
        const docViaClinicPhoneRes = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '8985732999', code: '123456', role: 'Patient', autoCreatePatient: true },
        });
        assert.equal(docViaClinicPhoneRes.status, 200);
        assert.equal(docViaClinicPhoneRes.json.success, true);
        assert.equal(docViaClinicPhoneRes.json.user.id, 'u-doctor-1');
        assert.equal(docViaClinicPhoneRes.json.user.role, 'DOCTOR');
        assert.equal(docViaClinicPhoneRes.json.user.dentistId, 'dentist-1');
        assert.equal(db.users.length, initialUserCount, 'Must NOT auto-create a Patient row for a doctor clinic contact number');

        // 8c. Ambiguous duplicate clinic phone -> HTTP 409 AMBIGUOUS_ACCOUNT (never opens wrong dashboard)
        const ambigRes = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '9444411111', code: '123456', role: 'Clinic' },
        });
        assert.equal(ambigRes.status, 409);
        assert.equal(ambigRes.json.code, 'AMBIGUOUS_ACCOUNT');

        // 9. Existing Clinic with incomplete profile -> authenticates into existing Clinic (NOT New Registration), flags missing fields
        const incRes = await httpRequest(port, 'POST', '/api/v1/auth/otp/verify', {
            body: { phone: '9550686566', code: '123456', role: 'Clinic' },
        });
        assert.equal(incRes.status, 200);
        assert.equal(incRes.json.user.role, 'Clinic');
        assert.equal(incRes.json.user.clinicId, 'clinic-3');
        assert.equal(incRes.json.user.hasClinicProfile, true);
        assert.equal(incRes.json.user.isClinicProfileComplete, false);
        assert.ok(incRes.json.user.missingClinicProfileFields.includes('Clinic Address'));
        assert.ok(incRes.json.user.missingClinicProfileFields.includes('Departments / Services'));

        // 10. Zero duplicate users or clinics were created!
        assert.equal(db.users.length, initialUserCount);
        assert.equal(db.clinics.length, initialClinicCount);
    } finally {
        server.close();
        User.findById = originals.userFindById;
        User.findOne = originals.userFindOne;
        User.findByMobile = originals.userFindByMobile;
        User.findByIdAndUpdate = originals.userUpdate;
        User.create = originals.userCreate;
        Dentist.findById = originals.dentistFindById;
        Dentist.findOne = originals.dentistFindOne;
        Clinic.findOne = originals.clinicFindOne;
        Clinic.create = originals.clinicCreate;
        supabaseAdmin.from = originals.sbFrom;
        otpStoreService.verifyOtp = originals.otpVerify;
    }
});
