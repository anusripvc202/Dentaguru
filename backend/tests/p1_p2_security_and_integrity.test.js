/**
 * GS Health — P1 Security & Doctor Profile Sync Regression Tests
 *
 * Strictly isolated in-memory mocks (zero Supabase connections, zero SQL, zero DB mutations).
 * Covers:
 *   1. Missing JWT & Invalid JWT rejected (401/403) across ALL scheduling/availability mutations,
 *      while public GET availability routes remain accessible.
 *   2. Wrong role (Patient), unauthorized doctor IDs, unlinked doctor bypass removal
 *      (former `if (!dentist) return true`), and Main-Admin-only global scheduling rules.
 *   3. Sub-Admin strict district-level authorization on doctor availability mutations.
 *   4. clinicController.updateDoctorProfile() fails truthfully when User sync throws or
 *      returns null, while preserving dentists-only updates on legitimate unlinked legacy doctors.
 *
 * Run: node --test tests/p1_p2_security_and_integrity.test.js
 */

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'gs_health_p1_p2_security_test_secret_123456789';

const app = require('../src/app');
const Schemas = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');

function signToken(user) {
    return jwt.sign(
        { id: user.id, email: user.email || '', name: user.name || '', role: user.role },
        process.env.JWT_SECRET,
        { expiresIn: '1h' }
    );
}

