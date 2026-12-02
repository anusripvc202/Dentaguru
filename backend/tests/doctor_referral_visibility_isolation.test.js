const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-doctor-referral-isolation';

const { getJwtSecret } = require('../src/config/secrets');
const Schemas = require('../src/models/Schemas');
const referralController = require('../src/controllers/referralController');
const app = require('../src/app');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        status(code) {
            this.statusCode = code;
            return this;
        },
        json(payload) {
            this.body = payload;
            return this;
        }
    };
}

function makeAuthReq({ user, query = {}, params = {}, body = {}, headers = {} }) {
    const token = user
        ? jwt.sign({ id: user.id, role: user.role, email: user.email }, getJwtSecret())
        : null;
    return {
        user: user || undefined,
        query,
        params,
        body,
        headers: {
            ...(token ? { authorization: `Bearer ${token}` } : {}),
            ...headers
        }
    };
}

function signToken(user) {
    return jwt.sign({ id: user.id, role: user.role, email: user.email }, getJwtSecret());
}

async function httpJson(baseUrl, method, path, { token = null, body = null } = {}) {
    const headers = { 'Content-Type': 'application/json' };
    if (token) headers['Authorization'] = `Bearer ${token}`;
    const res = await fetch(`${baseUrl}${path}`, {
        method,
        headers,
        body: body ? JSON.stringify(body) : undefined
    });
    let json = null;
    try {
        json = await res.json();
    } catch (_) {
        json = null;
    }
    return { status: res.status, body: json };
}

