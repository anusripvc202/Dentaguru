const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_referral_deleted_accounts_exclusion_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');
const {
    isRecordDeleted,
    isTemporarilyDeactivated,
    getAccountDeletionState
} = require('../src/utils/accountStatusHelper');

const IDS = {
    docActiveUser: '11111111-1111-4111-8111-111111111101',
    docActiveDentist: '11111111-1111-4111-8111-111111111201',
    docDeletedCallerUser: '11111111-1111-4111-8111-111111111199',
    specActiveUser: '22222222-2222-4222-8222-222222222101',
    specActiveDentist: '22222222-2222-4222-8222-222222222201',
    specSoftDeletedUser: '22222222-2222-4222-8222-222222222102',
    specSoftDeletedDentist: '22222222-2222-4222-8222-222222222202',
    specPermDeletedDentist: '22222222-2222-4222-8222-222222222203',
    specPermDeletedOrphanDentist: '22222222-2222-4222-8222-222222222204',
    specPermDeletedMissingUser: '22222222-2222-4222-8222-222222222104',
    specDeactivatedUser: '22222222-2222-4222-8222-222222222105',
    specDeactivatedDentist: '22222222-2222-4222-8222-222222222205',
    patActive: '33333333-3333-4333-8333-333333333101',
    patSoftDeleted: '33333333-3333-4333-8333-333333333102',
    patPermDeleted: '33333333-3333-4333-8333-333333333103',
    patDeactivated: '33333333-3333-4333-8333-333333333104',
    clinicActive: '44444444-4444-4444-8444-444444444101',
    clinicDeleted: '44444444-4444-4444-8444-444444444102',
    histRefDeletedPatient: '55555555-5555-4555-8555-555555555101',
    histRefDeletedDoctor: '55555555-5555-4555-8555-555555555102',
};

