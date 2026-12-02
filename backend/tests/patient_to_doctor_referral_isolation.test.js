const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-patient-to-doctor-isolation';

const { getJwtSecret } = require('../src/config/secrets');
const Schemas = require('../src/models/Schemas');
const app = require('../src/app');

function signToken(user, secret = getJwtSecret()) {
    return jwt.sign({ id: user.id, role: user.role, email: user.email }, secret);
}

async function httpJson(baseUrl, method, path, { token = null, headers = {}, body = null } = {}) {
    const reqHeaders = { 'Content-Type': 'application/json', ...headers };
    if (token) reqHeaders['Authorization'] = `Bearer ${token}`;
    const res = await fetch(`${baseUrl}${path}`, {
        method,
        headers: reqHeaders,
        body: body ? JSON.stringify(body) : undefined
    });
    let json = null;
    try {
        json = await res.json();
    } catch (_) {
        json = null;
    }
    return { status: res.status, headers: res.headers, body: json };
}

test('Patient-to-Doctor Referral Isolation: Patient Anu -> Another Patient (Kiran) -> Dr. Sri vs Dr. Ravi vs Dr. Kumar + Admin', async () => {
    const usersById = new Map();
    const dentistsById = new Map();
    const referrals = [];
    const notifications = [];
    const appointments = [];

    // Referring Patient: Anu
    const anuUser = {
        id: 'pat-anu-001',
        name: 'Anu',
        phone: '9876501111',
        email: 'anu@gshealth.test',
        role: 'Patient',
        status: 'ACTIVE'
    };
    // Referred Patient: Kiran ("Another Patient")
    const kiranUser = {
        id: 'pat-kiran-002',
        name: 'Kiran',
        phone: '9876502222',
        email: 'kiran@gshealth.test',
        role: 'Patient',
        status: 'ACTIVE'
    };
    // Another unrelated Patient (for spoof test)
    const otherPatientUser = {
        id: 'pat-other-003',
        name: 'Other Patient',
        phone: '9876503333',
        email: 'other@gshealth.test',
        role: 'Patient',
        status: 'ACTIVE'
    };

    // 3 Doctor accounts: Dr. Sri (receiving), Dr. Ravi (unrelated), Dr. Kumar (unrelated)
    const drSriUser = { id: 'usr-dr-sri', name: 'Dr. Sri', phone: '8985732916', email: 'sri@gshealth.test', role: 'DOCTOR', status: 'ACTIVE' };
    const drRaviUser = { id: 'usr-dr-ravi', name: 'Dr. Ravi', phone: '8985732917', email: 'ravi@gshealth.test', role: 'Dentist', status: 'ACTIVE' };
    const drKumarUser = { id: 'usr-dr-kumar', name: 'Dr. Kumar', phone: '8985732918', email: 'kumar@gshealth.test', role: 'Dentist', status: 'ACTIVE' };
    const adminUser = { id: 'usr-admin-main', name: 'Main Admin', phone: '9000099999', email: 'admin@gshealth.test', role: 'Admin', status: 'ACTIVE' };

    for (const u of [anuUser, kiranUser, otherPatientUser, drSriUser, drRaviUser, drKumarUser, adminUser]) {
        usersById.set(u.id, u);
    }

    const drSri = { id: 'dent-dr-sri', user_id: drSriUser.id, speciality: 'Neurology', specialty: 'Neurology', phone: drSriUser.phone, users: drSriUser, status: 'Available' };
    const drRavi = { id: 'dent-dr-ravi', user_id: drRaviUser.id, speciality: 'Neurology', specialty: 'Neurology', phone: drRaviUser.phone, users: drRaviUser, status: 'Available' };
    const drKumar = { id: 'dent-dr-kumar', user_id: drKumarUser.id, speciality: 'Cardiology', specialty: 'Cardiology', phone: drKumarUser.phone, users: drKumarUser, status: 'Available' };

    for (const d of [drSri, drRavi, drKumar]) {
        dentistsById.set(d.id, d);
    }

    const orig = {
        UserFind: Schemas.User.find,
        UserFindById: Schemas.User.findById,
        UserFindOne: Schemas.User.findOne,
        DentistFindById: Schemas.Dentist.findById,
        DentistFindOne: Schemas.Dentist.findOne,
        ClinicFindById: Schemas.Clinic.findById,
        ClinicFindOne: Schemas.Clinic.findOne,
        AppointmentCreate: Schemas.Appointment.create,
        ReferralFind: Schemas.Referral.find,
        ReferralFindById: Schemas.Referral.findById,
        ReferralCreate: Schemas.Referral.create,
        ReferralFindByIdAndUpdate: Schemas.Referral.findByIdAndUpdate,
        ReferralCheckDuplicate: Schemas.Referral.checkDuplicate,
        NotificationCreate: Schemas.Notification.create,
    };

    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const baseUrl = `http://127.0.0.1:${server.address().port}`;

    try {
        Schemas.User.find = async () => Array.from(usersById.values());
        Schemas.User.findById = async (id) => usersById.get(String(id || '').trim()) || null;
        Schemas.User.findOne = async (q = {}) => {
            for (const u of usersById.values()) {
                if (q.phone && u.phone === q.phone) return u;
                if (q.email && u.email.toLowerCase() === String(q.email).toLowerCase()) return u;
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
        Schemas.Clinic.findById = async () => null;
        Schemas.Clinic.findOne = async () => null;
        Schemas.Appointment.create = async (payload) => {
            const rec = { id: `appt-${appointments.length + 1}`, ...payload };
            appointments.push(rec);
            return rec;
        };
        Schemas.Referral.checkDuplicate = async () => null;
        Schemas.Referral.create = async (payload) => {
            const rec = {
                id: `p2d-ref-${referrals.length + 1}`,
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
            const rec = { id: `notif-${notifications.length + 1}`, ...payload };
            notifications.push(rec);
            return rec;
        };

        const tokenAnu = signToken(anuUser);
        const tokenSri = signToken(drSriUser);
        const tokenRavi = signToken(drRaviUser);
        const tokenKumar = signToken(drKumarUser);
        const tokenAdmin = signToken(adminUser);

        // 0. Guard: Patient Anu cannot spoof another patient as referrerPatientId
        const spoofPatientCreate = await httpJson(baseUrl, 'POST', '/api/v1/referrals', {
            token: tokenAnu,
            body: {
                referrerPatientId: otherPatientUser.id,
                referredPatientName: 'Kiran',
                referredPatientMobile: '9876502222',
                referredPatientAge: '30',
                referredPatientGender: 'Male',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500081',
                referredPatientLocation: 'Madhapur',
                requiredSpecialist: 'Neurology',
                clinicalComplaint: 'Persistent headache',
                doctorId: drSri.id
            }
        });
        assert.equal(spoofPatientCreate.status, 403);

        // 1. Patient Anu refers Another Patient (Kiran) TO Dr. Sri (passing Dr. Sri's user_id to also prove canonical dentist.id mapping!)
        const createRes = await httpJson(baseUrl, 'POST', '/api/v1/referrals', {
            token: tokenAnu,
            body: {
                referredPatientName: 'Kiran',
                referredPatientMobile: '9876502222',
                referredPatientAge: '30',
                referredPatientGender: 'Male',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500081',
                referredPatientLocation: 'Madhapur',
                requiredSpecialist: 'Neurology',
                clinicalComplaint: 'Persistent headache and dizziness',
                doctorId: drSriUser.id // even when user_id is sent, backend resolves to canonical dentist.id
            }
        });
        assert.equal(createRes.status, 201);
        const refData = createRes.body.referral;
        const kiranRefId = refData.id;

        // Verify all 4 role IDs are clearly distinguished and accurately saved
        assert.equal(refData.referringPatientId, anuUser.id);
        assert.equal(refData.referrerPatientId, anuUser.id);
        assert.equal(refData.referrerName, 'Anu');
        assert.equal(refData.referrerPhone, '9876501111');
        assert.equal(refData.referrerType, 'Patient');
        assert.equal(refData.referringDoctorId, null);
        assert.equal(refData.referredPatientId, kiranUser.id);
        assert.equal(refData.referredPatientName, 'Kiran');
        assert.equal(refData.receivingDoctorId, drSri.id);
        assert.equal(refData.receivingSpecialistDoctorId, drSri.id);

        const rawSaved = referrals.find(r => r.id === kiranRefId);
        assert.equal(rawSaved.referrer_patient_id, anuUser.id);
        assert.equal(rawSaved.referred_patient_id, kiranUser.id);
        assert.equal(rawSaved.doctor_id, drSri.id);
        assert.equal(rawSaved.assigned_doctor_id, drSri.id);

        // Verify doctor notification went ONLY to Dr. Sri
        const docNotifs = notifications.filter(n => n.referral_id === kiranRefId && n.recipient_role === 'Dentist');
        assert.equal(docNotifs.length, 1);
        assert.equal(docNotifs[0].recipient_id, drSriUser.id);

        // 2. Login as Dr. Sri -> referral MUST appear (with no-store header & complete patient/referrer info)
        const sriList = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenSri });
        assert.equal(sriList.status, 200);
        assert.ok(String(sriList.headers.get('cache-control') || '').includes('no-store'));
        assert.equal(sriList.body.count, 1);
        assert.equal(sriList.body.referrals[0].id, kiranRefId);
        assert.equal(sriList.body.referrals[0].referredPatientName, 'Kiran');
        assert.equal(sriList.body.referrals[0].referrerName, 'Anu');
        assert.equal(sriList.body.referrals[0].referrerType, 'Patient');

        const sriRecent = await httpJson(baseUrl, 'GET', '/api/v1/referrals/received?limit=5&search=Kiran&status=Pending', { token: tokenSri });
        assert.equal(sriRecent.status, 200);
        assert.equal(sriRecent.body.count, 1);

        // 3. Login as Dr. Ravi (EVEN WITH SAME SPECIALTY Neurology!) -> referral MUST NOT appear
        const raviList = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenRavi });
        assert.equal(raviList.status, 200);
        assert.equal(raviList.body.count, 0);
        assert.deepEqual(raviList.body.referrals, []);

        const raviSearch = await httpJson(baseUrl, 'GET', '/api/v1/referrals/received?search=Kiran', { token: tokenRavi });
        assert.equal(raviSearch.status, 200);
        assert.equal(raviSearch.body.count, 0);

        // 4. Login as Dr. Kumar -> referral MUST NOT appear
        const kumarList = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenKumar });
        assert.equal(kumarList.status, 200);
        assert.equal(kumarList.body.count, 0);
        assert.deepEqual(kumarList.body.referrals, []);

        // 4b. Security: Invalid/forged Bearer JWT + x-user-id header MUST be rejected (401), NEVER fall back to x-user-id
        const forgedJwt = signToken(drSriUser, 'wrong-secret-forged');
        const forgedRes = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', {
            token: forgedJwt,
            headers: { 'x-user-id': drSriUser.id }
        });
        assert.equal(forgedRes.status, 401);

        // 4c. Security: Dr. Ravi spoofing ?doctorId=<Dr. Sri> -> 403
        const raviSpoofQuery = await httpJson(baseUrl, 'GET', `/api/v1/referrals/doctor?doctorId=${drSri.id}`, { token: tokenRavi });
        assert.equal(raviSpoofQuery.status, 403);

        // 5. Try accessing Dr. Sri's referral through Dr. Ravi's & Dr. Kumar's accounts using referral ID -> 403 Access Denied
        const raviDirect = await httpJson(baseUrl, 'GET', `/api/v1/referrals/${kiranRefId}`, { token: tokenRavi });
        assert.equal(raviDirect.status, 403);

        const raviDirectReceived = await httpJson(baseUrl, 'GET', `/api/v1/referrals/${kiranRefId}?scope=received`, { token: tokenRavi });
        assert.equal(raviDirectReceived.status, 403);

        const kumarDirect = await httpJson(baseUrl, 'GET', `/api/v1/referrals/${kiranRefId}`, { token: tokenKumar });
        assert.equal(kumarDirect.status, 403);

        // Dr. Sri CAN access own referral details -> 200
        const sriDirect = await httpJson(baseUrl, 'GET', `/api/v1/referrals/${kiranRefId}?scope=received`, { token: tokenSri });
        assert.equal(sriDirect.status, 200);
        assert.equal(sriDirect.body.referral.id, kiranRefId);

        // 6. Verify ONLY Dr. Sri can accept or decline the referral
        const raviAccept = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${kiranRefId}/accept`, { token: tokenRavi, body: {} });
        assert.equal(raviAccept.status, 403);

        const raviReject = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${kiranRefId}/reject`, { token: tokenRavi, body: { reason: 'Unauthorized' } });
        assert.equal(raviReject.status, 403);

        const kumarStatus = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${kiranRefId}/status`, { token: tokenKumar, body: { status: 'Accepted' } });
        assert.equal(kumarStatus.status, 403);

        const anuAccept = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${kiranRefId}/accept`, { token: tokenAnu, body: {} });
        assert.equal(anuAccept.status, 403);

        const sriAccept = await httpJson(baseUrl, 'PATCH', `/api/v1/referrals/${kiranRefId}/accept`, {
            token: tokenSri,
            body: { confirmedTimeSlot: '11:00 AM' }
        });
        assert.equal(sriAccept.status, 200);
        assert.equal(sriAccept.body.referral.status, 'Accepted');

        // 7. Admin retains full access; doctors blocked from /referrals/all
        const raviAdminBlock = await httpJson(baseUrl, 'GET', '/api/v1/referrals/all', { token: tokenRavi });
        assert.equal(raviAdminBlock.status, 403);

        const adminAll = await httpJson(baseUrl, 'GET', '/api/v1/referrals/all', { token: tokenAdmin });
        assert.equal(adminAll.status, 200);
        assert.equal(adminAll.body.totalCount, 1);
        assert.equal(adminAll.body.referrals[0].id, kiranRefId);
    } finally {
        await new Promise((resolve) => server.close(resolve));
        Schemas.User.find = orig.UserFind;
        Schemas.User.findById = orig.UserFindById;
        Schemas.User.findOne = orig.UserFindOne;
        Schemas.Dentist.findById = orig.DentistFindById;
        Schemas.Dentist.findOne = orig.DentistFindOne;
        Schemas.Clinic.findById = orig.ClinicFindById;
        Schemas.Clinic.findOne = orig.ClinicFindOne;
        Schemas.Appointment.create = orig.AppointmentCreate;
        Schemas.Referral.find = orig.ReferralFind;
        Schemas.Referral.findById = orig.ReferralFindById;
        Schemas.Referral.create = orig.ReferralCreate;
        Schemas.Referral.findByIdAndUpdate = orig.ReferralFindByIdAndUpdate;
        Schemas.Referral.checkDuplicate = orig.ReferralCheckDuplicate;
        Schemas.Notification.create = orig.NotificationCreate;
    }
});