test('Doctor Referral Visibility Isolation across 3 Doctors (Dr. Niharika, Dr. Kumar, Dr. Priya)', async () => {
    // Seed isolated in-memory test fixtures (zero production or staging DB mutations)
    const usersById = new Map();
    const dentistsById = new Map();
    const clinicsById = new Map();
    const referrals = [];
    const notifications = [];

    const drNiharikaUser = { id: 'usr-doc-niharika', name: 'Dr. Niharika', phone: '9381194774', email: 'niharika@gshealth.test', role: 'DOCTOR', status: 'ACTIVE' };
    const drKumarUser = { id: 'usr-doc-kumar', name: 'Dr. Kumar', phone: '9381194775', email: 'kumar@gshealth.test', role: 'DOCTOR', status: 'ACTIVE' };
    const drPriyaUser = { id: 'usr-doc-priya', name: 'Dr. Priya', phone: '9381194776', email: 'priya@gshealth.test', role: 'DOCTOR', status: 'ACTIVE' };
    const referringDocUser = { id: 'usr-doc-referrer', name: 'Dr. Arjun Menon', phone: '9000011111', email: 'arjun@gshealth.test', role: 'DOCTOR', status: 'ACTIVE' };
    const referringClinicUser = { id: 'usr-clinic-referrer', name: 'Sunrise Heart Clinic', phone: '9000022222', email: 'sunrise@gshealth.test', role: 'Clinic', status: 'ACTIVE' };
    const referringPatientUser = { id: 'usr-pat-referrer', name: 'Suresh Reddy', phone: '9000033333', email: 'suresh@gshealth.test', role: 'Patient', status: 'ACTIVE' };
    const patKarthikaUser = { id: 'pat-karthika', name: 'Karthika', phone: '9492245321', email: 'karthika@gshealth.test', role: 'Patient', status: 'ACTIVE' };
    const patRameshUser = { id: 'pat-ramesh', name: 'Ramesh', phone: '9848011223', email: 'ramesh@gshealth.test', role: 'Patient', status: 'ACTIVE' };
    const patMeeraUser = { id: 'pat-meera', name: 'Meera', phone: '9848044556', email: 'meera@gshealth.test', role: 'Patient', status: 'ACTIVE' };
    const adminUser = { id: 'usr-admin-1', name: 'Main Admin', phone: '9000099999', email: 'admin@gshealth.test', role: 'Admin', status: 'ACTIVE' };

    for (const u of [drNiharikaUser, drKumarUser, drPriyaUser, referringDocUser, referringClinicUser, referringPatientUser, patKarthikaUser, patRameshUser, patMeeraUser, adminUser]) {
        usersById.set(u.id, u);
    }

    const drNiharika = { id: 'dent-niharika', user_id: drNiharikaUser.id, speciality: 'Neurology', specialty: 'Neurology', phone: drNiharikaUser.phone, users: drNiharikaUser, status: 'Available' };
    const drKumar = { id: 'dent-kumar', user_id: drKumarUser.id, speciality: 'Cardiology', specialty: 'Cardiology', phone: drKumarUser.phone, users: drKumarUser, status: 'Available' };
    const drPriya = { id: 'dent-priya', user_id: drPriyaUser.id, speciality: 'Dermatology', specialty: 'Dermatology', phone: drPriyaUser.phone, users: drPriyaUser, status: 'Available' };
    const referringDoc = { id: 'dent-referrer', user_id: referringDocUser.id, speciality: 'General Medicine', specialty: 'General Medicine', phone: referringDocUser.phone, users: referringDocUser, status: 'Available' };

    for (const d of [drNiharika, drKumar, drPriya, referringDoc]) {
        dentistsById.set(d.id, d);
    }

    const refClinic = { id: 'clinic-sunrise', user_id: referringClinicUser.id, clinic_name: 'Sunrise Heart Clinic', phone: referringClinicUser.phone, users: referringClinicUser };
    clinicsById.set(refClinic.id, refClinic);

    // 3 referrals — one strictly per specialist doctor
    const refKarthika = {
        id: 'ref-karthika-neuro',
        referral_code: 'REF-0BFDB584',
        referrer_patient_id: referringDocUser.id,
        referrer_id: referringDocUser.id,
        referred_patient_id: 'pat-karthika',
        referred_patient_name: 'Karthika',
        referred_patient_mobile: '9492245321',
        required_specialist: 'Neurology',
        clinical_complaint: 'Specialist referral consultation requested',
        doctor_id: drNiharika.id,
        assigned_doctor_id: drNiharika.id,
        status: 'Pending',
        referral_date: '2026-11-29T10:00:00.000Z',
        created_at: '2026-11-29T10:00:00.000Z'
    };
    const refRamesh = {
        id: 'ref-ramesh-cardio',
        referral_code: 'REF-CARDIO01',
        referrer_patient_id: referringClinicUser.id,
        referrer_id: referringClinicUser.id,
        referred_patient_id: 'pat-ramesh',
        referred_patient_name: 'Ramesh',
        referred_patient_mobile: '9848011223',
        required_specialist: 'Cardiology',
        clinical_complaint: 'Chest pain evaluation',
        doctor_id: drKumar.id,
        assigned_doctor_id: drKumar.id,
        status: 'Pending',
        referral_date: '2026-11-30T11:00:00.000Z',
        created_at: '2026-11-30T11:00:00.000Z'
    };
    const refMeera = {
        id: 'ref-meera-derm',
        referral_code: 'REF-DERM0001',
        referrer_patient_id: referringPatientUser.id,
        referrer_id: referringPatientUser.id,
        referred_patient_id: 'pat-meera',
        referred_patient_name: 'Meera',
        referred_patient_mobile: '9848044556',
        required_specialist: 'Dermatology',
        clinical_complaint: 'Persistent skin rash',
        doctor_id: drPriya.id,
        assigned_doctor_id: drPriya.id,
        status: 'Accepted',
        referral_date: '2026-12-01T12:00:00.000Z',
        created_at: '2026-12-01T12:00:00.000Z'
    };
    referrals.push(refKarthika, refRamesh, refMeera);

    // Save originals to restore cleanly after test
    const origUserFindById = Schemas.User.findById;
    const origUserFindOne = Schemas.User.findOne;
    const origDentistFindById = Schemas.Dentist.findById;
    const origDentistFindOne = Schemas.Dentist.findOne;
    const origClinicFindById = Schemas.Clinic.findById;
    const origClinicFindOne = Schemas.Clinic.findOne;
    const origReferralFind = Schemas.Referral.find;
    const origReferralFindById = Schemas.Referral.findById;
    const origReferralFindByIdAndUpdate = Schemas.Referral.findByIdAndUpdate;
    const origNotificationCreate = Schemas.Notification.create;

    try {
        Schemas.User.findById = async (id) => usersById.get(String(id || '').trim()) || null;
        Schemas.User.findOne = async (q = {}) => {
            for (const u of usersById.values()) {
                if (q.phone && u.phone === q.phone) return u;
                if (q.email && u.email === q.email) return u;
            }
            return null;
        };
        Schemas.Dentist.findById = async (id) => dentistsById.get(String(id || '').trim()) || null;
        Schemas.Dentist.findOne = async (q = {}) => {
            for (const d of dentistsById.values()) {
                if (q.user_id && d.user_id === q.user_id) return d;
                if (q.id && d.id === q.id) return d;
            }
            return null;
        };
        Schemas.Clinic.findById = async (id) => clinicsById.get(String(id || '').trim()) || null;
        Schemas.Clinic.findOne = async (q = {}) => {
            for (const c of clinicsById.values()) {
                if (q.user_id && c.user_id === q.user_id) return c;
                if (q.id && c.id === q.id) return c;
            }
            return null;
        };
        Schemas.Referral.find = async (query = {}) => {
            if (!query || Object.keys(query).length === 0) return [...referrals];
            const docIdRaw = query.doctor_id || query.assigned_doctor_id;
            if (docIdRaw) {
                const list = Array.isArray(docIdRaw.$in) ? docIdRaw.$in : [docIdRaw];
                return referrals.filter(r => list.includes(r.doctor_id) || list.includes(r.assigned_doctor_id));
            }
            return [...referrals];
        };
        Schemas.Referral.findById = async (id) => referrals.find(r => r.id === id) || null;
        Schemas.Referral.findByIdAndUpdate = async (id, patch) => {
            const idx = referrals.findIndex(r => r.id === id);
            if (idx === -1) return null;
            referrals[idx] = { ...referrals[idx], ...patch };
            return referrals[idx];
        };
        Schemas.Notification.create = async (payload) => {
            notifications.push(payload);
            return { id: `notif-${notifications.length}`, ...payload };
        };

        // 1. Dr. Niharika sees ONLY Karthika (Neurology) + complete referrer details
        {
            const res = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: drNiharikaUser }), res);
            assert.equal(res.statusCode, 200);
            assert.equal(res.body.count, 1);
            assert.equal(res.body.totalCount, 1);
            assert.equal(res.body.referrals[0].referredPatientName, 'Karthika');
            assert.equal(res.body.referrals[0].requiredSpecialist, 'Neurology');
            assert.equal(res.body.referrals[0].receivingSpecialistDoctorId, drNiharika.id);
            assert.equal(res.body.referrals[0].referrerName, 'Dr. Arjun Menon');
            assert.equal(res.body.referrals[0].referrerPhone, '9000011111');
            assert.equal(res.body.referrals[0].referrerType, 'Doctor');
            assert.equal(res.body.referrals[0].displayReferralId, 'REF-0BFDB584');
        }

        // 2. Dr. Kumar sees ONLY Ramesh (Cardiology) — NEVER Karthika or Meera
        {
            const res = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: drKumarUser }), res);
            assert.equal(res.statusCode, 200);
            assert.equal(res.body.count, 1);
            assert.equal(res.body.referrals[0].referredPatientName, 'Ramesh');
            assert.equal(res.body.referrals[0].requiredSpecialist, 'Cardiology');
            assert.equal(res.body.referrals[0].referrerName, 'Sunrise Heart Clinic');
            assert.equal(res.body.referrals[0].referrerType, 'Clinic');
        }

        // 3. Dr. Priya sees ONLY Meera (Dermatology) — NEVER Karthika or Ramesh
        {
            const res = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: drPriyaUser }), res);
            assert.equal(res.statusCode, 200);
            assert.equal(res.body.count, 1);
            assert.equal(res.body.referrals[0].referredPatientName, 'Meera');
            assert.equal(res.body.referrals[0].requiredSpecialist, 'Dermatology');
            assert.equal(res.body.referrals[0].referrerName, 'Suresh Reddy');
            assert.equal(res.body.referrals[0].referrerType, 'Patient');
        }

        // 4. Referring doctor (Dr. Arjun Menon) who referred Karthika to Dr. Niharika sees 0 incoming referrals
        {
            const res = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: referringDocUser }), res);
            assert.equal(res.statusCode, 200);
            assert.equal(res.body.count, 0);
            assert.deepEqual(res.body.referrals, []);
        }

        // 5. Recent Referrals (limit=2), View All, Search & Status Filters remain strictly doctor-scoped
        {
            const recentRes = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: drNiharikaUser, query: { limit: '2' } }), recentRes);
            assert.equal(recentRes.statusCode, 200);
            assert.equal(recentRes.body.referrals.length, 1);
            assert.equal(recentRes.body.referrals[0].referredPatientName, 'Karthika');

            // Searching for another doctor's patient ("Karthika") as Dr. Kumar returns 0
            const crossSearchRes = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: drKumarUser, query: { search: 'Karthika' } }), crossSearchRes);
            assert.equal(crossSearchRes.statusCode, 200);
            assert.equal(crossSearchRes.body.count, 0);

            // Filtering by status on Dr. Priya returns Meera for Accepted and 0 for Pending
            const statusAccepted = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: drPriyaUser, query: { status: 'Accepted' } }), statusAccepted);
            assert.equal(statusAccepted.body.count, 1);
            const statusPending = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: drPriyaUser, query: { status: 'Pending' } }), statusPending);
            assert.equal(statusPending.body.count, 0);
        }

        // 6. Direct API spoofing & unauthorized access attempts are BLOCKED (401 / 403)
        {
            // Unauthenticated -> 401
            const unauthRes = createMockRes();
            await referralController.getDoctorReferrals(makeAuthReq({ user: null }), unauthRes);
            assert.equal(unauthRes.statusCode, 401);

            // Dr. Kumar passing ?doctorId=<Dr. Niharika> -> 403
            const spoofListRes = createMockRes();
            await referralController.getDoctorReferrals(
                makeAuthReq({ user: drKumarUser, query: { doctorId: drNiharika.id } }),
                spoofListRes
            );
            assert.equal(spoofListRes.statusCode, 403);

            // Dr. Priya requesting Karthika's individual referral details -> 403
            const spoofDetailRes = createMockRes();
            await referralController.getReferralById(
                makeAuthReq({ user: drPriyaUser, params: { referralId: refKarthika.id }, query: { scope: 'received' } }),
                spoofDetailRes
            );
            assert.equal(spoofDetailRes.statusCode, 403);

            // Dr. Niharika requesting Karthika's individual referral details -> 200
            const okDetailRes = createMockRes();
            await referralController.getReferralById(
                makeAuthReq({ user: drNiharikaUser, params: { referralId: refKarthika.id }, query: { scope: 'received' } }),
                okDetailRes
            );
            assert.equal(okDetailRes.statusCode, 200);
            assert.equal(okDetailRes.body.referral.referredPatientName, 'Karthika');

            // Dr. Kumar attempting to accept Dr. Niharika's referral -> 403
            const spoofAcceptRes = createMockRes();
            await referralController.acceptReferral(
                makeAuthReq({ user: drKumarUser, params: { referralId: refKarthika.id }, body: {} }),
                spoofAcceptRes
            );
            assert.equal(spoofAcceptRes.statusCode, 403);
        }

        // 7. Admin retains authorized access to all 3 referrals
        {
            const adminRes = createMockRes();
            await referralController.getAllReferralsAdmin(makeAuthReq({ user: adminUser }), adminRes);
            assert.equal(adminRes.statusCode, 200);
            assert.equal(adminRes.body.totalCount, 3);
            const names = adminRes.body.referrals.map(r => r.referredPatientName).sort();
            assert.deepEqual(names, ['Karthika', 'Meera', 'Ramesh']);
        }
    } finally {
        Schemas.User.findById = origUserFindById;
        Schemas.User.findOne = origUserFindOne;
        Schemas.Dentist.findById = origDentistFindById;
        Schemas.Dentist.findOne = origDentistFindOne;
        Schemas.Clinic.findById = origClinicFindById;
        Schemas.Clinic.findOne = origClinicFindOne;
        Schemas.Referral.find = origReferralFind;
        Schemas.Referral.findById = origReferralFindById;
        Schemas.Referral.findByIdAndUpdate = origReferralFindByIdAndUpdate;
        Schemas.Notification.create = origNotificationCreate;
    }
});

