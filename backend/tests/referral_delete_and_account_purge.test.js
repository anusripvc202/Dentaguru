const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-delete-and-purge';

const { getJwtSecret } = require('../src/config/secrets');
const Schemas = require('../src/models/Schemas');
const { purgeAccountCompletely } = require('../src/utils/accountPurgeHelper');
const app = require('../src/app');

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

test('Referral Delete RBAC + Deleted Accounts Never Appear Anywhere (Referrals, Dentists, Clinics, Patients)', async () => {
    const usersById = new Map();
    const dentistsById = new Map();
    const clinicsById = new Map();
    const referrals = [];

    const anuUser = { id: 'usr-pat-anu', name: 'Anu', phone: '9876501111', email: 'anu@del.test', role: 'Patient', status: 'ACTIVE' };
    const kiranUser = { id: 'usr-pat-kiran', name: 'Kiran', phone: '9876502222', email: 'kiran@del.test', role: 'Patient', status: 'ACTIVE' };
    const deletedPatUser = { id: 'usr-pat-deleted', name: 'Ghost Patient', phone: '9876509999', email: 'ghost@del.test', role: 'Patient', status: 'DELETED', is_deleted: true };

    const drSriUser = { id: 'usr-doc-sri', name: 'Dr. Sri', phone: '8985732916', email: 'sri@del.test', role: 'DOCTOR', status: 'ACTIVE' };
    const drRaviUser = { id: 'usr-doc-ravi', name: 'Dr. Ravi', phone: '8985732917', email: 'ravi@del.test', role: 'DOCTOR', status: 'ACTIVE' };
    const deletedDocUser = { id: 'usr-doc-deleted', name: 'Dr. Ghost', phone: '8985732999', email: 'drghost@del.test', role: 'DOCTOR', status: 'DELETED', is_deleted: true };
    const adminUser = { id: 'usr-admin-main', name: 'Main Admin', phone: '9000099999', email: 'admin@del.test', role: 'Admin', status: 'ACTIVE' };

    for (const u of [anuUser, kiranUser, deletedPatUser, drSriUser, drRaviUser, deletedDocUser, adminUser]) {
        usersById.set(u.id, u);
    }

    const drSri = { id: 'dent-sri', user_id: drSriUser.id, speciality: 'Neurology', specialty: 'Neurology', phone: drSriUser.phone, users: drSriUser, status: 'Available', verification_status: 'APPROVED' };
    const drRavi = { id: 'dent-ravi', user_id: drRaviUser.id, speciality: 'Cardiology', specialty: 'Cardiology', phone: drRaviUser.phone, users: drRaviUser, status: 'Available', verification_status: 'APPROVED' };
    const deletedDoc = { id: 'dent-deleted', user_id: deletedDocUser.id, speciality: 'Neurology', specialty: 'Neurology', phone: deletedDocUser.phone, users: deletedDocUser, status: 'DELETED', is_deleted: true, verification_status: 'APPROVED' };

    for (const d of [drSri, drRavi, deletedDoc]) dentistsById.set(d.id, d);

    const activeClinic = { id: 'clinic-active', user_id: 'usr-c-1', clinic_name: 'Active Clinic', status: 'APPROVED', verification_status: 'APPROVED' };
    const deletedClinic = { id: 'clinic-deleted', user_id: 'usr-c-2', clinic_name: 'Deleted Clinic', status: 'DELETED', is_deleted: true, verification_status: 'APPROVED' };
    clinicsById.set(activeClinic.id, activeClinic);
    clinicsById.set(deletedClinic.id, deletedClinic);

    // 1 active referral + 2 referrals involving deleted accounts
    referrals.push(
        {
            id: 'ref-active-1',
            referrer_patient_id: anuUser.id,
            referrer_id: anuUser.id,
            referred_patient_id: kiranUser.id,
            referred_user_id: kiranUser.id,
            referred_patient_name: 'Kiran',
            referred_patient_mobile: kiranUser.phone,
            required_specialist: 'Neurology',
            clinical_complaint: 'Migraine evaluation',
            doctor_id: drSri.id,
            assigned_doctor_id: drSri.id,
            status: 'Pending',
            created_at: new Date().toISOString()
        },
        {
            id: 'ref-deleted-patient',
            referrer_patient_id: deletedPatUser.id,
            referrer_id: deletedPatUser.id,
            referred_patient_id: kiranUser.id,
            referred_user_id: kiranUser.id,
            referred_patient_name: 'Kiran',
            referred_patient_mobile: kiranUser.phone,
            required_specialist: 'Neurology',
            clinical_complaint: 'Old referral from deleted account',
            doctor_id: drSri.id,
            assigned_doctor_id: drSri.id,
            status: 'Pending',
            created_at: new Date().toISOString()
        },
        {
            id: 'ref-deleted-doctor',
            referrer_patient_id: anuUser.id,
            referrer_id: anuUser.id,
            referred_patient_id: kiranUser.id,
            referred_user_id: kiranUser.id,
            referred_patient_name: 'Kiran',
            referred_patient_mobile: kiranUser.phone,
            required_specialist: 'Neurology',
            clinical_complaint: 'Referral to deleted doctor',
            doctor_id: deletedDoc.id,
            assigned_doctor_id: deletedDoc.id,
            status: 'Pending',
            created_at: new Date().toISOString()
        }
    );

    const orig = {
        UserFind: Schemas.User.find,
        UserFindById: Schemas.User.findById,
        UserFindOne: Schemas.User.findOne,
        DentistFind: Schemas.Dentist.find,
        DentistFindById: Schemas.Dentist.findById,
        DentistFindOne: Schemas.Dentist.findOne,
        ClinicFind: Schemas.Clinic.find,
        ClinicFindById: Schemas.Clinic.findById,
        ClinicFindOne: Schemas.Clinic.findOne,
        ReferralFind: Schemas.Referral.find,
        ReferralFindById: Schemas.Referral.findById,
        ReferralFindByIdAndDelete: Schemas.Referral.findByIdAndDelete,
    };

    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const baseUrl = `http://127.0.0.1:${server.address().port}`;

    try {
        Schemas.User.find = async (q = {}) => {
            const all = Array.from(usersById.values());
            if (q && q.role) {
                if (typeof q.role === 'string') return all.filter(u => u.role === q.role);
                if (Array.isArray(q.role.$in)) return all.filter(u => q.role.$in.includes(u.role));
            }
            return all;
        };
        Schemas.User.findById = async (id) => usersById.get(String(id || '').trim()) || null;
        Schemas.User.findOne = async (q = {}) => {
            for (const u of usersById.values()) {
                if (q.phone && u.phone === q.phone) return u;
                if (q.email && u.email === q.email) return u;
            }
            return null;
        };
        Schemas.Dentist.find = async () => Array.from(dentistsById.values());
        Schemas.Dentist.findById = async (id) => dentistsById.get(String(id || '').trim()) || null;
        Schemas.Dentist.findOne = async (q = {}) => {
            for (const d of dentistsById.values()) {
                if (q.user_id && d.user_id === q.user_id) return d;
                if (q.id && d.id === q.id) return d;
            }
            return null;
        };
        Schemas.Clinic.find = async () => Array.from(clinicsById.values());
        Schemas.Clinic.findById = async (id) => clinicsById.get(String(id || '').trim()) || null;
        Schemas.Clinic.findOne = async () => null;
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
        Schemas.Referral.findByIdAndDelete = async (id) => {
            const idx = referrals.findIndex(r => r.id === id);
            if (idx === -1) return null;
            return referrals.splice(idx, 1)[0];
        };

        const tokenAnu = signToken(anuUser);
        const tokenSri = signToken(drSriUser);
        const tokenRavi = signToken(drRaviUser);
        const tokenAdmin = signToken(adminUser);

        // 1. Deleted accounts NEVER show in Dentists, Clinics, Patients, or Referrals
        const dentistsRes = await httpJson(baseUrl, 'GET', '/api/v1/dentists', { token: tokenAdmin });
        assert.equal(dentistsRes.status, 200);
        const docList = dentistsRes.body.dentists || dentistsRes.body.doctors || [];
        assert.equal(docList.some(d => d.id === deletedDoc.id || d.name === 'Dr. Ghost'), false);

        const clinicsRes = await httpJson(baseUrl, 'GET', '/api/v1/clinics', { token: tokenAdmin });
        assert.equal(clinicsRes.status, 200);
        const clinicList = clinicsRes.body.clinics || [];
        assert.equal(clinicList.some(c => c.id === deletedClinic.id || c.clinicName === 'Deleted Clinic'), false);

        const patientsRes = await httpJson(baseUrl, 'GET', '/api/v1/admin/patients', { token: tokenAdmin });
        assert.equal(patientsRes.status, 200);
        const patList = patientsRes.body.patients || [];
        assert.equal(patList.some(p => p.id === deletedPatUser.id || p.name === 'Ghost Patient'), false);

        // Referrals involving deleted accounts are hidden across Doctor, Patient, and Admin views
        const sriBefore = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenSri });
        assert.equal(sriBefore.status, 200);
        assert.equal(sriBefore.body.count, 1);
        assert.equal(sriBefore.body.referrals[0].id, 'ref-active-1');

        const anuBefore = await httpJson(baseUrl, 'GET', '/api/v1/referrals/my-referrals', { token: tokenAnu });
        assert.equal(anuBefore.status, 200);
        assert.equal(anuBefore.body.referrals.length, 1);
        assert.equal(anuBefore.body.referrals[0].id, 'ref-active-1');

        const adminBefore = await httpJson(baseUrl, 'GET', '/api/v1/referrals/all', { token: tokenAdmin });
        assert.equal(adminBefore.status, 200);
        assert.equal(adminBefore.body.totalCount, 1);
        assert.equal(adminBefore.body.referrals[0].id, 'ref-active-1');

        // 2. Referral Delete Authorization: unauthenticated (401), unrelated doctor Dr. Ravi (403)
        const unauthDel = await httpJson(baseUrl, 'DELETE', '/api/v1/referrals/ref-active-1');
        assert.equal(unauthDel.status, 401);

        const raviDel = await httpJson(baseUrl, 'DELETE', '/api/v1/referrals/ref-active-1', { token: tokenRavi });
        assert.equal(raviDel.status, 403);
        assert.ok(referrals.some(r => r.id === 'ref-active-1'), 'Unauthorized delete must NOT remove referral');

        // 3. Assigned doctor (Dr. Sri) deletes the referral -> 200 OK & permanently gone everywhere!
        const sriDel = await httpJson(baseUrl, 'DELETE', '/api/v1/referrals/ref-active-1', { token: tokenSri });
        assert.equal(sriDel.status, 200);
        assert.equal(sriDel.body.deleted, true);

        const sriAfter = await httpJson(baseUrl, 'GET', '/api/v1/referrals/doctor', { token: tokenSri });
        assert.equal(sriAfter.body.count, 0);

        const anuAfter = await httpJson(baseUrl, 'GET', '/api/v1/referrals/my-referrals', { token: tokenAnu });
        assert.equal(anuAfter.body.referrals.length, 0);

        const adminAfter = await httpJson(baseUrl, 'GET', '/api/v1/referrals/all', { token: tokenAdmin });
        assert.equal(adminAfter.body.totalCount, 0);

        const detailAfter = await httpJson(baseUrl, 'GET', '/api/v1/referrals/ref-active-1', { token: tokenSri });
        assert.equal(detailAfter.status, 404);

        // 4. Primary Admin cannot self-delete via /auth/delete-account
        const adminSelfDel = await httpJson(baseUrl, 'DELETE', '/api/v1/auth/delete-account', { token: tokenAdmin });
        assert.equal(adminSelfDel.status, 403);
    } finally {
        await new Promise((resolve) => server.close(resolve));
        Schemas.User.find = orig.UserFind;
        Schemas.User.findById = orig.UserFindById;
        Schemas.User.findOne = orig.UserFindOne;
        Schemas.Dentist.find = orig.DentistFind;
        Schemas.Dentist.findById = orig.DentistFindById;
        Schemas.Dentist.findOne = orig.DentistFindOne;
        Schemas.Clinic.find = orig.ClinicFind;
        Schemas.Clinic.findById = orig.ClinicFindById;
        Schemas.Clinic.findOne = orig.ClinicFindOne;
        Schemas.Referral.find = orig.ReferralFind;
        Schemas.Referral.findById = orig.ReferralFindById;
        Schemas.Referral.findByIdAndDelete = orig.ReferralFindByIdAndDelete;
    }
});