const dbState = {
    users: [
        { id: IDS.docActiveUser, name: 'Dr. Active Sender', email: 'sender@gshealth.test', phone: '9000000001', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.docDeletedCallerUser, name: 'Dr. Deleted Caller', email: 'delcaller@gshealth.test', phone: '9000000098', role: 'DOCTOR', status: 'DELETED', is_deleted: true, deleted_at: '2026-11-20T00:00:00.000Z', city: 'Hyderabad' },
        { id: IDS.specActiveUser, name: 'Dr. Priya ActiveSpec', email: 'spec.active@gshealth.test', phone: '9000000011', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.specSoftDeletedUser, name: 'Dr. Vikram SoftDeleted', email: 'spec.softdel@gshealth.test', phone: '9000000012', role: 'DOCTOR', status: 'DELETED', is_deleted: true, deleted_at: '2026-11-25T10:00:00.000Z', city: 'Hyderabad' },
        { id: IDS.specDeactivatedUser, name: 'Dr. Meera TempDeactivated', email: 'spec.deact@gshealth.test', phone: '9000000015', role: 'DOCTOR', status: 'DEACTIVATED', city: 'Hyderabad' },
        { id: IDS.patActive, name: 'Aarav ActivePatient', email: 'pat.active@gshealth.test', phone: '9876501111', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500081', age: '32', gender: 'Male' },
        { id: IDS.patSoftDeleted, name: 'Bhavna SoftDeletedPatient', email: 'pat.softdel@gshealth.test', phone: '9876502222', role: 'Patient', status: 'DELETED', is_deleted: true, deleted_at: '2026-11-26T09:00:00.000Z', city: 'Hyderabad', pincode: '500081', age: '29', gender: 'Female' },
        { id: IDS.patDeactivated, name: 'Charan TempDeactivated', email: 'pat.deact@gshealth.test', phone: '9876504444', role: 'Patient', status: 'DEACTIVATED', city: 'Hyderabad', pincode: '500081', age: '40', gender: 'Male' },
        // Note: IDS.patPermDeleted and IDS.specPermDeletedMissingUser are intentionally absent (permanently deleted from users)
    ],
    dentists: [
        { id: IDS.docActiveDentist, user_id: IDS.docActiveUser, name: 'Dr. Active Sender', speciality: 'General Medicine', qualifications: 'MBBS, MD', availability_status: 'Available', is_available: true, city: 'Hyderabad' },
        { id: IDS.specActiveDentist, user_id: IDS.specActiveUser, name: 'Dr. Priya ActiveSpec', speciality: 'Cardiology', qualifications: 'MBBS, MD, DM', clinic_name: 'Heart Care Clinic', availability_status: 'Available', is_available: true, city: 'Hyderabad', pincode: '500034' },
        { id: IDS.specSoftDeletedDentist, user_id: IDS.specSoftDeletedUser, name: 'Dr. Vikram SoftDeleted', speciality: 'Cardiology', qualifications: 'MBBS, MD', clinic_name: 'Heart Care Clinic', availability_status: 'Available', is_available: true, status: 'DELETED', is_deleted: true, city: 'Hyderabad', pincode: '500034' },
        // Orphaned dentist row whose users account was permanently deleted
        { id: IDS.specPermDeletedOrphanDentist, user_id: IDS.specPermDeletedMissingUser, name: 'Dr. Orphan PermDeleted', speciality: 'Cardiology', qualifications: 'MBBS, MD', availability_status: 'Available', is_available: true, city: 'Hyderabad' },
        // Temporarily deactivated (Unavailable) doctor — NOT deleted
        { id: IDS.specDeactivatedDentist, user_id: IDS.specDeactivatedUser, name: 'Dr. Meera TempDeactivated', speciality: 'Cardiology', qualifications: 'MBBS, MD', availability_status: 'Unavailable', is_available: false, status: 'DEACTIVATED', city: 'Hyderabad' },
    ],
    clinics: [
        { id: IDS.clinicActive, clinic_name: 'Heart Care Clinic', location: 'Banjara Hills', city: 'Hyderabad', pincode: '500034', phone: '9000001001', status: 'ACTIVE' },
        { id: IDS.clinicDeleted, clinic_name: 'Closed Deleted Clinic', location: 'Jubilee Hills', city: 'Hyderabad', pincode: '500033', phone: '9000001002', status: 'DELETED', is_deleted: true, deleted_at: '2026-11-24T00:00:00.000Z' },
    ],
    appointments: [
        { id: 'appt-active', patient_id: IDS.patActive, dentist_id: IDS.docActiveDentist, status: 'Confirmed', appointment_date: '2026-11-28', time_slot: '10:00 AM' },
        { id: 'appt-softdel', patient_id: IDS.patSoftDeleted, dentist_id: IDS.docActiveDentist, status: 'Completed', appointment_date: '2026-11-20', time_slot: '11:00 AM' },
        // Historical appointment for permanently deleted patient (still has patient_id & name/phone snapshot!)
        { id: 'appt-permdel', patient_id: IDS.patPermDeleted, patient_name: 'Deepak PermDeletedPatient', patient_phone: '9876503333', dentist_id: IDS.docActiveDentist, status: 'Completed', appointment_date: '2026-11-18', time_slot: '12:00 PM' },
        // Historical appointment for temporarily deactivated patient
        { id: 'appt-deact', patient_id: IDS.patDeactivated, dentist_id: IDS.docActiveDentist, status: 'Completed', appointment_date: '2026-11-19', time_slot: '01:00 PM' },
    ],
    patient_problem_requests: [],
    dentist_suggestions: [],
    patient_doctors: [
        // Active patient previously favourited both active and deleted doctors
        { id: 'pd-1', patient_id: IDS.patActive, doctor_id: IDS.specActiveDentist },
        { id: 'pd-2', patient_id: IDS.patActive, doctor_id: IDS.specSoftDeletedDentist },
        { id: 'pd-3', patient_id: IDS.patActive, doctor_id: IDS.specPermDeletedDentist },
    ],
    patient_clinics: [
        { id: 'pc-1', patient_id: IDS.patActive, clinic_id: IDS.clinicActive },
        { id: 'pc-2', patient_id: IDS.patActive, clinic_id: IDS.clinicDeleted },
    ],
    doctor_favourite_doctors: [
        // Active doctor previously favourited active, soft-deleted, and permanently deleted specialists
        { id: 'dfd-1', owner_doctor_user_id: IDS.docActiveUser, favourite_doctor_id: IDS.specActiveDentist },
        { id: 'dfd-2', owner_doctor_user_id: IDS.docActiveUser, favourite_doctor_id: IDS.specSoftDeletedDentist },
        { id: 'dfd-3', owner_doctor_user_id: IDS.docActiveUser, favourite_doctor_id: IDS.specPermDeletedDentist },
    ],
    medical_records: [],
    notifications: [],
    referrals: [
        // Existing historical referral where referred patient was later soft-deleted -> MUST remain intact!
        {
            id: IDS.histRefDeletedPatient,
            referrer_patient_id: IDS.docActiveUser,
            referrer_id: IDS.docActiveUser,
            referred_patient_id: IDS.patSoftDeleted,
            referred_user_id: IDS.patSoftDeleted,
            referred_patient_name: 'Bhavna SoftDeletedPatient',
            referred_patient_mobile: '9876502222',
            doctor_id: IDS.specActiveDentist,
            assigned_doctor_id: IDS.specActiveDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Historical referral prior to deletion',
            status: 'Completed',
            referral_code: 'REF-HIST-PAT-DEL',
            created_at: '2026-11-10T10:00:00.000Z',
        },
        // Existing historical referral where receiving doctor was later permanently deleted -> MUST remain intact!
        {
            id: IDS.histRefDeletedDoctor,
            referrer_patient_id: IDS.docActiveUser,
            referrer_id: IDS.docActiveUser,
            referred_patient_id: IDS.patActive,
            referred_user_id: IDS.patActive,
            referred_patient_name: 'Aarav ActivePatient',
            referred_patient_mobile: '9876501111',
            doctor_id: IDS.specPermDeletedDentist,
            assigned_doctor_id: IDS.specPermDeletedDentist,
            doctor_name: 'Dr. Historical Gone',
            required_specialist: 'Cardiology',
            clinical_complaint: 'Historical referral to now-deleted doctor',
            status: 'Accepted',
            referral_code: 'REF-HIST-DOC-DEL',
            created_at: '2026-11-11T10:00:00.000Z',
        },
    ],
};

function makeQueryBuilder(table) {
    const filters = [];
    let pendingInsert = null;
    let pendingUpdate = null;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'in') return f.vals.map(String).includes(String(row[f.col] ?? ''));
        if (f.type === 'ilike') {
            const needle = String(f.val ?? '').replace(/%/g, '').toLowerCase();
            return String(row[f.col] ?? '').toLowerCase() === needle ||
                String(row[f.col] ?? '').toLowerCase().includes(needle);
        }
        if (f.type === 'or') {
            return f.expr.split(',').some((clause) => {
                const m = clause.trim().match(/^(\w+)\.(eq|ilike)\.(.+)$/);
                if (!m) return false;
                if (m[2] === 'ilike') return String(row[m[1]] ?? '').toLowerCase() === m[3].toLowerCase();
                return String(row[m[1]] ?? '') === m[3];
            });
        }
        return true;
    });

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        if (pendingInsert) {
            const items = Array.isArray(pendingInsert) ? pendingInsert : [pendingInsert];
            const inserted = items.map((item, idx) => {
                const n = list.length + idx + 1;
                const hex = String(n).padStart(12, '0');
                const row = {
                    id: item.id || `99999999-9999-4999-8999-${hex}`,
                    created_at: new Date().toISOString(),
                    ...item,
                };
                list.push(row);
                return { ...row };
            });
            return { data: singleMode ? (inserted[0] || null) : inserted, error: null };
        }
        if (pendingUpdate) {
            const updated = [];
            for (const row of list) {
                if (matches(row)) {
                    Object.assign(row, pendingUpdate);
                    updated.push({ ...row });
                }
            }
            return { data: singleMode ? (updated[0] || null) : updated, error: null };
        }
        const result = list.filter(matches).map((r) => ({ ...r }));
        return { data: singleMode ? (result[0] || null) : result, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(col, val) { filters.push({ type: 'eq', col, val }); return builder; },
        in(col, vals) { filters.push({ type: 'in', col, vals: Array.isArray(vals) ? vals : [vals] }); return builder; },
        ilike(col, val) { filters.push({ type: 'ilike', col, val }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        order() { return builder; },
        limit() { return builder; },
        insert(payload) { pendingInsert = payload; return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        single() { return execute('single'); },
        maybeSingle() { return execute('maybeSingle'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

supabaseConfig.supabaseAdmin.from = (table) => makeQueryBuilder(table);
supabaseConfig.supabase.from = (table) => makeQueryBuilder(table);

const app = require('../src/app');

function makeToken(userId, role) {
    return jwt.sign({ id: userId, role }, getJwtSecret(), { expiresIn: '1h' });
}

function requestJson(server, method, path, { token = null, body = null } = {}) {
    return new Promise((resolve, reject) => {
        const addr = server.address();
        const payload = body ? JSON.stringify(body) : null;
        const headers = { 'Content-Type': 'application/json' };
        if (token) headers.Authorization = `Bearer ${token}`;
        if (payload) headers['Content-Length'] = Buffer.byteLength(payload);

        const req = http.request(
            { hostname: '127.0.0.1', port: addr.port, path, method, headers },
            (res) => {
                let raw = '';
                res.on('data', (chunk) => { raw += chunk; });
                res.on('end', () => {
                    let parsed = null;
                    try { parsed = raw ? JSON.parse(raw) : null; } catch (_) { parsed = raw; }
                    resolve({ status: res.statusCode, body: parsed });
                });
            }
        );
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

let server;
let docActiveToken;
let docDeletedToken;
let specActiveToken;
let patActiveToken;

test.before(async () => {
    docActiveToken = makeToken(IDS.docActiveUser, 'DOCTOR');
    docDeletedToken = makeToken(IDS.docDeletedCallerUser, 'DOCTOR');
    specActiveToken = makeToken(IDS.specActiveUser, 'DOCTOR');
    patActiveToken = makeToken(IDS.patActive, 'Patient');

    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
});

test.after(async () => {
    if (server) {
        await new Promise((resolve) => server.close(resolve));
    }
});

test('1. Account Status Helper cleanly distinguishes Active, Temporarily Deactivated, and Deleted accounts', () => {
    assert.equal(isRecordDeleted({ status: 'ACTIVE' }), false);
    assert.equal(getAccountDeletionState({ status: 'ACTIVE' }), 'ACTIVE');

    // Temporarily deactivated is NOT treated as permanently deleted
    assert.equal(isRecordDeleted({ status: 'DEACTIVATED' }), false);
    assert.equal(isTemporarilyDeactivated({ status: 'DEACTIVATED' }), true);
    assert.equal(getAccountDeletionState({ status: 'DEACTIVATED' }), 'DEACTIVATED');

    // Soft-deleted flags / timestamps / statuses
    assert.equal(isRecordDeleted({ status: 'DELETED' }), true);
    assert.equal(isRecordDeleted({ is_deleted: true }), true);
    assert.equal(isRecordDeleted({ deleted_at: '2026-11-26T00:00:00.000Z' }), true);
    assert.equal(getAccountDeletionState({ status: 'DELETED' }), 'DELETED');
});

test('2. Deleted patients (soft-deleted AND permanently deleted) are excluded from Doctor patient lists & searches, while active and temp-deactivated follow policy', async () => {
    const res = await requestJson(server, 'GET', '/api/v1/doctor/patients', { token: docActiveToken });
    assert.equal(res.status, 200);
    const ids = res.body.patients.map((p) => p.id);

    assert.ok(ids.includes(IDS.patActive), 'Active patient must appear in doctor patient list');
    assert.ok(ids.includes(IDS.patDeactivated), 'Temporarily deactivated patient is not treated as permanently deleted');
    assert.equal(ids.includes(IDS.patSoftDeleted), false, 'Soft-deleted patient must NOT appear');
    assert.equal(ids.includes(IDS.patPermDeleted), false, 'Permanently deleted patient must NOT appear via appointment snapshot');

    // Search for deleted patient returns empty
    const searchSoft = await requestJson(server, 'GET', '/api/v1/doctor/patients?search=Bhavna', { token: docActiveToken });
    assert.equal(searchSoft.status, 200);
    assert.equal(searchSoft.body.patients.length, 0);

    const searchPerm = await requestJson(server, 'GET', '/api/v1/doctor/patients?search=Deepak', { token: docActiveToken });
    assert.equal(searchPerm.status, 200);
    assert.equal(searchPerm.body.patients.length, 0);

    // Direct patient detail lookup for deleted patient is rejected
    const detailSoft = await requestJson(server, 'GET', `/api/v1/doctor/patients/${IDS.patSoftDeleted}`, { token: docActiveToken });
    assert.equal(detailSoft.status, 404);
    assert.equal(detailSoft.body.code, 'PATIENT_ACCOUNT_DELETED');
});

test('3. Deleted doctors and clinics are excluded from specialist search, unified referral search, and doctor & patient favourite lists', async () => {
    // 3a. Doctor Specialist Search
    const specSearch = await requestJson(server, 'GET', '/api/v1/doctor/specialists/search?q=Cardiology', { token: docActiveToken });
    assert.equal(specSearch.status, 200);
    const specIds = specSearch.body.doctors.map((d) => d.id);
    assert.ok(specIds.includes(IDS.specActiveDentist), 'Active specialist must appear');
    assert.equal(specIds.includes(IDS.specSoftDeletedDentist), false, 'Soft-deleted specialist must NOT appear');
    assert.equal(specIds.includes(IDS.specPermDeletedOrphanDentist), false, 'Orphaned permanently-deleted specialist must NOT appear');

    // 3b. Doctor Favourite Doctors list excludes deleted doctors & rejects adding deleted doctors
    const docFavs = await requestJson(server, 'GET', '/api/v1/doctor/favourite-doctors', { token: docActiveToken });
    assert.equal(docFavs.status, 200);
    assert.deepEqual(docFavs.body.doctorIds, [IDS.specActiveDentist]);
    assert.deepEqual(docFavs.body.doctors.map((d) => d.id), [IDS.specActiveDentist]);

    const addDeletedDocFav = await requestJson(server, 'POST', '/api/v1/doctor/favourite-doctors', {
        token: docActiveToken,
        body: { doctorId: IDS.specSoftDeletedDentist }
    });
    assert.equal(addDeletedDocFav.status, 400);
    assert.equal(addDeletedDocFav.body.code, 'DOCTOR_ACCOUNT_DELETED');

    // 3c. Patient Favourite Doctors & Favourite Clinics exclude deleted accounts & reject adding them
    const patFavDocs = await requestJson(server, 'GET', '/api/v1/patient/my-doctors', { token: patActiveToken });
    assert.equal(patFavDocs.status, 200);
    assert.deepEqual(patFavDocs.body.doctorIds, [IDS.specActiveDentist]);

    const addDelPatFavDoc = await requestJson(server, 'POST', '/api/v1/patient/my-doctors', {
        token: patActiveToken,
        body: { doctorId: IDS.specPermDeletedDentist }
    });
    assert.equal(addDelPatFavDoc.status, 400);
    assert.equal(addDelPatFavDoc.body.code, 'DOCTOR_ACCOUNT_DELETED');

    const patFavClinics = await requestJson(server, 'GET', '/api/v1/patient/my-clinics', { token: patActiveToken });
    assert.equal(patFavClinics.status, 200);
    assert.deepEqual(patFavClinics.body.clinicIds, [IDS.clinicActive]);

    // 3d. Unified Refer-a-Friend search excludes deleted doctors and deleted clinics
    const unified = await requestJson(server, 'GET', '/api/v1/referrals/search?q=Clinic', { token: patActiveToken });
    assert.equal(unified.status, 200);
    assert.equal(unified.body.doctors.some((d) => d.id === IDS.specSoftDeletedDentist), false);
    assert.equal(unified.body.clinics.some((c) => c.id === IDS.clinicDeleted), false);
    assert.equal(unified.body.clinics.some((c) => c.id === IDS.clinicActive), true);
});

test('4. Direct POST /api/v1/referrals requests with deleted patient, deleted doctor, deleted clinic, or deleted referrer are rejected; active referral succeeds', async () => {
    const baseBody = {
        referredPatientId: IDS.patActive,
        referredPatientName: 'Aarav ActivePatient',
        referredPatientMobile: '9876501111',
        referredPatientAge: '32',
        referredPatientGender: 'Male',
        referredPatientCity: 'Hyderabad',
        referredPatientPincode: '500081',
        referredPatientLocation: 'Madhapur',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Routine cardiac evaluation',
        doctorId: IDS.specActiveDentist,
    };

    // 4a. Reject soft-deleted patient
    const resSoftDelPat = await requestJson(server, 'POST', '/api/v1/referrals', {
        token: docActiveToken,
        body: { ...baseBody, referredPatientId: IDS.patSoftDeleted, referredPatientName: 'Bhavna SoftDeletedPatient', referredPatientMobile: '9876502222' }
    });
    assert.equal(resSoftDelPat.status, 400);
    assert.equal(resSoftDelPat.body.code, 'PATIENT_ACCOUNT_DELETED');

    // 4b. Reject permanently-deleted patient ID
    const resPermDelPat = await requestJson(server, 'POST', '/api/v1/referrals', {
        token: docActiveToken,
        body: { ...baseBody, referredPatientId: IDS.patPermDeleted, referredPatientName: 'Deepak PermDeletedPatient', referredPatientMobile: '9876503333' }
    });
    assert.equal(resPermDelPat.status, 400);
    assert.equal(resPermDelPat.body.code, 'PATIENT_ACCOUNT_DELETED');

    // 4c. Reject soft-deleted specialist doctor
    const resSoftDelDoc = await requestJson(server, 'POST', '/api/v1/referrals', {
        token: docActiveToken,
        body: { ...baseBody, doctorId: IDS.specSoftDeletedDentist }
    });
    assert.equal(resSoftDelDoc.status, 400);
    assert.equal(resSoftDelDoc.body.code, 'DOCTOR_ACCOUNT_DELETED');

    // 4d. Reject permanently-deleted specialist doctor ID
    const resPermDelDoc = await requestJson(server, 'POST', '/api/v1/referrals', {
        token: docActiveToken,
        body: { ...baseBody, doctorId: IDS.specPermDeletedDentist }
    });
    assert.equal(resPermDelDoc.status, 400);
    assert.equal(resPermDelDoc.body.code, 'DOCTOR_ACCOUNT_DELETED');

    // 4e. Reject deleted clinic ID
    const resDelClinic = await requestJson(server, 'POST', '/api/v1/referrals', {
        token: patActiveToken,
        body: {
            isFriendReferral: true,
            autoCreateReferredPatient: false,
            referredPatientName: 'Fresh Friend',
            referredPatientMobile: '9876508888',
            requiredSpecialist: 'Cardiology',
            clinicalComplaint: 'Clinic referral',
            clinicId: IDS.clinicDeleted,
        }
    });
    assert.equal(resDelClinic.status, 400);
    assert.equal(resDelClinic.body.code, 'CLINIC_ACCOUNT_DELETED');

    // 4f. Reject deleted caller (referral source)
    const resDelCaller = await requestJson(server, 'POST', '/api/v1/referrals', {
        token: docDeletedToken,
        body: baseBody
    });
    assert.equal(resDelCaller.status, 403);
    assert.equal(resDelCaller.body.code, 'REFERRER_ACCOUNT_DELETED');

    // 4g. Temporarily deactivated (Unavailable) doctor returns 409 unavailable (NOT deleted 400)
    const resTempDeactDoc = await requestJson(server, 'POST', '/api/v1/referrals', {
        token: docActiveToken,
        body: { ...baseBody, doctorId: IDS.specDeactivatedDentist }
    });
    assert.equal(resTempDeactDoc.status, 409);
    assert.equal(resTempDeactDoc.body.unavailable, true);

    // 4h. Active doctor + active patient -> succeeds normally!
    const resOk = await requestJson(server, 'POST', '/api/v1/referrals', {
        token: docActiveToken,
        body: baseBody
    });
    assert.equal(resOk.status, 201);
    assert.equal(resOk.body.success, true);
    assert.equal(resOk.body.referral.referredPatientAccountDeleted, false);
    assert.equal(resOk.body.referral.doctorAccountDeleted, false);
});

test('5. Existing historical referral records remain intact and expose deleted account status flags cleanly', async () => {
    // Receiving active doctor views incoming historical referral whose patient was later soft-deleted
    const docReceived = await requestJson(server, 'GET', '/api/v1/referrals/doctor', { token: specActiveToken });
    assert.equal(docReceived.status, 200);
    const histPatRef = docReceived.body.referrals.find((r) => r.id === IDS.histRefDeletedPatient);
    assert.ok(histPatRef, 'Historical referral for deleted patient must remain intact');
    assert.equal(histPatRef.referredPatientName, 'Bhavna SoftDeletedPatient');
    assert.equal(histPatRef.referredPatientAccountDeleted, true);
    assert.equal(histPatRef.referredPatientAccountStatus, 'DELETED');
    assert.equal(histPatRef.doctorAccountDeleted, false);

    // Sending doctor views sent historical referral whose receiving doctor was later permanently deleted
    const myRefs = await requestJson(server, 'GET', '/api/v1/referrals/my-referrals', { token: docActiveToken });
    assert.equal(myRefs.status, 200);
    const histDocRef = myRefs.body.referrals.find((r) => r.id === IDS.histRefDeletedDoctor);
    assert.ok(histDocRef, 'Historical referral for permanently deleted doctor must remain intact');
    assert.equal(histDocRef.doctorAccountDeleted, true);
    assert.equal(histDocRef.doctorAccountStatus, 'DELETED');
});