function createRequester(server) {
    const { port } = server.address();
    return (method, urlPath, headers = {}, body = null) => new Promise((resolve, reject) => {
        const payload = body ? JSON.stringify(body) : null;
        const req = http.request({
            hostname: '127.0.0.1',
            port,
            path: urlPath,
            method,
            headers: {
                ...(payload ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) } : {}),
                ...headers,
            },
        }, (res) => {
            let raw = '';
            res.on('data', (c) => { raw += c; });
            res.on('end', () => {
                let json = {};
                try { json = raw ? JSON.parse(raw) : {}; } catch (_) { json = { raw }; }
                resolve({ status: res.statusCode, json });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('P1 Security & Doctor Profile Sync Hardening (Isolated In-Memory Mocks)', async (t) => {
    const orig = {
        dentistFindById: Schemas.Dentist.findById,
        dentistFindOne: Schemas.Dentist.findOne,
        dentistFindByIdAndUpdate: Schemas.Dentist.findByIdAndUpdate,
        userFindById: Schemas.User.findById,
        userFindOne: Schemas.User.findOne,
        userFindByIdAndUpdate: Schemas.User.findByIdAndUpdate,
        clinicFindById: Schemas.Clinic.findById,
        clinicFindOne: Schemas.Clinic.findOne,
        clinicCreate: Schemas.Clinic.create,
        clinicUpdate: Schemas.Clinic.findByIdAndUpdate,
        subAdminGetDistricts: Schemas.SubAdminDistrict.getDistrictsForSubAdmin,
        daResolveCanonical: Schemas.DoctorAvailability.resolveCanonicalIds,
        daGetSchedule: Schemas.DoctorAvailability.getSchedule,
        daSaveSchedule: Schemas.DoctorAvailability.saveSchedule,
        daFindOne: Schemas.DoctorAvailability.findOne,
        daFind: Schemas.DoctorAvailability.find,
        daUpsert: Schemas.DoctorAvailability.upsert,
        daDeleteOne: Schemas.DoctorAvailability.deleteOne,
        daGetBlockedSlots: Schemas.DoctorAvailability.getBlockedSlotsForDate,
        daSaveBlockedSlots: Schemas.DoctorAvailability.saveBlockedSlotsForDate,
        apptFind: Schemas.Appointment.find,
    };

    const IDS = {
        mainAdmin: '11111111-1111-4111-8111-111111111111',
        subAdminHyd: '22222222-2222-4222-8222-222222222221',
        subAdminEmpty: '22222222-2222-4222-8222-222222222222',
        patient: '33333333-3333-4333-8333-333333333333',
        docHydUser: '44444444-4444-4444-8444-444444444441',
        docHydTable: '44444444-4444-4444-8444-ddddddddddd1',
        docMumUser: '44444444-4444-4444-8444-444444444442',
        docMumTable: '44444444-4444-4444-8444-ddddddddddd2',
        unlinkedDocUser: '44444444-4444-4444-8444-444444444499',
        legacyUnlinkedDocTable: '44444444-4444-4444-8444-ddddddddddd9',
    };

    const dbUsers = new Map([
        [IDS.mainAdmin, { id: IDS.mainAdmin, name: 'Main Admin', role: 'Admin', status: 'ACTIVE' }],
        [IDS.subAdminHyd, { id: IDS.subAdminHyd, name: 'Hyd Coordinator', role: 'Sub-Admin', status: 'ACTIVE' }],
        [IDS.subAdminEmpty, { id: IDS.subAdminEmpty, name: 'Unassigned Coordinator', role: 'Sub-Admin', status: 'ACTIVE' }],
        [IDS.patient, { id: IDS.patient, name: 'Patient A', role: 'Patient', status: 'ACTIVE' }],
        [IDS.docHydUser, { id: IDS.docHydUser, name: 'Dr. Hyd', role: 'Dentist', status: 'ACTIVE', city: 'Hyderabad', state: 'Telangana', pincode: '500001', device_token: '{}' }],
        [IDS.docMumUser, { id: IDS.docMumUser, name: 'Dr. Mum', role: 'Dentist', status: 'ACTIVE', city: 'Mumbai', state: 'Maharashtra', pincode: '400001', device_token: '{}' }],
        [IDS.unlinkedDocUser, { id: IDS.unlinkedDocUser, name: 'Dr. NoRow', role: 'Dentist', status: 'ACTIVE' }],
    ]);

    const dbDentists = new Map([
        [IDS.docHydTable, { id: IDS.docHydTable, user_id: IDS.docHydUser, name: 'Dr. Hyd', speciality: 'Cardiology', city: 'Hyderabad', state: 'Telangana', pincode: '500001', district: 'Hyderabad', availability_status: 'Available', is_available: true }],
        [IDS.docMumTable, { id: IDS.docMumTable, user_id: IDS.docMumUser, name: 'Dr. Mum', speciality: 'Orthopedics', city: 'Mumbai', state: 'Maharashtra', pincode: '400001', district: 'Mumbai', availability_status: 'Available', is_available: true }],
        [IDS.legacyUnlinkedDocTable, { id: IDS.legacyUnlinkedDocTable, user_id: null, name: 'Dr. Legacy', speciality: 'General Medicine', city: 'Hyderabad', state: 'Telangana', pincode: '500001', availability_status: 'Available', is_available: true }],
    ]);

    const savedSchedules = new Map();

    Schemas.User.findById = async (id) => dbUsers.get(String(id)) || null;
    Schemas.User.findOne = async (q) => {
        for (const u of dbUsers.values()) {
            if (q?.email && String(u.email || '').toLowerCase() === String(q.email).toLowerCase()) return u;
            if (q?.id && u.id === q.id) return u;
        }
        return null;
    };
    Schemas.User.findByIdAndUpdate = async (id, patch) => {
        const u = dbUsers.get(String(id));
        if (!u) return null;
        const next = { ...u, ...patch };
        dbUsers.set(String(id), next);
        return next;
    };

    Schemas.Dentist.findById = async (id) => {
        const direct = dbDentists.get(String(id));
        if (direct) return direct;
        for (const d of dbDentists.values()) {
            if (d.user_id && String(d.user_id) === String(id)) return d;
        }
        return null;
    };
    Schemas.Dentist.findOne = async (q) => {
        for (const d of dbDentists.values()) {
            if (q?.id && String(d.id) === String(q.id)) return d;
            if (q?.user_id && String(d.user_id) === String(q.user_id)) return d;
            if (Array.isArray(q?.$or)) {
                for (const cond of q.$or) {
                    if (cond.id && String(d.id) === String(cond.id)) return d;
                    if (cond.user_id && String(d.user_id) === String(cond.user_id)) return d;
                }
            }
        }
        return null;
    };
    Schemas.Dentist.findByIdAndUpdate = async (id, patch) => {
        const existing = dbDentists.get(String(id));
        if (!existing) return null;
        const next = { ...existing, ...patch };
        dbDentists.set(String(id), next);
        return next;
    };
    Schemas.Clinic.findById = async () => null;
    Schemas.Clinic.findOne = async () => null;
    Schemas.Clinic.create = async (p) => ({ id: 'cln-mock-1', ...p });
    Schemas.Clinic.findByIdAndUpdate = async (id, p) => ({ id, ...p });

    Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async (userId) => {
        if (String(userId) === IDS.subAdminHyd) {
            return [{ id: 'dist-hyd', name: 'Hyderabad', state: 'Telangana', is_active: true }];
        }
        return [];
    };

    Schemas.DoctorAvailability.resolveCanonicalIds = async (target) => {
        const d = await Schemas.Dentist.findById(target);
        return {
            dentistTableId: d ? d.id : String(target),
            userTableId: d ? d.user_id : null,
        };
    };
    Schemas.DoctorAvailability.getSchedule = async (did) => savedSchedules.get(String(did)) || {
        workingDays: ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday'],
        startTime: '09:00 AM',
        endTime: '05:00 PM',
        slotDurationMinutes: 30,
        isConfigured: true,
    };
    Schemas.DoctorAvailability.saveSchedule = async (did, sched) => {
        savedSchedules.set(String(did), sched);
        return sched;
    };
    Schemas.DoctorAvailability.findOne = async () => null;
    Schemas.DoctorAvailability.find = async () => [];
    Schemas.DoctorAvailability.upsert = async (doc) => ({ id: 'da-1', ...doc });
    Schemas.DoctorAvailability.deleteOne = async () => ({ deleted: true });
    Schemas.DoctorAvailability.getBlockedSlotsForDate = async () => [];
    Schemas.DoctorAvailability.saveBlockedSlotsForDate = async (_d, _dt, list) => list;
    Schemas.Appointment.find = async () => [];

    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });
    const request = createRequester(server);

    const adminTok = signToken(dbUsers.get(IDS.mainAdmin));
    const subHydTok = signToken(dbUsers.get(IDS.subAdminHyd));
    const subEmptyTok = signToken(dbUsers.get(IDS.subAdminEmpty));
    const patientTok = signToken(dbUsers.get(IDS.patient));
    const docHydTok = signToken(dbUsers.get(IDS.docHydUser));
    const docMumTok = signToken(dbUsers.get(IDS.docMumUser));
    const unlinkedDocTok = signToken(dbUsers.get(IDS.unlinkedDocUser));

    t.after(async () => {
        await new Promise((resolve) => server.close(resolve));
        Schemas.Dentist.findById = orig.dentistFindById;
        Schemas.Dentist.findOne = orig.dentistFindOne;
        Schemas.Dentist.findByIdAndUpdate = orig.dentistFindByIdAndUpdate;
        Schemas.User.findById = orig.userFindById;
        Schemas.User.findOne = orig.userFindOne;
        Schemas.User.findByIdAndUpdate = orig.userFindByIdAndUpdate;
        Schemas.Clinic.findById = orig.clinicFindById;
        Schemas.Clinic.findOne = orig.clinicFindOne;
        Schemas.Clinic.create = orig.clinicCreate;
        Schemas.Clinic.findByIdAndUpdate = orig.clinicUpdate;
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = orig.subAdminGetDistricts;
        Schemas.DoctorAvailability.resolveCanonicalIds = orig.daResolveCanonical;
        Schemas.DoctorAvailability.getSchedule = orig.daGetSchedule;
        Schemas.DoctorAvailability.saveSchedule = orig.daSaveSchedule;
        Schemas.DoctorAvailability.findOne = orig.daFindOne;
        Schemas.DoctorAvailability.find = orig.daFind;
        Schemas.DoctorAvailability.upsert = orig.daUpsert;
        Schemas.DoctorAvailability.deleteOne = orig.daDeleteOne;
        Schemas.DoctorAvailability.getBlockedSlotsForDate = orig.daGetBlockedSlots;
        Schemas.DoctorAvailability.saveBlockedSlotsForDate = orig.daSaveBlockedSlots;
        Schemas.Appointment.find = orig.apptFind;
    });

    await t.test('1. Missing JWT and Invalid JWT are rejected across all availability/scheduling mutation routes while public GET routes stay open', async () => {
        const mutations = [
            ['PUT', '/api/v1/scheduling/rules', { defaultSlotIntervalMinutes: 30 }],
            ['PATCH', '/api/v1/scheduling/rules', { defaultSlotIntervalMinutes: 30 }],
            ['POST', '/api/v1/doctor-availability', { dentistId: IDS.docHydTable, date: '2026-12-28', startTime: '09:00 AM', endTime: '05:00 PM' }],
            ['PUT', '/api/v1/doctor-availability/schedule', { dentistId: IDS.docHydTable, workingDays: ['Monday'], startTime: '09:00 AM', endTime: '05:00 PM' }],
            ['PUT', '/api/v1/doctor-availability/settings', { dentistId: IDS.docHydTable, workingDays: ['Monday'], startTime: '09:00 AM', endTime: '05:00 PM' }],
            ['POST', '/api/v1/doctor-availability/block-date', { dentistId: IDS.docHydTable, date: '2026-12-28' }],
            ['PATCH', '/api/v1/doctor-availability/block-date', { dentistId: IDS.docHydTable, date: '2026-12-28', isBlocked: true }],
            ['DELETE', `/api/v1/doctor-availability/block-date?dentistId=${IDS.docHydTable}&date=2026-12-28`, null],
            ['POST', '/api/v1/doctor-availability/block-slot', { dentistId: IDS.docHydTable, date: '2026-12-28', startTime: '10:00 AM' }],
            ['DELETE', `/api/v1/doctor-availability/block-slot?dentistId=${IDS.docHydTable}&date=2026-12-28&startTime=10:00%20AM`, null],
            ['DELETE', `/api/v1/doctor-availability?dentistId=${IDS.docHydTable}&date=2026-12-28`, null],
            ['POST', '/api/v1/appointments/locks', { dentistId: IDS.docHydTable, date: '2026-12-28', timeSlot: '10:00 AM' }],
            ['DELETE', '/api/v1/appointments/locks/lock-999', null],
            ['GET', '/api/v1/patient/doctor-preferences', null],
            ['PUT', '/api/v1/patient/doctor-preferences', { dentistId: IDS.docHydTable, notifyEarlierSlots: true }],
        ];

        for (const [method, urlPath, body] of mutations) {
            const noAuth = await request(method, urlPath, {}, body);
            assert.equal(noAuth.status, 401, `Expected 401 without JWT for ${method} ${urlPath}, got ${noAuth.status}`);

            const badJwt = await request(method, urlPath, { Authorization: 'Bearer invalid.jwt.token' }, body);
            assert.ok(
                badJwt.status === 401 || badJwt.status === 403,
                `Expected 401/403 with invalid JWT for ${method} ${urlPath}, got ${badJwt.status}`
            );
        }

        // Public GET availability routes remain accessible without JWT
        const pubRules = await request('GET', '/api/v1/scheduling/rules');
        assert.equal(pubRules.status, 200);
        const pubAvail = await request('GET', `/api/v1/doctor-availability?dentistId=${IDS.docHydTable}&date=2026-12-28`);
        assert.equal(pubAvail.status, 200);
        const pubSched = await request('GET', `/api/v1/doctor-availability/schedule?dentistId=${IDS.docHydTable}`);
        assert.equal(pubSched.status, 200);
        const pubBlocked = await request('GET', `/api/v1/doctor-availability/blocked-dates?dentistId=${IDS.docHydTable}`);
        assert.equal(pubBlocked.status, 200);
    });

    await t.test('2. Wrong role (Patient), unauthorized doctor IDs, unlinked doctor bypass removal, and Main-Admin-only global rules', async () => {
        const schedPayload = {
            dentistId: IDS.docHydTable,
            workingDays: ['Monday', 'Tuesday'],
            startTime: '09:00 AM',
            endTime: '05:00 PM',
            applyToUpcomingDays: false,
        };

        // Patient blocked (403)
        const patRes = await request('PUT', '/api/v1/doctor-availability/schedule', { Authorization: `Bearer ${patientTok}` }, schedPayload);
        assert.equal(patRes.status, 403);

        // Doctor B (Mumbai) cannot modify Doctor A (Hyderabad) schedule (403)
        const crossDoc = await request('PUT', '/api/v1/doctor-availability/schedule', { Authorization: `Bearer ${docMumTok}` }, schedPayload);
        assert.equal(crossDoc.status, 403);

        // Unlinked Doctor (no row in dentists table) CANNOT bypass authorization to edit Doctor A (403)
        const unlinkedBypass = await request('PUT', '/api/v1/doctor-availability/schedule', { Authorization: `Bearer ${unlinkedDocTok}` }, schedPayload);
        assert.equal(unlinkedBypass.status, 403);

        // Doctor A CAN edit own schedule (200)
        const ownDoc = await request('PUT', '/api/v1/doctor-availability/schedule', { Authorization: `Bearer ${docHydTok}` }, schedPayload);
        assert.equal(ownDoc.status, 200);
        assert.equal(ownDoc.json.success, true);

        // Global scheduling rules: Patient, Doctor, and Sub-Admin rejected (403); Main Admin allowed (200)
        const subGlobal = await request('PUT', '/api/v1/scheduling/rules', { Authorization: `Bearer ${subHydTok}` }, { defaultSlotIntervalMinutes: 30 });
        assert.equal(subGlobal.status, 403);

        const docGlobal = await request('PUT', '/api/v1/scheduling/rules', { Authorization: `Bearer ${docHydTok}` }, { defaultSlotIntervalMinutes: 30 });
        assert.equal(docGlobal.status, 403);

        const adminGlobal = await request('PUT', '/api/v1/scheduling/rules', { Authorization: `Bearer ${adminTok}` }, { defaultSlotIntervalMinutes: 30 });
        assert.equal(adminGlobal.status, 200);
        assert.equal(adminGlobal.json.success, true);
    });

    await t.test('3. Sub-Admin district-level authorization enforced on doctor availability', async () => {
        const hydPayload = {
            dentistId: IDS.docHydTable,
            workingDays: ['Monday', 'Wednesday'],
            startTime: '10:00 AM',
            endTime: '04:00 PM',
            applyToUpcomingDays: false,
        };
        const mumPayload = {
            dentistId: IDS.docMumTable,
            workingDays: ['Monday', 'Wednesday'],
            startTime: '10:00 AM',
            endTime: '04:00 PM',
            applyToUpcomingDays: false,
        };

        // Sub-Admin assigned to Hyderabad -> ALLOWED for Hyderabad doctor
        const hydOk = await request('PUT', '/api/v1/doctor-availability/schedule', { Authorization: `Bearer ${subHydTok}` }, hydPayload);
        assert.equal(hydOk.status, 200);
        assert.equal(hydOk.json.success, true);

        // Sub-Admin assigned to Hyderabad -> DENIED (403) for Mumbai doctor
        const mumDenied = await request('PUT', '/api/v1/doctor-availability/schedule', { Authorization: `Bearer ${subHydTok}` }, mumPayload);
        assert.equal(mumDenied.status, 403);

        // Sub-Admin with zero assigned districts -> DENIED (403)
        const emptyDenied = await request('PUT', '/api/v1/doctor-availability/schedule', { Authorization: `Bearer ${subEmptyTok}` }, hydPayload);
        assert.equal(emptyDenied.status, 403);

        // Main Admin -> ALLOWED for both Hyderabad and Mumbai doctors
        const adminMumOk = await request('PUT', '/api/v1/doctor-availability/schedule', { Authorization: `Bearer ${adminTok}` }, mumPayload);
        assert.equal(adminMumOk.status, 200);
    });

    await t.test('4. clinicController.updateDoctorProfile never returns 200 when User sync fails or user row is missing, while preserving unlinked legacy dentists-only edits', async () => {
        const makeRes = () => {
            const state = { statusCode: 200, body: null };
            return {
                state,
                status(code) { state.statusCode = code; return this; },
                json(body) { state.body = body; return this; },
            };
        };

        const savedUserUpdate = Schemas.User.findByIdAndUpdate;

        // 4A. User.findByIdAndUpdate throws -> HTTP 500 USER_PROFILE_SYNC_FAILED
        Schemas.User.findByIdAndUpdate = async () => { throw new Error('Simulated users DB outage'); };
        const resThrow = makeRes();
        await clinicController.updateDoctorProfile({
            user: { id: IDS.docHydUser, role: 'DOCTOR' },
            params: { id: IDS.docHydTable },
            body: { name: 'Dr. Hyd Renamed', specialty: 'Cardiology' },
        }, resThrow);
        assert.equal(resThrow.state.statusCode, 500);
        assert.equal(resThrow.state.body.success, false);
        assert.equal(resThrow.state.body.code, 'USER_PROFILE_SYNC_FAILED');

        // 4B. User.findByIdAndUpdate returns null (missing user record) -> HTTP 500 USER_PROFILE_SYNC_FAILED
        Schemas.User.findByIdAndUpdate = async () => null;
        const resNull = makeRes();
        await clinicController.updateDoctorProfile({
            user: { id: IDS.docHydUser, role: 'DOCTOR' },
            params: { id: IDS.docHydTable },
            body: { name: 'Dr. Missing Row' },
        }, resNull);
        assert.equal(resNull.state.statusCode, 500);
        assert.equal(resNull.state.body.success, false);
        assert.equal(resNull.state.body.code, 'USER_PROFILE_SYNC_FAILED');

        // Restore working User.findByIdAndUpdate
        Schemas.User.findByIdAndUpdate = savedUserUpdate;

        // 4C. Legitimate unlinked legacy doctor updating dentists-only fields -> HTTP 200 success: true
        const resLegacyOk = makeRes();
        await clinicController.updateDoctorProfile({
            user: { id: IDS.mainAdmin, role: 'ADMIN' },
            params: { id: IDS.legacyUnlinkedDocTable },
            body: { specialty: 'Neurology', experienceYears: 12, city: 'Hyderabad' },
        }, resLegacyOk);
        assert.equal(resLegacyOk.state.statusCode, 200);
        assert.equal(resLegacyOk.state.body.success, true);

        // 4D. Unlinked legacy doctor attempting to update required users-owned field (name/email) -> HTTP 422 LINKED_USER_NOT_FOUND
        const resLegacyUserField = makeRes();
        await clinicController.updateDoctorProfile({
            user: { id: IDS.mainAdmin, role: 'ADMIN' },
            params: { id: IDS.legacyUnlinkedDocTable },
            body: { name: 'Dr. Legacy New Name' },
        }, resLegacyUserField);
        assert.equal(resLegacyUserField.state.statusCode, 422);
        assert.equal(resLegacyUserField.state.body.success, false);
        assert.equal(resLegacyUserField.state.body.code, 'LINKED_USER_NOT_FOUND');
    });
});
