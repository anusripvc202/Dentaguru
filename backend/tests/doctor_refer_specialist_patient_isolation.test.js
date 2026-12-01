const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_doc_refer_patient_isolation_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    docAUser: '11111111-1111-4111-8111-111111111101',
    docADentist: '11111111-1111-4111-8111-111111111201',
    docBUser: '22222222-2222-4222-8222-222222222102',
    docBDentist: '22222222-2222-4222-8222-222222222202',
    specUser: '33333333-3333-4333-8333-333333333103',
    specDentist: '33333333-3333-4333-8333-333333333203',
    spec2User: '33333333-3333-4333-8333-333333333104',
    spec2Dentist: '33333333-3333-4333-8333-333333333204',
    patA1: '44444444-4444-4444-8444-444444444101',
    patB1: '55555555-5555-4555-8555-555555555102',
    patShared: '66666666-6666-4666-8666-666666666103',
    existingRef: '77777777-7777-4777-8777-777777777101',
};

const dbState = {
    users: [
        { id: IDS.docAUser, name: 'Dr. Alpha One', email: 'doca@gshealth.test', phone: '9000000001', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.docBUser, name: 'Dr. Beta Two', email: 'docb@gshealth.test', phone: '9000000002', role: 'DOCTOR', status: 'ACTIVE', city: 'Bengaluru' },
        { id: IDS.specUser, name: 'Dr. Specialist Target', email: 'spec@gshealth.test', phone: '9000000003', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.spec2User, name: 'Dr. Priya Ortho', email: 'spec2@gshealth.test', phone: '9000000004', role: 'DOCTOR', status: 'ACTIVE', city: 'Mumbai' },
        { id: IDS.patA1, name: 'Aarav AlphaPatient', email: 'a1@gshealth.test', phone: '9876501111', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500081', age: '32', gender: 'Male' },
        { id: IDS.patB1, name: 'Bhavna BetaPatient', email: 'b1@gshealth.test', phone: '9876502222', role: 'Patient', status: 'ACTIVE', city: 'Bengaluru', pincode: '560038', age: '29', gender: 'Female' },
        { id: IDS.patShared, name: 'Charan SharedPatient', email: 'shared@gshealth.test', phone: '9876503333', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034', age: '41', gender: 'Male' },
    ],
    dentists: [
        { id: IDS.docADentist, user_id: IDS.docAUser, speciality: 'General Medicine', qualifications: 'MBBS, MD', availability_status: 'Available', is_available: true, city: 'Hyderabad' },
        { id: IDS.docBDentist, user_id: IDS.docBUser, speciality: 'Dermatology', qualifications: 'MBBS, MD', availability_status: 'Available', is_available: true, city: 'Bengaluru' },
        { id: IDS.specDentist, user_id: IDS.specUser, name: 'Dr. Specialist Target', speciality: 'Cardiology', qualifications: 'MBBS, MD, DM', clinic_name: 'Metro Heart Centre', clinic_address: 'Banjara Hills Road 12', availability_status: 'Available', is_available: true, city: 'Hyderabad', pincode: '500034' },
        { id: IDS.spec2Dentist, user_id: IDS.spec2User, name: 'Dr. Priya Ortho', speciality: 'Orthopedics', qualifications: 'MBBS, MS Ortho', clinic_name: 'Apex Ortho Clinic', clinic_address: 'Bandra West', availability_status: 'Available', is_available: true, city: 'Mumbai', pincode: '400050' },
    ],
    appointments: [
        // Patient A1 belongs ONLY to Doctor A
        { id: 'appt-a1', patient_id: IDS.patA1, dentist_id: IDS.docADentist, status: 'Confirmed', appointment_date: '2026-11-28', time_slot: '10:00 AM' },
        // Patient Shared belongs to Doctor A (via appointment) AND Doctor B (via patient_doctors)
        { id: 'appt-shared-a', patient_id: IDS.patShared, dentist_id: IDS.docADentist, status: 'Completed', appointment_date: '2026-11-25', time_slot: '11:00 AM' },
    ],
    patient_problem_requests: [
        // Patient B1 belongs ONLY to Doctor B
        { id: 'pr-b1', patient_id: IDS.patB1, patient_name: 'Bhavna BetaPatient', patient_phone: '9876502222', suggested_dentist_id: IDS.docBDentist, status: 'Assigned', city: 'Bengaluru', pincode: '560038' },
    ],
    dentist_suggestions: [],
    patient_doctors: [
        // Patient Shared also has a legitimate relationship with Doctor B
        { id: 'pd-shared-b', patient_id: IDS.patShared, doctor_id: IDS.docBDentist },
    ],
    doctor_favourite_doctors: [],
    medical_records: [],
    clinics: [],
    notifications: [],
    referrals: [
        {
            id: IDS.existingRef,
            referrer_patient_id: IDS.docAUser,
            referrer_id: IDS.docAUser,
            referred_patient_id: IDS.patA1,
            referred_user_id: IDS.patA1,
            referred_patient_name: 'Aarav AlphaPatient',
            referred_patient_mobile: '9876501111',
            doctor_id: IDS.specDentist,
            assigned_doctor_id: IDS.specDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Existing referral record',
            status: 'Accepted',
            referral_code: 'REF-EXIST-001',
            created_at: '2026-11-20T10:00:00.000Z',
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
                if (m[2] === 'ilike') {
                    return String(row[m[1]] ?? '').toLowerCase() === m[3].toLowerCase();
                }
                return String(row[m[1]] ?? '') === m[3];
            });
        }
        return true;
    });

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        if (builder._isDelete) {
            for (let i = list.length - 1; i >= 0; i--) {
                if (matches(list[i])) list.splice(i, 1);
            }
            return { data: [], error: null };
        }
        if (pendingInsert) {
            const items = Array.isArray(pendingInsert) ? pendingInsert : [pendingInsert];
            const inserted = items.map((item, idx) => {
                if (table === 'doctor_favourite_doctors') {
                    const existing = list.find(
                        (r) => r.owner_doctor_user_id === item.owner_doctor_user_id &&
                            r.favourite_doctor_id === item.favourite_doctor_id
                    );
                    if (existing) return { ...existing };
                }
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
        upsert(payload) { pendingInsert = payload; return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        delete() { builder._isDelete = true; return builder; },
        maybeSingle() { return execute('maybeSingle'); },
        single() { return execute('single'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

const origFrom = supabaseConfig.supabaseAdmin.from.bind(supabaseConfig.supabaseAdmin);
supabaseConfig.supabaseAdmin.from = (table) => {
    if (Object.prototype.hasOwnProperty.call(dbState, table)) {
        return makeQueryBuilder(table);
    }
    return origFrom(table);
};

const origGetUser = supabaseConfig.supabase.auth.getUser.bind(supabaseConfig.supabase.auth);
supabaseConfig.supabase.auth.getUser = async () => ({ data: { user: null }, error: { message: 'use jwt' } });

const app = require('../src/app');

function requestJson(server, { method, path, token, body }) {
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
                    let json = {};
                    try { json = JSON.parse(raw); } catch (_) { }
                    resolve({ status: res.statusCode, body: json });
                });
            }
        );
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('Doctor Refer-to-Specialist strict patient isolation across Doctor A and Doctor B (list, search, detail, check-patient, referral creation)', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    const docAToken = jwt.sign({ id: IDS.docAUser, email: 'doca@gshealth.test', role: 'DOCTOR' }, getJwtSecret(), { expiresIn: '1h' });
    const docBToken = jwt.sign({ id: IDS.docBUser, email: 'docb@gshealth.test', role: 'DOCTOR' }, getJwtSecret(), { expiresIn: '1h' });

    try {
        // 1. Unauthenticated request to /api/v1/doctor/patients -> 401
        const unauthRes = await requestJson(server, { method: 'GET', path: '/api/v1/doctor/patients' });
        assert.equal(unauthRes.status, 401);

        // 2. Doctor A sees ONLY Patient A1 and Patient Shared (NEVER Patient B1)
        const docAListRes = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/doctor/patients',
            token: docAToken,
        });
        assert.equal(docAListRes.status, 200);
        const docAIds = docAListRes.body.patients.map((p) => p.id);
        assert.ok(docAIds.includes(IDS.patA1), 'Doctor A must see Patient A1');
        assert.ok(docAIds.includes(IDS.patShared), 'Doctor A must see Shared Patient');
        assert.ok(!docAIds.includes(IDS.patB1), 'Doctor A must NEVER see Doctor B patient B1');

        // 3. Doctor B sees ONLY Patient B1 and Patient Shared (NEVER Patient A1)
        const docBListRes = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/doctor/patients',
            token: docBToken,
        });
        assert.equal(docBListRes.status, 200);
        const docBIds = docBListRes.body.patients.map((p) => p.id);
        assert.ok(docBIds.includes(IDS.patB1), 'Doctor B must see Patient B1');
        assert.ok(docBIds.includes(IDS.patShared), 'Doctor B must see Shared Patient');
        assert.ok(!docBIds.includes(IDS.patA1), 'Doctor B must NEVER see Doctor A patient A1');

        // 4. Doctor A searching for Doctor B's patient returns 0 results
        const docASearchB = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/doctor/patients?search=Bhavna',
            token: docAToken,
        });
        assert.equal(docASearchB.status, 200);
        assert.equal(docASearchB.body.patients.length, 0);

        // 5. Doctor A parameter tampering (?doctorId=<Doctor B>) -> 403 Forbidden
        const tamperDoctorParam = await requestJson(server, {
            method: 'GET',
            path: `/api/v1/doctor/patients?doctorId=${IDS.docBDentist}`,
            token: docAToken,
        });
        assert.equal(tamperDoctorParam.status, 403);

        // 6. Direct patient detail lookup: Doctor A -> Patient B1 is 403, Doctor A -> Patient A1 is 200
        const detailForbidden = await requestJson(server, {
            method: 'GET',
            path: `/api/v1/doctor/patients/${IDS.patB1}`,
            token: docAToken,
        });
        assert.equal(detailForbidden.status, 403);
        assert.equal(detailForbidden.body.patient, undefined, 'Must not leak any patient PII on 403');

        const detailAllowed = await requestJson(server, {
            method: 'GET',
            path: `/api/v1/doctor/patients/${IDS.patA1}`,
            token: docAToken,
        });
        assert.equal(detailAllowed.status, 200);
        assert.equal(detailAllowed.body.patient.id, IDS.patA1);

        // 7. Admin patient directory remains forbidden for doctors
        const adminPatientsAsDoc = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/patients',
            token: docAToken,
        });
        assert.equal(adminPatientsAsDoc.status, 403);

        // 8. POST /api/v1/referrals/check-patient blocks Doctor A from enumerating Doctor B's patient mobile
        const checkBAsA = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals/check-patient',
            token: docAToken,
            body: { mobile: '9876502222' },
        });
        assert.equal(checkBAsA.status, 403);
        assert.equal(checkBAsA.body.patient, undefined);

        const checkAAsA = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals/check-patient',
            token: docAToken,
            body: { mobile: '9876501111' },
        });
        assert.equal(checkAAsA.status, 200);
        assert.equal(checkAAsA.body.patient.id, IDS.patA1);

        // 9. POST /api/v1/referrals: Doctor A CANNOT refer Doctor B's patient (by ID or mobile) -> 403
        const referBAsA = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientId: IDS.patB1,
                referredPatientName: 'Bhavna BetaPatient',
                referredPatientMobile: '9876502222',
                referredPatientAge: '29',
                referredPatientGender: 'Female',
                referredPatientCity: 'Bengaluru',
                referredPatientPincode: '560038',
                referredPatientLocation: 'Bengaluru',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Unauthorized cross-doctor referral attempt',
                doctorId: IDS.specDentist,
            },
        });
        assert.equal(referBAsA.status, 403);

        // 10. Doctor A CANNOT spoof referrerPatientId as Doctor B -> 403
        const spoofReferrer = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referrerPatientId: IDS.docBUser,
                referredPatientId: IDS.patB1,
                referredPatientName: 'Bhavna BetaPatient',
                referredPatientMobile: '9876502222',
                referredPatientAge: '29',
                referredPatientGender: 'Female',
                referredPatientCity: 'Bengaluru',
                referredPatientPincode: '560038',
                referredPatientLocation: 'Bengaluru',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Spoofed referrer attempt',
                doctorId: IDS.specDentist,
            },
        });
        assert.equal(spoofReferrer.status, 403);

        // 11. Doctor A CAN refer their own Patient A1 to Specialist Doctor S -> 201 Created
        const referA1Ok = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientId: IDS.patA1,
                referredPatientName: 'Aarav AlphaPatient',
                referredPatientMobile: '9876501111',
                referredPatientAge: '32',
                referredPatientGender: 'Male',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500081',
                referredPatientLocation: 'Hyderabad',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Chest discomfort, cardiac evaluation needed',
                doctorId: IDS.specDentist,
            },
        });
        assert.equal(referA1Ok.status, 201, `Expected 201, got ${referA1Ok.status}: ${JSON.stringify(referA1Ok.body)}`);
        assert.equal(referA1Ok.body.referral.referredPatientId, IDS.patA1);

        // 12. Doctor B CAN refer legitimately shared patient (Patient Shared) -> 201 Created
        const referSharedByB = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docBToken,
            body: {
                referredPatientId: IDS.patShared,
                referredPatientName: 'Charan SharedPatient',
                referredPatientMobile: '9876503333',
                referredPatientAge: '41',
                referredPatientGender: 'Male',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500034',
                referredPatientLocation: 'Hyderabad',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Multi-doctor shared patient specialist evaluation',
                doctorId: IDS.specDentist,
            },
        });
        assert.equal(referSharedByB.status, 201, `Expected 201, got ${referSharedByB.status}: ${JSON.stringify(referSharedByB.body)}`);
        assert.equal(referSharedByB.body.referral.referredPatientId, IDS.patShared);

        // 13. Existing referral record and existing patient records remain untouched and intact
        const existingRefStillThere = dbState.referrals.find((r) => r.id === IDS.existingRef);
        assert.ok(existingRefStillThere, 'Existing referral history must remain intact');
        assert.equal(existingRefStillThere.status, 'Accepted');
        assert.equal(dbState.users.filter((u) => u.role === 'Patient').length, 3, 'No patient records deleted or duplicated');

        // 14. Specialist Search: empty query NEVER returns all doctors; search matches name, speciality, clinic, location & omits private PII
        const emptySpecSearch = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/doctor/specialists/search?q=',
            token: docAToken,
        });
        assert.equal(emptySpecSearch.status, 200);
        assert.equal(emptySpecSearch.body.doctors.length, 0, 'All doctors must be hidden when search query is empty');

        const specBySpecialty = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/doctor/specialists/search?q=Cardiology',
            token: docAToken,
        });
        assert.equal(specBySpecialty.status, 200);
        assert.equal(specBySpecialty.body.doctors.length, 1);
        assert.equal(specBySpecialty.body.doctors[0].id, IDS.specDentist);
        assert.equal(specBySpecialty.body.doctors[0].clinicName, 'Metro Heart Centre');
        assert.equal(specBySpecialty.body.doctors[0].email, undefined, 'Specialist search must not expose private doctor email');
        assert.equal(specBySpecialty.body.doctors[0].phone, undefined, 'Specialist search must not expose private doctor phone');

        const specByLocation = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/doctor/specialists/search?q=Bandra',
            token: docAToken,
        });
        assert.equal(specByLocation.status, 200);
        assert.equal(specByLocation.body.doctors.length, 1);
        assert.equal(specByLocation.body.doctors[0].id, IDS.spec2Dentist);

        // Self-referral blocked (400)
        const selfRefer = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientId: IDS.patA1,
                referredPatientName: 'Aarav AlphaPatient',
                referredPatientMobile: '9876501111',
                referredPatientAge: '32',
                referredPatientGender: 'Male',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500081',
                referredPatientLocation: 'Hyderabad',
                requiredSpecialist: 'General Medicine',
                clinicalComplaint: 'Self referral attempt',
                doctorId: IDS.docADentist,
            },
        });
        assert.equal(selfRefer.status, 400);

        // 15. Per-Doctor Favourite Doctors: strict isolation between Doctor A & Doctor B, deduplication, self-favourite blocked, safe removal
        const selfFav = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/doctor/favourite-doctors',
            token: docAToken,
            body: { doctorId: IDS.docADentist },
        });
        assert.equal(selfFav.status, 400);

        const addFavA = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/doctor/favourite-doctors',
            token: docAToken,
            body: { doctorId: IDS.specDentist },
        });
        assert.equal(addFavA.status, 200);
        assert.deepEqual(addFavA.body.doctorIds, [IDS.specDentist]);

        // Duplicate add is idempotent (no duplicates!)
        const dupFavA = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/doctor/favourite-doctors',
            token: docAToken,
            body: { doctorId: IDS.specDentist },
        });
        assert.equal(dupFavA.status, 200);
        assert.equal(dupFavA.body.doctorIds.length, 1);

        // Doctor B sees empty favourites (NEVER Doctor A's favourites!)
        const favListBInitial = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/doctor/favourite-doctors',
            token: docBToken,
        });
        assert.equal(favListBInitial.status, 200);
        assert.equal(favListBInitial.body.doctors.length, 0);

        // Doctor B adds Specialist 2; Doctor A still sees only Specialist 1, Doctor B sees only Specialist 2
        await requestJson(server, {
            method: 'POST',
            path: '/api/v1/doctor/favourite-doctors',
            token: docBToken,
            body: { doctorId: IDS.spec2Dentist },
        });
        const favListA = await requestJson(server, { method: 'GET', path: '/api/v1/doctor/favourite-doctors', token: docAToken });
        const favListB = await requestJson(server, { method: 'GET', path: '/api/v1/doctor/favourite-doctors', token: docBToken });
        assert.deepEqual(favListA.body.doctorIds, [IDS.specDentist]);
        assert.deepEqual(favListB.body.doctorIds, [IDS.spec2Dentist]);

        // Doctor A parameter tampering on favourite doctors -> 403
        const tamperFav = await requestJson(server, {
            method: 'GET',
            path: `/api/v1/doctor/favourite-doctors?doctorId=${IDS.docBDentist}`,
            token: docAToken,
        });
        assert.equal(tamperFav.status, 403);

        // Doctor A removes Specialist 1 -> Doctor B's favourite Specialist 2 remains untouched
        const removeFavA = await requestJson(server, {
            method: 'DELETE',
            path: `/api/v1/doctor/favourite-doctors/${IDS.specDentist}`,
            token: docAToken,
        });
        assert.equal(removeFavA.status, 200);
        assert.equal(removeFavA.body.doctorIds.length, 0);
        const favListBAfter = await requestJson(server, { method: 'GET', path: '/api/v1/doctor/favourite-doctors', token: docBToken });
        assert.deepEqual(favListBAfter.body.doctorIds, [IDS.spec2Dentist]);
    } finally {
        supabaseConfig.supabaseAdmin.from = origFrom;
        supabaseConfig.supabase.auth.getUser = origGetUser;
        await new Promise((resolve) => server.close(resolve));
    }
});