test('End-to-End Real Express HTTP API Verification: Referral Creation -> Receiving Doctor Isolation -> Accept/Decline RBAC across 3 Doctors', async () => {
    const usersById = new Map();
    const dentistsById = new Map();
    const clinicsById = new Map();
    const appointments = [];
    const referrals = [];
    const notifications = [];
    const problemRequests = [];

    const drNiharikaUser = { id: 'http-usr-niharika', name: 'Dr. Niharika', phone: '9381194774', email: 'niharika@http.test', role: 'DOCTOR', status: 'ACTIVE' };
    const drKumarUser = { id: 'http-usr-kumar', name: 'Dr. Kumar', phone: '9381194775', email: 'kumar@http.test', role: 'DOCTOR', status: 'ACTIVE' };
    const drPriyaUser = { id: 'http-usr-priya', name: 'Dr. Priya', phone: '9381194776', email: 'priya@http.test', role: 'DOCTOR', status: 'ACTIVE' };
    const drArjunUser = { id: 'http-usr-arjun', name: 'Dr. Arjun Menon', phone: '9000011111', email: 'arjun@http.test', role: 'DOCTOR', status: 'ACTIVE' };
    const patKarthikaUser = { id: 'http-pat-karthika', name: 'Karthika', phone: '9492245321', email: 'karthika@http.test', role: 'Patient', status: 'ACTIVE' };
    const patRameshUser = { id: 'http-pat-ramesh', name: 'Ramesh', phone: '9848011223', email: 'ramesh@http.test', role: 'Patient', status: 'ACTIVE' };
    const patMeeraUser = { id: 'http-pat-meera', name: 'Meera', phone: '9848044556', email: 'meera@http.test', role: 'Patient', status: 'ACTIVE' };
    const adminUser = { id: 'http-usr-admin', name: 'Admin User', phone: '9000099999', email: 'admin@http.test', role: 'Admin', status: 'ACTIVE' };

    for (const u of [drNiharikaUser, drKumarUser, drPriyaUser, drArjunUser, patKarthikaUser, patRameshUser, patMeeraUser, adminUser]) {
        usersById.set(u.id, u);
    }

    const drNiharika = { id: 'http-dent-niharika', user_id: drNiharikaUser.id, speciality: 'Neurology', specialty: 'Neurology', phone: drNiharikaUser.phone, users: drNiharikaUser, status: 'Available' };
    const drKumar = { id: 'http-dent-kumar', user_id: drKumarUser.id, speciality: 'Cardiology', specialty: 'Cardiology', phone: drKumarUser.phone, users: drKumarUser, status: 'Available' };
    const drPriya = { id: 'http-dent-priya', user_id: drPriyaUser.id, speciality: 'Dermatology', specialty: 'Dermatology', phone: drPriyaUser.phone, users: drPriyaUser, status: 'Available' };
    const drArjun = { id: 'http-dent-arjun', user_id: drArjunUser.id, speciality: 'General Medicine', specialty: 'General Medicine', phone: drArjunUser.phone, users: drArjunUser, status: 'Available' };

    for (const d of [drNiharika, drKumar, drPriya, drArjun]) {
        dentistsById.set(d.id, d);
    }

    // Dr. Arjun has an existing care relationship with Karthika, Ramesh, Meera (so he can refer them)
    appointments.push(
        { id: 'appt-1', dentist_id: drArjun.id, patient_id: patKarthikaUser.id, patient_phone: patKarthikaUser.phone, status: 'CONFIRMED' },
        { id: 'appt-2', dentist_id: drArjun.id, patient_id: patRameshUser.id, patient_phone: patRameshUser.phone, status: 'CONFIRMED' },
        { id: 'appt-3', dentist_id: drArjun.id, patient_id: patMeeraUser.id, patient_phone: patMeeraUser.phone, status: 'CONFIRMED' }
    );

    // One problem request assigned strictly to Dr. Niharika
    problemRequests.push({
        id: 'prob-req-niharika-1',
        patient_id: patKarthikaUser.id,
        patient_name: 'Karthika',
        patient_phone: patKarthikaUser.phone,
        suggested_dentist_id: drNiharika.id,
        status: 'SUGGESTED'
    });

    const orig = {
        UserFind: Schemas.User.find,
        UserFindById: Schemas.User.findById,
        UserFindOne: Schemas.User.findOne,
        DentistFindById: Schemas.Dentist.findById,
        DentistFindOne: Schemas.Dentist.findOne,
        ClinicFindById: Schemas.Clinic.findById,
        ClinicFindOne: Schemas.Clinic.findOne,
        AppointmentFind: Schemas.Appointment.find,
        AppointmentCreate: Schemas.Appointment.create,
        ReferralFind: Schemas.Referral.find,
        ReferralFindById: Schemas.Referral.findById,
        ReferralCreate: Schemas.Referral.create,
        ReferralFindByIdAndUpdate: Schemas.Referral.findByIdAndUpdate,
        ReferralCheckDuplicate: Schemas.Referral.checkDuplicate,
        NotificationCreate: Schemas.Notification.create,
        ProblemReqFind: Schemas.PatientProblemRequest.find,
        ProblemReqFindById: Schemas.PatientProblemRequest.findById,
    };

    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const port = server.address().port;
    const baseUrl = `http://127.0.0.1:${port}`;

    try {
        Schemas.User.find = async () => Array.from(usersById.values());
        Schemas.User.findById = async (id) => usersById.get(String(id || '').trim()) || null;
        Schemas.User.findOne = async (q = {}) => {
            if (Array.isArray(q.$or)) {
                for (const cond of q.$or) {
                    const hit = await Schemas.User.findOne(cond);
                    if (hit) return hit;
                }
                return null;
            }
            for (const u of usersById.values()) {
                if ((q.id || q._id) && u.id === (q.id || q._id)) return u;
                if (q.phone && u.phone === q.phone) return u;
                if (q.email && u.email.toLowerCase() === String(q.email).toLowerCase()) return u;
                if (q.name && u.name === q.name) return u;
            }
            return null;
        };
        Schemas.Dentist.findById = async (id) => dentistsById.get(String(id || '').trim()) || null;
        Schemas.Dentist.findOne = async (q = {}) => {
            if (Array.isArray(q.$or)) {
                for (const cond of q.$or) {
                    const hit = await Schemas.Dentist.findOne(cond);
                    if (hit) return hit;
                }
                return null;
            }
            for (const d of dentistsById.values()) {
                if (q.user_id && d.user_id === q.user_id) return d;
                if ((q.id || q._id) && d.id === (q.id || q._id)) return d;
            }
            return null;
        };
        Schemas.Clinic.findById = async (id) => clinicsById.get(String(id || '').trim()) || null;
        Schemas.Clinic.findOne = async () => null;
        Schemas.Appointment.find = async (q = {}) => {
            if (q && q.dentist_id) {
                const allowed = Array.isArray(q.dentist_id.$in) ? q.dentist_id.$in : [q.dentist_id];
                return appointments.filter(a => allowed.includes(a.dentist_id));
            }
            return [...appointments];
        };
        Schemas.Appointment.create = async (payload) => {
            const rec = { id: `appt-created-${appointments.length + 1}`, ...payload };
            appointments.push(rec);
            return rec;
        };
        Schemas.Referral.checkDuplicate = async () => null;
        Schemas.Referral.create = async (payload) => {
            const rec = {
                id: `http-ref-${referrals.length + 1}`,
                created_at: new Date().toISOString(),
                ...payload
            };
            referrals.push(rec);
            return rec;
        };
        Schemas.Referral.find = async (q = {}) => {
            if (!q || Object.keys(q).length === 0) return [...referrals];
            const docIdRaw = q.doctor_id || q.assigned_doctor_id;
            if (docIdRaw) {
                const list = Array.isArray(docIdRaw.$in) ? docIdRaw.$in : [docIdRaw];
                return referrals.filter(r => list.includes(r.doctor_id) || list.includes(r.assigned_doctor_id));
            }
            return [...referrals];
        };
        Schemas.Referral.findById = async (id) => referrals.find(r => r.id === id) || null;
        Schemas.Referral.findByIdAndUpdate = async (id, patch) => {
            const idx = referrals.findIndex(r => r.id === id);
            if (idx === -1) return null;
            referrals[idx] = { ...referrals[idx], ...patch };
            return referrals[idx];
        };
        Schemas.Notification.create = async (payload) => {
            const rec = { id: `http-notif-${notifications.length + 1}`, ...payload };
            notifications.push(rec);
            return rec;
        };
        Schemas.PatientProblemRequest.find = async (q = {}) => {
            if (q && q.suggested_dentist_id) {
                const list = Array.isArray(q.suggested_dentist_id.$in) ? q.suggested_dentist_id.$in : [q.suggested_dentist_id];
                return problemRequests.filter(p => list.includes(p.suggested_dentist_id));
            }
            return [...problemRequests];
        };
        Schemas.PatientProblemRequest.findById = async (id) => problemRequests.find(p => p.id === id) || null;

        const tokenNiharika = signToken(drNiharikaUser);
        const tokenKumar = signToken(drKumarUser);
        const tokenPriya = signToken(drPriyaUser);
        const tokenArjun = signToken(drArjunUser);
        const tokenAdmin = signToken(adminUser);

        // STEP 1: Create 3 referrals via real HTTP POST /api/v1/referrals
        // 1a. Dr. Arjun refers Karthika TO Dr. Niharika (Neurology) using receivingSpecialistDoctorId alias
        const createKarthika = await httpJson(baseUrl, 'POST', '/api/v1/referrals', {
            token: tokenArjun,
            body: {
                referredPatientId: patKarthikaUser.id,
                referredPatientName: 'Karthika',
                referredPatientMobile: '9492245321',
                referredPatientAge: '29',
                referredPatientGender: 'Female',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500081',
                referredPatientLocation: 'Madhapur',
                requiredSpecialist: 'Neurology',
                clinicalComplaint: 'Frequent migraines — neurology evaluation needed',
                receivingSpecialistDoctorId: drNiharika.id
            }
        });
        assert.equal(createKarthika.status, 201);
        const karthikaRefId = createKarthika.body.referral.id;
        assert.equal(createKarthika.body.referral.receivingSpecialistDoctorId, drNiharika.id);
        assert.equal(createKarthika.body.referral.referrerName, 'Dr. Arjun Menon');
        assert.equal(createKarthika.body.referral.referrerPhone, '9000011111');
        assert.equal(createKarthika.body.referral.referrerType, 'Doctor');

        // Verify raw DB saved fields unambiguously distinguish referrer vs receiving doctor
        const rawKarthika = referrals.find(r => r.id === karthikaRefId);
        assert.equal(rawKarthika.doctor_id, drNiharika.id);
        assert.equal(rawKarthika.assigned_doctor_id, drNiharika.id);
        assert.equal(rawKarthika.referrer_patient_id, drArjunUser.id);
        assert.notEqual(rawKarthika.doctor_id, rawKarthika.referrer_patient_id);

        // Verify NEW_REFERRAL doctor notification went ONLY to Dr. Niharika — NOT Kumar or Priya
        const doctorNewRefNotifs = notifications.filter(
            n => n.referral_id === karthikaRefId && n.recipient_role === 'Dentist' && n.type === 'NEW_REFERRAL'
        );
        assert.equal(doctorNewRefNotifs.length, 1);
        assert.equal(doctorNewRefNotifs[0].recipient_id, drNiharikaUser.id);

        // 1b. Dr. Arjun refers Ramesh TO Dr. Kumar (Cardiology)
        const createRamesh = await httpJson(baseUrl, 'POST', '/api/v1/referrals', {
            token: tokenArjun,
            body: {
                referredPatientId: patRameshUser.id,
                referredPatientName: 'Ramesh',
                referredPatientMobile: '9848011223',
                referredPatientAge: '45',
                referredPatientGender: 'Male',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500081',
                referredPatientLocation: 'Gachibowli',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'ECG abnormalities',
                doctorId: drKumar.id
            }
        });
        assert.equal(createRamesh.status, 201);

        // 1c. Dr. Arjun refers Meera TO Dr. Priya (Dermatology)
        const createMeera = await httpJson(baseUrl, 'POST', '/api/v1/referrals', {
            token: tokenArjun,
            body: {
                referredPatientId: patMeeraUser.id,
                referredPatientName: 'Meera',
                referredPatientMobile: '9848044556',
                referredPatientAge: '34',
                referredPatientGender: 'Female',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500081',
                referredPatientLocation: 'Kondapur',
                requiredSpecialist: 'Dermatology',
                clinicalComplaint: 'Chronic dermatitis',
                doctorId: drPriya.id
            }
        });
        assert.equal(createMeera.status, 201);

        // STEP 2: Login as Dr. Niharika -> Karthika appears (and ONLY Karthika)
        const niharikaList = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenNiharika });
        assert.equal(niharikaList.status, 200);
        assert.equal(niharikaList.body.count, 1);
        assert.equal(niharikaList.body.referrals[0].referredPatientName, 'Karthika');

        const niharikaReceived = await httpJson(baseUrl, 'GET', '/api/v1/referrals/received?limit=5', { token: tokenNiharika });
        assert.equal(niharikaReceived.status, 200);
        assert.equal(niharikaReceived.body.count, 1);
        assert.equal(niharikaReceived.body.referrals[0].id, karthikaRefId);

        // STEP 3: Login as Dr. Kumar -> Karthika does NOT appear (ONLY Ramesh)
        const kumarList = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenKumar });
        assert.equal(kumarList.status, 200);
        assert.equal(kumarList.body.count, 1);
        assert.equal(kumarList.body.referrals[0].referredPatientName, 'Ramesh');
        assert.equal(kumarList.body.referrals.some(r => r.referredPatientName === 'Karthika'), false);

        // STEP 4: Login as Dr. Priya -> Karthika does NOT appear (ONLY Meera)
        const priyaList = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenPriya });
        assert.equal(priyaList.status, 200);
        assert.equal(priyaList.body.count, 1);
        assert.equal(priyaList.body.referrals[0].referredPatientName, 'Meera');
        assert.equal(priyaList.body.referrals.some(r => r.referredPatientName === 'Karthika'), false);

        // Referring Doctor (Dr. Arjun) sees 0 incoming referrals
        const arjunIncoming = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenArjun });
        assert.equal(arjunIncoming.status, 200);
        assert.equal(arjunIncoming.body.count, 0);

        // STEP 5: Direct API access by another doctor -> 403 Access Denied
        const kumarSpoofQuery = await httpJson(baseUrl, 'GET', `/api/v1/referrals/doctor?doctorId=${drNiharika.id}`, { token: tokenKumar });
        assert.equal(kumarSpoofQuery.status, 403);

        const kumarDirectGet = await httpJson(baseUrl, 'GET', `/api/v1/referrals/${karthikaRefId}`, { token: tokenKumar });
        assert.equal(kumarDirectGet.status, 403);

        const priyaDirectGet = await httpJson(baseUrl, 'GET', `/api/v1/referrals/${karthikaRefId}?scope=received`, { token: tokenPriya });
        assert.equal(priyaDirectGet.status, 403);

        const arjunReceivedScopeGet = await httpJson(baseUrl, 'GET', `/api/v1/referrals/${karthikaRefId}?scope=received`, { token: tokenArjun });
        assert.equal(arjunReceivedScopeGet.status, 403);

        const niharikaDirectGet = await httpJson(baseUrl, 'GET', `/api/v1/referrals/${karthikaRefId}?scope=received`, { token: tokenNiharika });
        assert.equal(niharikaDirectGet.status, 200);
        assert.equal(niharikaDirectGet.body.referral.referredPatientName, 'Karthika');

        // STEP 6: Accept / Decline / Status permissions -> ONLY Dr. Niharika allowed; Kumar, Priya, AND Referring Doctor get 403
        const kumarAccept = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${karthikaRefId}/accept`, { token: tokenKumar, body: {} });
        assert.equal(kumarAccept.status, 403);

        const priyaReject = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${karthikaRefId}/reject`, { token: tokenPriya, body: { reason: 'Not mine' } });
        assert.equal(priyaReject.status, 403);

        const arjunStatus = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${karthikaRefId}/status`, { token: tokenArjun, body: { status: 'Accepted' } });
        assert.equal(arjunStatus.status, 403);

        const niharikaAccept = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${karthikaRefId}/accept`, { token: tokenNiharika, body: { confirmedTimeSlot: '10:30 AM' } });
        assert.equal(niharikaAccept.status, 200);
        assert.equal(niharikaAccept.body.referral.status, 'Accepted');

        // STEP 7: Problem requests assigned to Dr. Niharika cannot be viewed or accepted by Dr. Kumar
        const kumarProbListSpoof = await httpJson(baseUrl, 'GET', `/api/v1/dentist/problem-requests?dentistId=${drNiharika.id}`, { token: tokenKumar });
        assert.equal(kumarProbListSpoof.status, 403);

        const kumarProbAccept = await httpJson(baseUrl, 'PATCH', `/api/v1/problem-requests/prob-req-niharika-1/accept`, { token: tokenKumar, body: { timeSlot: '11:00 AM' } });
        assert.equal(kumarProbAccept.status, 403);

        // STEP 8: Admin retains authorized access to all 3 referrals; doctors cannot access /referrals/all
        const docAdminBlock = await httpJson(baseUrl, 'GET', '/api/v1/referrals/all', { token: tokenKumar });
        assert.equal(docAdminBlock.status, 403);

        const adminAll = await httpJson(baseUrl, 'GET', '/api/v1/referrals/all', { token: tokenAdmin });
        assert.equal(adminAll.status, 200);
        assert.equal(adminAll.body.totalCount, 3);
    } finally {
        await new Promise((resolve) => server.close(resolve));
        Schemas.User.find = orig.UserFind;
        Schemas.User.findById = orig.UserFindById;
        Schemas.User.findOne = orig.UserFindOne;
        Schemas.Dentist.findById = orig.DentistFindById;
        Schemas.Dentist.findOne = orig.DentistFindOne;
        Schemas.Clinic.findById = orig.ClinicFindById;
        Schemas.Clinic.findOne = orig.ClinicFindOne;
        Schemas.Appointment.find = orig.AppointmentFind;
        Schemas.Appointment.create = orig.AppointmentCreate;
        Schemas.Referral.find = orig.ReferralFind;
        Schemas.Referral.findById = orig.ReferralFindById;
        Schemas.Referral.create = orig.ReferralCreate;
        Schemas.Referral.findByIdAndUpdate = orig.ReferralFindByIdAndUpdate;
        Schemas.Referral.checkDuplicate = orig.ReferralCheckDuplicate;
        Schemas.Notification.create = orig.NotificationCreate;
        Schemas.PatientProblemRequest.find = orig.ProblemReqFind;
        Schemas.PatientProblemRequest.findById = orig.ProblemReqFindById;
    }
});