test('purgeAccountCompletely cascades across notifications, referrals, appointments, favourites, dentists, clinics, users & auth', async () => {
    const deletedTables = new Map();
    const deletedAuthUsers = [];

    // Minimal mock Supabase client recording every table deletion
    const mockSupabase = {
        auth: {
            admin: {
                deleteUser: async (uid) => {
                    deletedAuthUsers.push(uid);
                    return { data: {}, error: null };
                }
            }
        },
        from(table) {
            const chain = {
                _mode: 'select',
                select() { return chain; },
                delete() { chain._mode = 'delete'; return chain; },
                update() { chain._mode = 'update'; return chain; },
                or() { return chain; },
                eq(col, val) {
                    if (chain._mode === 'delete') {
                        if (!deletedTables.has(table)) deletedTables.set(table, []);
                        deletedTables.get(table).push({ col, vals: [val] });
                    }
                    return Promise.resolve({ data: table === 'dentists' ? [{ id: 'dent-99', user_id: 'usr-99' }] : [], error: null });
                },
                in(col, vals) {
                    if (chain._mode === 'delete') {
                        if (!deletedTables.has(table)) deletedTables.set(table, []);
                        deletedTables.get(table).push({ col, vals });
                    }
                    return Promise.resolve({
                        data: table === 'referrals' ? [{ id: 'ref-linked-99' }] : [],
                        error: null
                    });
                },
                ilike() { return Promise.resolve({ data: [], error: null }); },
                maybeSingle() {
                    if (table === 'users') return Promise.resolve({ data: { id: 'usr-99' }, error: null });
                    return Promise.resolve({ data: null, error: null });
                },
                then(resolve, reject) {
                    if (table === 'dentists') return Promise.resolve({ data: [{ id: 'dent-99', user_id: 'usr-99' }], error: null }).then(resolve, reject);
                    return Promise.resolve({ data: [], error: null }).then(resolve, reject);
                }
            };
            return chain;
        }
    };

    const result = await purgeAccountCompletely(mockSupabase, { userId: 'usr-99', dentistId: 'dent-99' });
    assert.ok(result.purgedUserIds.includes('usr-99'));
    assert.ok(result.purgedDentistIds.includes('dent-99'));
    assert.ok(deletedTables.has('notifications'), 'notifications must be purged');
    assert.ok(deletedTables.has('referrals'), 'referrals must be purged');
    assert.ok(deletedTables.has('appointments'), 'appointments must be purged');
    assert.ok(deletedTables.has('patient_doctors'), 'patient_doctors favourites must be purged');
    assert.ok(deletedTables.has('dentists'), 'dentists row must be purged');
    assert.ok(deletedTables.has('users'), 'users row must be purged');
    assert.deepEqual(deletedAuthUsers, ['usr-99'], 'Supabase Auth user must be deleted');
});
