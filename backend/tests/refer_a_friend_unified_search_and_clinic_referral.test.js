const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_refer_search_clinic_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    patient1: '11111111-1111-4111-8111-111111111101',
    docUser1: '22222222-2222-4222-8222-222222222201',
    docUser2: '22222222-2222-4222-8222-222222222202',
    dent1: '33333333-3333-4333-8333-333333333301',
    dent2: '33333333-3333-4333-8333-333333333302',
    clinicUser1: '44444444-4444-4444-8444-444444444401',
    clinicUser2: '44444444-4444-4444-8444-444444444402',
    clinicHyd1: '55555555-5555-4555-8555-555555555501',
    clinicBlr2: '55555555-5555-4555-8555-555555555502',
};

const dbState = {
    users: [
        { id: IDS.patient1, name: 'Ananya Sharma', email: 'ananya@gshealth.test', phone: '9888800001', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034' },
        { id: IDS.docUser1, name: 'Dr. Kavitha Narayanan', email: 'kavitha@gshealth.test', phone: '9000100001', role: 'Dentist', status: 'ACTIVE' },
        { id: IDS.docUser2, name: 'Dr. Vikram Sen', email: 'vikram@gshealth.test', phone: '9000100002', role: 'Dentist', status: 'ACTIVE' },
        { id: IDS.clinicUser1, name: 'GS Heart & Care Clinic', email: 'heart@gshealth.test', phone: '9000200001', role: 'Clinic', status: 'ACTIVE' },
        { id: IDS.clinicUser2, name: 'Smile Craft Dental Centre', email: 'smile@gshealth.test', phone: '9000200002', role: 'Clinic', status: 'ACTIVE' },
    ],
    clinics: [
        {
            id: IDS.clinicHyd1,
            user_id: IDS.clinicUser1,
            clinic_name: 'GS Heart & Care Clinic',
            clinic_address: 'Road No. 12, Banjara Hills',
            location: 'Road No. 12, Banjara Hills',
            city: 'Hyderabad',
            district: 'Hyderabad',
            state: 'Telangana',
            pincode: '500034',
            phone: '9000200001',
            verification_status: 'APPROVED',
            services: ['Cardiology', 'ECG'],
        },
        {
            id: IDS.clinicBlr2,
            user_id: IDS.clinicUser2,
            clinic_name: 'Smile Craft Dental Centre',
            clinic_address: '100 Feet Road, Indiranagar',
            location: '100 Feet Road, Indiranagar',
            city: 'Bengaluru',
            district: 'Bengaluru Urban',
            state: 'Karnataka',
            pincode: '560038',
            phone: '9000200002',
            verification_status: 'APPROVED',
            services: ['Orthodontics', 'Dental Implants'],
        },
    ],
    dentists: [
        {
            id: IDS.dent1,
            user_id: IDS.docUser1,
            clinic_id: IDS.clinicHyd1,
            name: 'Dr. Kavitha Narayanan',
            specialty: 'Cardiology',
            speciality: 'Cardiology',
            qualification: 'MD Cardiology',
            clinic_name: 'GS Heart & Care Clinic',
            clinic_address: 'Road No. 12, Banjara Hills',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500034',
            phone: '9000100001',
            status: 'Available',
            is_available: true,
            verification_status: 'APPROVED',
        },
        {
            id: IDS.dent2,
            user_id: IDS.docUser2,
            clinic_id: IDS.clinicBlr2,
            name: 'Dr. Vikram Sen',
            specialty: 'Orthodontics',
            speciality: 'Orthodontics',
            qualification: 'MDS Orthodontics',
            clinic_name: 'Smile Craft Dental Centre',
            clinic_address: '100 Feet Road, Indiranagar',
            city: 'Bengaluru',
            state: 'Karnataka',
            pincode: '560038',
            phone: '9000100002',
            status: 'Available',
            is_available: true,
            verification_status: 'APPROVED',
        },
    ],
    referrals: [],
    notifications: [],
};

function makeQueryBuilder(table) {
    const filters = [];
    let pendingInsert = null;
    let pendingUpdate = null;
    let orderCol = null;
    let orderAsc = true;
    let maxRows = null;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'ilike') {
            const needle = String(f.val ?? '').replace(/%/g, '').toLowerCase();
            return String(row[f.col] ?? '').toLowerCase().includes(needle);
        }
        if (f.type === 'or') {
            return f.expr.split(',').some((clause) => {
                const m = clause.trim().match(/^(\w+)\.eq\.(.+)$/);
                if (!m) return false;
                return String(row[m[1]] ?? '') === m[2];
            });
        }
        return true;
    });

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        if (pendingInsert) {
            const items = Array.isArray(pendingInsert) ? pendingInsert : [pendingInsert];
            const inserted = items.map((item) => {
                const row = {
                    id: item.id || `${table}_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`,
                    created_at: new Date().toISOString(),
                    ...item,
                };
                list.push(row);
                return { ...row };
            });
            if (singleMode === 'single' || singleMode === 'maybeSingle') {
                return { data: inserted[0] || null, error: null };
            }
            return { data: inserted, error: null };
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

        let result = list.filter(matches).map((r) => {
            const copy = { ...r };
            if (table === 'dentists') {
                const u = dbState.users.find((x) => x.id === r.user_id);
                const c = dbState.clinics.find((x) => x.id === r.clinic_id);
                if (u) copy.users = { ...u };
                if (c) copy.clinics = { ...c };
            }
            return copy;
        });
        if (orderCol) {
            result.sort((a, b) => {
                const av = String(a[orderCol] ?? '');
                const bv = String(b[orderCol] ?? '');
                return orderAsc ? av.localeCompare(bv) : bv.localeCompare(av);
            });
        }
        if (maxRows != null) result = result.slice(0, maxRows);

        if (singleMode === 'single' || singleMode === 'maybeSingle') {
            return { data: result[0] || null, error: null };
        }
        return { data: result, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(col, val) { filters.push({ type: 'eq', col, val }); return builder; },
        ilike(col, val) { filters.push({ type: 'ilike', col, val }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        order(col, opts = {}) { orderCol = col; orderAsc = opts.ascending !== false; return builder; },
        limit(n) { maxRows = n; return builder; },
        insert(payload) { pendingInsert = payload; return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        maybeSingle() { return execute('maybeSingle'); },
        single() { return execute('single'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

const origSupabaseAdminFrom = supabaseConfig.supabaseAdmin.from.bind(supabaseConfig.supabaseAdmin);
supabaseConfig.supabaseAdmin.from = (table) => {
    if (['users', 'clinics', 'dentists', 'referrals', 'notifications'].includes(table)) {
        return makeQueryBuilder(table);
    }
    return origSupabaseAdminFrom(table);
};

const origGetUser = supabaseConfig.supabase.auth.getUser.bind(supabaseConfig.supabase.auth);
supabaseConfig.supabase.auth.getUser = async () => ({ data: { user: null }, error: { message: 'use jwt' } });

const app = require('../src/app');

function makeToken(user) {
    return jwt.sign({ id: user.id, email: user.email, role: user.role }, getJwtSecret(), { expiresIn: '1h' });
}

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

test('Unified Refer a Friend search supports doctor name, speciality, clinic name, pincode & address, and saves both Doctor and Clinic referrals cleanly', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        const patientToken = makeToken(dbState.users[0]);

        // 1. Search by Doctor Name
        const byDocName = await requestJson(server, { method: 'GET', path: '/api/v1/referrals/search?q=Kavitha', token: patientToken });
        assert.equal(byDocName.status, 200);
        assert.equal(byDocName.body.doctors.length, 1);
        assert.equal(byDocName.body.doctors[0].name, 'Dr. Kavitha Narayanan');
        assert.equal(byDocName.body.doctors[0].clinicName, 'GS Heart & Care Clinic');

        // 2. Search by Doctor Speciality
        const bySpec = await requestJson(server, { method: 'GET', path: '/api/v1/referrals/search?q=Orthodontics', token: patientToken });
        assert.equal(bySpec.status, 200);
        assert.equal(bySpec.body.doctors.length, 1);
        assert.equal(bySpec.body.doctors[0].name, 'Dr. Vikram Sen');
        assert.equal(bySpec.body.clinics.length, 1);
        assert.equal(bySpec.body.clinics[0].clinicName, 'Smile Craft Dental Centre');

        // 3. Search by Clinic Name
        const byClinicName = await requestJson(server, { method: 'GET', path: '/api/v1/referrals/search?q=Smile%20Craft', token: patientToken });
        assert.equal(byClinicName.status, 200);
        assert.equal(byClinicName.body.clinics.length, 1);
        assert.equal(byClinicName.body.clinics[0].id, IDS.clinicBlr2);
        assert.equal(byClinicName.body.clinics[0].associatedDoctors.length, 1);
        assert.equal(byClinicName.body.clinics[0].associatedDoctors[0].name, 'Dr. Vikram Sen');

        // 4. Search by Clinic Pincode
        const byPincode = await requestJson(server, { method: 'GET', path: '/api/v1/referrals/search?q=560038', token: patientToken });
        assert.equal(byPincode.status, 200);
        assert.equal(byPincode.body.clinics.length, 1);
        assert.equal(byPincode.body.clinics[0].pincode, '560038');
        assert.equal(byPincode.body.doctors.length, 1);
        assert.equal(byPincode.body.doctors[0].pincode, '560038');

        // 5. Search by Clinic Address
        const byAddress = await requestJson(server, { method: 'GET', path: '/api/v1/referrals/search?q=Banjara%20Hills', token: patientToken });
        assert.equal(byAddress.status, 200);
        assert.equal(byAddress.body.clinics.length, 1);
        assert.equal(byAddress.body.clinics[0].id, IDS.clinicHyd1);
        assert.equal(byAddress.body.doctors.length, 1);
        assert.equal(byAddress.body.doctors[0].id, IDS.dent1);

        // 6. Create Doctor Referral -> retains existing doctor referral workflow
        const docRefRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: patientToken,
            body: {
                referredPatientName: 'Amit Verma',
                referredPatientMobile: '9876501111',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Chest checkup',
                isFriendReferral: true,
                autoCreateReferredPatient: false,
                doctorId: IDS.dent1,
                clinicId: IDS.clinicHyd1,
                doctorName: 'Dr. Kavitha Narayanan',
                doctorClinicName: 'GS Heart & Care Clinic',
            },
        });
        assert.equal(docRefRes.status, 201);
        assert.equal(docRefRes.body.referral.doctorId, IDS.dent1);
        assert.equal(docRefRes.body.referral.clinicId, IDS.clinicHyd1);

        // Duplicate doctor referral blocked (409)
        const docRefDup = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: patientToken,
            body: {
                referredPatientName: 'Amit Verma',
                referredPatientMobile: '9876501111',
                requiredSpecialist: 'Cardiology',
                isFriendReferral: true,
                autoCreateReferredPatient: false,
                doctorId: IDS.dent1,
            },
        });
        assert.equal(docRefDup.status, 409);

        // 7. Create Clinic Referral (clinicId set, NO doctorId) -> associates referral with clinic cleanly
        const clinicRefRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: patientToken,
            body: {
                referredPatientName: 'Sneha Kulkarni',
                referredPatientMobile: '9876502222',
                requiredSpecialist: 'Orthodontics',
                clinicalComplaint: 'Braces consultation at Indiranagar clinic',
                isFriendReferral: true,
                autoCreateReferredPatient: false,
                clinicId: IDS.clinicBlr2,
                clinicName: 'Smile Craft Dental Centre',
                clinicAddress: '100 Feet Road, Indiranagar',
                doctorCity: 'Bengaluru',
                doctorPincode: '560038',
            },
        });
        assert.equal(clinicRefRes.status, 201);
        assert.equal(clinicRefRes.body.referral.clinicId, IDS.clinicBlr2);
        assert.equal(clinicRefRes.body.referral.doctorClinicName, 'Smile Craft Dental Centre');

        // Duplicate clinic referral blocked (409)
        const clinicRefDup = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: patientToken,
            body: {
                referredPatientName: 'Sneha Kulkarni',
                referredPatientMobile: '9876502222',
                requiredSpecialist: 'Orthodontics',
                isFriendReferral: true,
                autoCreateReferredPatient: false,
                clinicId: IDS.clinicBlr2,
                clinicName: 'Smile Craft Dental Centre',
            },
        });
        assert.equal(clinicRefDup.status, 409);

        // 8. Both doctor & clinic referrals appear in patient's My Referrals
        const myRefs = await requestJson(server, { method: 'GET', path: '/api/v1/referrals/my-referrals', token: patientToken });
        assert.equal(myRefs.status, 200);
        assert.equal(myRefs.body.referrals.length, 2);
        assert.equal(myRefs.body.referrals.some((r) => r.doctorId === IDS.dent1), true);
        assert.equal(myRefs.body.referrals.some((r) => r.clinicId === IDS.clinicBlr2 && !r.doctorId), true);
    } finally {
        await new Promise((resolve) => server.close(resolve));
    }
});

test('Unified Refer a Friend search matches doctor mobile, clinic contact number, formatted +91/partial numbers, and excludes inactive/unapproved doctors', async () => {
    const extraIds = {
        docPhoneUser: '22222222-2222-4222-8222-222222222291',
        docPhoneDent: '33333333-3333-4333-8333-333333333391',
        docInactiveUser: '22222222-2222-4222-8222-222222222292',
        docInactiveDent: '33333333-3333-4333-8333-333333333392',
        docPendingUser: '22222222-2222-4222-8222-222222222293',
        docPendingDent: '33333333-3333-4333-8333-333333333393',
    };

    dbState.users.push(
        { id: extraIds.docPhoneUser, name: 'Dr. Ramesh Rao', email: 'ramesh@gshealth.test', phone: '8985732916', role: 'Dentist', status: 'ACTIVE' },
        { id: extraIds.docInactiveUser, name: 'Dr. Inactive Hidden', email: 'inactive@gshealth.test', phone: '8985700001', role: 'Dentist', status: 'INACTIVE' },
        { id: extraIds.docPendingUser, name: 'Dr. Pending Unapproved', email: 'pending@gshealth.test', phone: '8985700002', role: 'Dentist', status: 'ACTIVE' },
    );
    dbState.dentists.push(
        {
            id: extraIds.docPhoneDent,
            user_id: extraIds.docPhoneUser,
            name: 'Dr. Ramesh Rao',
            specialty: 'General Medicine',
            speciality: 'General Medicine',
            qualification: 'MBBS, MD',
            clinic_name: 'Rao Independent Practice',
            clinic_address: 'Jubilee Hills',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500033',
            phone: '8985732916',
            status: 'Available',
            is_available: true,
            verification_status: 'APPROVED',
        },
        {
            id: extraIds.docInactiveDent,
            user_id: extraIds.docInactiveUser,
            name: 'Dr. Inactive Hidden',
            specialty: 'Cardiology',
            clinic_name: 'Hidden Clinic',
            pincode: '500033',
            phone: '8985700001',
            clinic_phone: '8985700001',
            status: 'Available',
            is_available: true,
            verification_status: 'APPROVED',
        },
        {
            id: extraIds.docPendingDent,
            user_id: extraIds.docPendingUser,
            name: 'Dr. Pending Unapproved',
            specialty: 'Cardiology',
            clinic_name: 'Pending Clinic',
            pincode: '500033',
            phone: '8985700002',
            clinic_phone: '8985700002',
            status: 'Available',
            is_available: true,
            verification_status: 'PENDING_VERIFICATION',
        },
    );

    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        const patientToken = makeToken(dbState.users[0]);

        // 1. Exact doctor mobile search (registered phone fallback without exposing private phone in response)
        const byDocPhone = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/referrals/search?q=8985732916',
            token: patientToken,
        });
        assert.equal(byDocPhone.status, 200);
        assert.equal(byDocPhone.body.doctors.length, 1);
        assert.equal(byDocPhone.body.doctors[0].id, extraIds.docPhoneDent);
        assert.equal(byDocPhone.body.doctors[0].phone, '');
        assert.equal(byDocPhone.body.doctors[0].personalPhone, undefined);

        // 2. Formatted +91 and spaced doctor mobile search
        const byFormattedDocPhone = await requestJson(server, {
            method: 'GET',
            path: `/api/v1/referrals/search?q=${encodeURIComponent('+91 89857 32916')}`,
            token: patientToken,
        });
        assert.equal(byFormattedDocPhone.status, 200);
        assert.equal(byFormattedDocPhone.body.doctors.length, 1);
        assert.equal(byFormattedDocPhone.body.doctors[0].id, extraIds.docPhoneDent);

        // 3. Clinic contact number search (exact, hyphenated, and partial digits)
        const byClinicPhone = await requestJson(server, {
            method: 'GET',
            path: `/api/v1/referrals/search?q=${encodeURIComponent('+91 90002-00002')}`,
            token: patientToken,
        });
        assert.equal(byClinicPhone.status, 200);
        assert.equal(byClinicPhone.body.clinics.some((c) => c.id === IDS.clinicBlr2), true);

        const byPartialClinicPhone = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/referrals/search?q=900020',
            token: patientToken,
        });
        assert.equal(byPartialClinicPhone.status, 200);
        assert.equal(byPartialClinicPhone.body.clinics.length, 2);

        // 4. Inactive and unapproved doctors must NEVER be returned even on exact mobile prefix search
        const excludedCheck = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/referrals/search?q=898570',
            token: patientToken,
        });
        assert.equal(excludedCheck.status, 200);
        assert.equal(excludedCheck.body.doctors.length, 0);
    } finally {
        supabaseConfig.supabaseAdmin.from = origSupabaseAdminFrom;
        supabaseConfig.supabase.auth.getUser = origGetUser;
        await new Promise((resolve) => server.close(resolve));
    }
});
