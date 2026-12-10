/**
 * GS Health — Security Hardening (Phase 1), Persistence Fixes (Phase 3),
 * and Complete Admin Patient Tracking (Phase 2) Backend Test Suite.
 *
 * Strictly isolated in-memory mocks (zero writes to staging or production Supabase).
 * Run: node --test tests/security_and_admin_patient_tracking.test.js
 */

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'gs_health_phase123_security_tracking_test_secret_987654321';

const app = require('../src/app');
const Schemas = require('../src/models/Schemas');
const { supabaseAdmin } = require('../src/config/supabase');
const { getAssociatedPatientDescriptorsForDoctor } = require('../src/utils/doctorPatientAccessHelper');

function signToken(user) {
    return jwt.sign(
        { id: user.id, email: user.email, name: user.name, role: user.role, permissions: user.permissions || [] },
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

test('Phase 1, 2 & 3: Security Hardening, Persistence Fixes, and Admin Patient Tracking', async (t) => {
    // Save originals
    const orig = {
        userFind: Schemas.User.find,
        userFindById: Schemas.User.findById,
        dentistFind: Schemas.Dentist.find,
        dentistFindById: Schemas.Dentist.findById,
        dentistFindOne: Schemas.Dentist.findOne,
        clinicFind: Schemas.Clinic.find,
        clinicFindById: Schemas.Clinic.findById,
        clinicFindOne: Schemas.Clinic.findOne,
        apptFind: Schemas.Appointment.find,
        apptFindById: Schemas.Appointment.findById,
        apptUpdate: Schemas.Appointment.findByIdAndUpdate,
        recFind: Schemas.MedicalRecord.find,
        recFindById: Schemas.MedicalRecord.findById,
        recCreate: Schemas.MedicalRecord.create,
        recUpdate: Schemas.MedicalRecord.findByIdAndUpdate,
        recDelete: Schemas.MedicalRecord.findByIdAndDelete,
        reqFind: Schemas.PatientProblemRequest.find,
        reqFindById: Schemas.PatientProblemRequest.findById,
        reqDelete: Schemas.PatientProblemRequest.findByIdAndDelete,
        refFind: Schemas.Referral.find,
        notifFindForUser: Schemas.Notification.findForUser,
        notifFindById: Schemas.Notification.findById,
        notifMarkAsRead: Schemas.Notification.markAsRead,
        notifCreate: Schemas.Notification.create,
        assignHistoryGet: Schemas.PatientAssignmentHistory.getHistory,
        subAdminDistGet: Schemas.SubAdminDistrict.getDistrictsForSubAdmin,
        subAdminPermGet: Schemas.SubAdminPermission.getPermissionsForUser,
        sbFrom: supabaseAdmin.from,
    };

    const hydDist = await Schemas.District.findOne({ name: 'Hyderabad' });
    const mumbaiDist = await Schemas.District.findOne({ name: 'Mumbai City' });
    const hydDistId = hydDist ? hydDist.id : 'dist-hyd';
    const mumbaiDistId = mumbaiDist ? mumbaiDist.id : 'dist-mumbai';

    const patientA = {
        id: '11111111-1111-4111-8111-111111111111',
        name: 'Aarav Sharma',
        email: 'aarav@test.in',
        phone: '9000011111',
        role: 'Patient',
        status: 'ACTIVE',
        city: 'Hyderabad',
        state: 'Telangana',
        district: 'Hyderabad',
        district_id: hydDistId,
        pincode: '500001',
        created_at: '2026-06-01T10:00:00.000Z',
        updated_at: '2026-06-05T12:00:00.000Z',
    };
    const patientB = {
        id: '22222222-2222-4222-8222-222222222222',
        name: 'Priya Verma',
        email: 'priya@test.in',
        phone: '9000022222',
        role: 'Patient',
        status: 'ACTIVE',
        city: 'Mumbai',
        state: 'Maharashtra',
        district: 'Mumbai City',
        district_id: mumbaiDistId,
        pincode: '400001',
        created_at: '2026-07-10T10:00:00.000Z',
    };
    const doctorA = {
        id: '33333333-3333-4333-8333-333333333333',
        user_id: '33333333-3333-4333-8333-333333333330',
        name: 'Dr. Kavya Rao',
        email: 'kavya@test.in',
        role: 'Dentist',
        status: 'ACTIVE',
        speciality: 'Cardiology',
        clinic_id: '55555555-5555-4555-8555-555555555555',
        users: { id: '33333333-3333-4333-8333-333333333330', name: 'Dr. Kavya Rao', email: 'kavya@test.in' },
    };
    const doctorB = {
        id: '44444444-4444-4444-8444-444444444444',
        user_id: '44444444-4444-4444-8444-444444444440',
        name: 'Dr. Rohan Mehta',
        email: 'rohan@test.in',
        role: 'Dentist',
        status: 'ACTIVE',
        speciality: 'Dermatology',
        clinic_id: '66666666-6666-4666-8666-666666666666',
        users: { id: '44444444-4444-4444-8444-444444444440', name: 'Dr. Rohan Mehta', email: 'rohan@test.in' },
    };
    const clinicAUser = { id: '55555555-5555-4555-8555-555555555550', name: 'Apex Clinic', email: 'apex@test.in', role: 'Clinic', status: 'ACTIVE' };
    const clinicBUser = { id: '66666666-6666-4666-8666-666666666660', name: 'Zenith Clinic', email: 'zenith@test.in', role: 'Clinic', status: 'ACTIVE' };
    const mainAdmin = { id: '77777777-7777-4777-8777-777777777777', name: 'Main Admin', email: 'admin@test.in', role: 'Admin', status: 'ACTIVE' };
    const subAdminHyd = {
        id: '88888888-8888-4888-8888-888888888888',
        name: 'Hyd Coordinator',
        email: 'coord@test.in',
        role: 'Sub-Admin',
        status: 'ACTIVE',
        permissions: ['PATIENT_VIEW', 'APPOINTMENT_VIEW', 'PROBLEM_VIEW', 'ASSIGNMENT_VIEW'],
    };

    const allUsers = [
        patientA, patientB,
        { id: doctorA.user_id, name: doctorA.name, email: doctorA.email, role: 'Dentist', status: 'ACTIVE' },
        { id: doctorB.user_id, name: doctorB.name, email: doctorB.email, role: 'Dentist', status: 'ACTIVE' },
        clinicAUser, clinicBUser, mainAdmin, subAdminHyd,
    ];
    const allClinics = [
        { id: '55555555-5555-4555-8555-555555555555', user_id: clinicAUser.id, clinic_name: 'Apex Heart Clinic' },
        { id: '66666666-6666-4666-8666-666666666666', user_id: clinicBUser.id, clinic_name: 'Zenith Skin Clinic' },
    ];
    const appointmentsStore = [
        {
            id: 'aaaa1111-1111-4111-8111-111111111111',
            patient_id: patientA.id,
            dentist_id: doctorA.id,
            clinic_id: allClinics[0].id,
            date: '2026-08-15',
            time_slot: '10:00 AM',
            treatment: 'Cardiac Checkup',
            status: 'CONFIRMED',
            created_at: '2026-08-10T09:00:00.000Z',
        },
        {
            id: 'bbbb2222-2222-4222-8222-222222222222',
            patient_id: patientB.id,
            dentist_id: doctorB.id,
            clinic_id: allClinics[1].id,
            date: '2026-08-16',
            time_slot: '11:00 AM',
            treatment: 'Skin Consult',
            status: 'PENDING',
            created_at: '2026-08-11T09:00:00.000Z',
        },
    ];
    const recordsStore = [
        {
            id: 'rec-aaaa-1',
            patient_id: patientA.id,
            dentist_id: doctorA.id,
            diagnosis: 'ECG Report',
            notes: JSON.stringify({
                recordSource: 'patient_upload',
                type: 'document',
                category: 'Medical Report',
                title: 'ECG Report',
                storageKey: 'records/ecg.pdf',
                sharedWith: [{ doctorId: doctorA.id, doctorUserId: doctorA.user_id, doctorName: doctorA.name }],
                uploadedAt: '2026-08-12T08:00:00.000Z',
            }),
            prescriptions: [],
            xray_urls: [],
            lab_report_urls: ['records/ecg.pdf'],
            created_at: '2026-08-12T08:00:00.000Z',
        },
    ];
    const requestsStore = [
        {
            id: 'req-aaaa-1',
            patient_id: patientA.id,
            patient_name: patientA.name,
            problem_category: 'Chest Discomfort',
            problem_description: 'Mild chest tightness on stairs',
            symptoms: 'Shortness of breath',
            status: 'ADMIN_REVIEWED',
            admin_notes: 'Reviewed by admin; assigned cardiology.',
            suggested_dentist_id: doctorA.id,
            created_at: '2026-08-08T10:00:00.000Z',
            updated_at: '2026-08-09T10:00:00.000Z',
        },
    ];
    const referralsStore = [
        {
            id: 'ref-aaaa-1',
            referrer_patient_id: patientA.id,
            referrer_patient_name: patientA.name,
            referred_patient_name: 'Friend Rahul',
            referred_patient_mobile: '9999988888',
            doctor_id: doctorA.id,
            clinic_id: allClinics[0].id,
            status: 'ACCEPTED',
            created_at: '2026-08-13T10:00:00.000Z',
        },
    ];
    const assignmentHistoryStore = [
        {
            id: '99999999-9999-4999-8999-999999999991',
            patient_id: patientA.id,
            doctor_id: doctorA.id,
            assigned_by_user_id: mainAdmin.id,
            assigned_by_name: mainAdmin.name,
            assigned_by_role: 'MAIN_ADMIN',
            assignment_source: 'MAIN_ADMIN_ASSIGNMENT',
            district_name: 'Hyderabad',
            assignment_reason: 'Cardiology specialist needed',
            status: 'ASSIGNED',
            created_at: '2026-08-09T11:00:00.000Z',
        },
    ];
    const notificationsStore = [
        { id: 'notif-a-1', recipient_role: 'Patient', recipient_id: patientA.id, title: 'Visit Confirmed', message: 'Confirmed', read: false },
        { id: 'notif-b-1', recipient_role: 'Patient', recipient_id: patientB.id, title: 'Private B', message: 'Secret', read: false },
    ];

    // Install mocks
    Schemas.User.find = async (q = {}) => {
        if (q.role === 'Patient') return [patientA, patientB];
        if (q.role && q.role.$in) {
            const set = new Set(q.role.$in.map(r => String(r).toLowerCase()));
            return allUsers.filter(u => set.has(String(u.role || '').toLowerCase()));
        }
        return allUsers;
    };
    Schemas.User.findById = async (id) => allUsers.find(u => u.id === id) || null;
    Schemas.Dentist.find = async (q = {}) => [doctorA, doctorB].filter(d => !q.clinic_id || d.clinic_id === q.clinic_id);
    Schemas.Dentist.findById = async (id) => [doctorA, doctorB].find(d => d.id === id || d.user_id === id) || null;
    Schemas.Dentist.findOne = async (q = {}) => [doctorA, doctorB].find(d => (q.user_id && d.user_id === q.user_id) || (q.id && d.id === q.id)) || null;
    Schemas.Clinic.find = async () => allClinics;
    Schemas.Clinic.findById = async (id) => allClinics.find(c => c.id === id || c.user_id === id) || null;
    Schemas.Clinic.findOne = async (q = {}) => allClinics.find(c => (q.user_id && c.user_id === q.user_id) || (q.id && c.id === q.id)) || null;
    Schemas.Appointment.find = async (q = {}) => {
        return appointmentsStore.filter(a => {
            if (q.patient_id?.$in && !q.patient_id.$in.includes(a.patient_id)) return false;
            if (q.dentist_id?.$in && !q.dentist_id.$in.includes(a.dentist_id)) return false;
            if (q.clinic_id && a.clinic_id !== q.clinic_id) return false;
            return true;
        });
    };
    Schemas.Appointment.findById = async (id) => appointmentsStore.find(a => a.id === id) || null;
    Schemas.Appointment.findByIdAndUpdate = async (id, patch) => {
        const row = appointmentsStore.find(a => a.id === id);
        if (!row) return null;
        Object.assign(row, patch);
        return row;
    };
    Schemas.MedicalRecord.find = async (q = {}) => recordsStore.filter(r => !q.patient_id || r.patient_id === q.patient_id);
    Schemas.MedicalRecord.findById = async (id) => recordsStore.find(r => r.id === id) || null;
    Schemas.MedicalRecord.create = async (data) => {
        const row = { id: `rec-created-${recordsStore.length + 1}`, created_at: new Date().toISOString(), ...data };
        recordsStore.push(row);
        return row;
    };
    Schemas.MedicalRecord.findByIdAndUpdate = async (id, patch) => {
        const row = recordsStore.find(r => r.id === id);
        if (!row) return null;
        Object.assign(row, patch);
        return row;
    };
    Schemas.MedicalRecord.findByIdAndDelete = async (id) => {
        const idx = recordsStore.findIndex(r => r.id === id);
        if (idx >= 0) recordsStore.splice(idx, 1);
    };
    Schemas.PatientProblemRequest.find = async (q = {}) => {
        return requestsStore.filter(r => !q.patient_id?.$in || q.patient_id.$in.includes(r.patient_id));
    };
    Schemas.PatientProblemRequest.findById = async (id) => requestsStore.find(r => r.id === id) || null;
    Schemas.PatientProblemRequest.findByIdAndDelete = async (id) => {
        const idx = requestsStore.findIndex(r => r.id === id);
        if (idx >= 0) requestsStore.splice(idx, 1);
    };
    Schemas.Referral.find = async () => referralsStore;
    Schemas.Notification.findForUser = async ({ userId }) => notificationsStore.filter(n => n.recipient_id === userId);
    Schemas.Notification.findById = async (id) => notificationsStore.find(n => n.id === id) || null;
    Schemas.Notification.markAsRead = async (id) => {
        const n = notificationsStore.find(x => x.id === id);
        if (n) n.read = true;
        return n;
    };
    Schemas.Notification.create = async (d) => d;
    Schemas.PatientAssignmentHistory.getHistory = async (f = {}) => {
        return assignmentHistoryStore.filter(h => !f.patientId || h.patient_id === f.patientId);
    };
    Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async (uid) => {
        if (uid === subAdminHyd.id) return [{ id: hydDistId, name: 'Hyderabad', state: 'Telangana' }];
        return [];
    };
    Schemas.SubAdminPermission.getPermissionsForUser = async (uid) => {
        if (uid === subAdminHyd.id) return subAdminHyd.permissions;
        return [];
    };

    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });
    const req = createRequester(server);

    const tokPatientA = signToken(patientA);
    const tokPatientB = signToken(patientB);
    const tokDoctorA = signToken({ id: doctorA.user_id, email: doctorA.email, name: doctorA.name, role: 'Dentist' });
    const tokDoctorB = signToken({ id: doctorB.user_id, email: doctorB.email, name: doctorB.name, role: 'Dentist' });
    const tokClinicA = signToken(clinicAUser);
    const tokClinicB = signToken(clinicBUser);
    const tokMainAdmin = signToken(mainAdmin);
    const tokSubAdminHyd = signToken(subAdminHyd);

    try {
        await t.test('1. Unauthenticated requests & spoofed headers rejected with 401 across all protected endpoints', async () => {
            const spoofHeaders = { 'x-user-id': patientA.id, 'x-user-role': 'Admin' };
            for (const [method, path] of [
                ['GET', `/api/v1/records?patientId=${patientA.id}`],
                ['GET', `/api/v1/records/rec-aaaa-1/access?requesterId=${patientA.id}`],
                ['GET', `/api/v1/appointments?patientId=${patientA.id}`],
                ['PATCH', `/api/v1/appointments/${appointmentsStore[0].id}/accept`],
                ['PATCH', `/api/v1/appointments/${appointmentsStore[0].id}/cancel`],
                ['GET', `/api/v1/patient/problem-requests?patientId=${patientA.id}`],
                ['DELETE', '/api/v1/patient/problem-requests/req-aaaa-1'],
                ['GET', `/api/v1/notifications?role=Patient&userId=${patientA.id}`],
                ['PATCH', '/api/v1/notifications/notif-a-1/read'],
                ['GET', '/api/v1/admin/patients'],
                ['GET', `/api/v1/admin/patients/${patientA.id}/tracking`],
            ]) {
                const res = await req(method, path, spoofHeaders);
                assert.equal(res.status, 401, `Expected 401 for unauthenticated ${method} ${path}, got ${res.status}`);
            }
        });

        await t.test('2. Patient B cannot access, modify, or delete Patient A records, appointments, requests, or notifications (403)', async () => {
            const hdrB = { Authorization: `Bearer ${tokPatientB}` };
            assert.equal((await req('GET', `/api/v1/records?patientId=${patientA.id}`, hdrB)).status, 403);
            assert.equal((await req('PUT', '/api/v1/records/rec-aaaa-1', hdrB, { patientId: patientA.id, title: 'Hack' })).status, 403);
            assert.equal((await req('DELETE', `/api/v1/records/rec-aaaa-1?patientId=${patientA.id}`, hdrB)).status, 403);
            assert.equal((await req('GET', `/api/v1/records/rec-aaaa-1/access?requesterId=${patientA.id}`, hdrB)).status, 403);
            assert.equal((await req('GET', `/api/v1/appointments?patientId=${patientA.id}`, hdrB)).status, 403);
            assert.equal((await req('PATCH', `/api/v1/appointments/${appointmentsStore[0].id}/cancel`, hdrB)).status, 403);
            assert.equal((await req('GET', `/api/v1/patient/problem-requests?patientId=${patientA.id}`, hdrB)).status, 403);
            assert.equal((await req('DELETE', '/api/v1/patient/problem-requests/req-aaaa-1', hdrB)).status, 403);
            assert.equal((await req('GET', `/api/v1/notifications?role=Patient&userId=${patientA.id}`, hdrB)).status, 403);
            assert.equal((await req('PATCH', '/api/v1/notifications/notif-a-1/read', hdrB)).status, 403);
        });

        await t.test('3. Unauthorized Doctor B cannot read/create Patient A records or accept Patient A appointment (403)', async () => {
            const hdrDocB = { Authorization: `Bearer ${tokDoctorB}` };
            const recRes = await req('GET', `/api/v1/records?patientId=${patientA.id}`, hdrDocB);
            assert.equal(recRes.status, 200);
            assert.equal(recRes.json.count, 0, 'Doctor B must see 0 unshared records for Patient A');

            assert.equal((await req('GET', '/api/v1/records/rec-aaaa-1/access', hdrDocB)).status, 403);
            assert.equal((await req('PATCH', `/api/v1/appointments/${appointmentsStore[0].id}/accept`, hdrDocB)).status, 403);
            assert.equal((await req('POST', '/api/v1/records', hdrDocB, {
                patientId: patientA.id,
                title: 'Unauthorized Rx',
                type: 'prescription',
                recordSource: 'doctor_issued',
            })).status, 403);
        });

        await t.test('4. Clinic B cannot access or mutate Clinic A appointments (403); Clinic A can access own appointments (200)', async () => {
            const hdrClinicB = { Authorization: `Bearer ${tokClinicB}` };
            const hdrClinicA = { Authorization: `Bearer ${tokClinicA}` };

            assert.equal((await req('GET', `/api/v1/appointments?clinicId=${allClinics[0].id}`, hdrClinicB)).status, 403);
            assert.equal((await req('PATCH', `/api/v1/appointments/${appointmentsStore[0].id}/accept`, hdrClinicB)).status, 403);
            assert.equal((await req('PATCH', `/api/v1/appointments/${appointmentsStore[0].id}/cancel`, hdrClinicB)).status, 403);

            const ownAppts = await req('GET', '/api/v1/appointments', hdrClinicA);
            assert.equal(ownAppts.status, 200);
            assert.equal(ownAppts.json.appointments.length, 1);
            assert.equal(ownAppts.json.appointments[0].id, appointmentsStore[0].id);
        });

        await t.test('5. completeConsultation persists symptoms, treatment, attachments, and followUpDate inside medical_records', async () => {
            const hdrDocA = { Authorization: `Bearer ${tokDoctorA}` };
            const compRes = await req('PATCH', `/api/v1/appointments/${appointmentsStore[0].id}/complete`, hdrDocA, {
                symptoms: 'Chest tightness',
                diagnosis: 'Mild Angina',
                treatmentPlan: 'Beta blockers + 2-week rest',
                treatmentNotes: 'Monitor BP daily',
                followUpDate: '2026-09-01',
                attachments: ['records/follow_up_ecg.pdf'],
                prescriptions: [{ name: 'Metoprolol 25mg', frequency: 'Once daily' }],
            });
            assert.equal(compRes.status, 200);
            const savedRec = recordsStore[recordsStore.length - 1];
            const parsedNotes = JSON.parse(savedRec.notes);
            assert.equal(parsedNotes.symptoms, 'Chest tightness');
            assert.equal(parsedNotes.treatmentPlan, 'Beta blockers + 2-week rest');
            assert.deepEqual(parsedNotes.attachments, ['records/follow_up_ecg.pdf']);
            assert.ok(parsedNotes.followUpDate.startsWith('2026-09-01'));
            assert.deepEqual(savedRec.lab_report_urls, ['records/follow_up_ecg.pdf']);
        });

        await t.test('6. doctorPatientAccessHelper detects shared records stored in notes.sharedWith[]', async () => {
            const desc = await getAssociatedPatientDescriptorsForDoctor(doctorA.id);
            assert.ok(desc.patientIds.has(patientA.id));
            const sources = desc.sourcesByKey.get(`id:${patientA.id}`);
            assert.ok(sources && sources.has('shared_record'), 'Shared record inside notes.sharedWith[] must be recognized');
        });

        await t.test('7. PatientAssignmentHistory uses valid RFC-4122 UUIDs and throws on DB persistence failure (never silently hides in RAM)', async () => {
            const uuidRe = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
            let capturedInsert = null;
            supabaseAdmin.from = () => ({
                insert: (rec) => {
                    capturedInsert = rec;
                    return {
                        select: () => ({
                            single: async () => ({ data: rec, error: null }),
                        }),
                    };
                },
            });
            const saved = await Schemas.PatientAssignmentHistory.recordAssignment({
                patientId: patientA.id,
                doctorId: doctorA.id,
                assignedByUserId: mainAdmin.id,
                assignedByName: mainAdmin.name,
                assignedByRole: 'MAIN_ADMIN',
                districtId: 'dist-hyderabad', // non-UUID must safely coerce to null instead of breaking PG
                districtName: 'Hyderabad',
                assignmentReason: 'Test persistence',
            });
            assert.ok(uuidRe.test(capturedInsert.id), `Expected RFC-4122 UUID id, got ${capturedInsert.id}`);
            assert.equal(capturedInsert.district_id, null);
            assert.equal(saved.id, capturedInsert.id);

            // Simulate DB failure -> must throw instead of silently succeeding
            supabaseAdmin.from = () => ({
                insert: () => ({
                    select: () => ({
                        single: async () => ({ data: null, error: { message: 'simulated db outage' } }),
                    }),
                }),
            });
            await assert.rejects(
                () => Schemas.PatientAssignmentHistory.recordAssignment({
                    patientId: patientA.id,
                    doctorId: doctorA.id,
                    assignedByUserId: mainAdmin.id,
                    assignedByRole: 'MAIN_ADMIN',
                }),
                /Failed to persist patient assignment history/
            );
            supabaseAdmin.from = orig.sbFrom;
        });

        await t.test('8. Admin Patient Directory returns real hydrated tracking summary + supports all filters; Sub-Admin is district-isolated', async () => {
            const hdrAdmin = { Authorization: `Bearer ${tokMainAdmin}` };
            const hdrSub = { Authorization: `Bearer ${tokSubAdminHyd}` };

            const allRes = await req('GET', '/api/v1/admin/patients', hdrAdmin);
            assert.equal(allRes.status, 200);
            assert.equal(allRes.json.patients.length, 2);
            const pA = allRes.json.patients.find(p => p.id === patientA.id);
            assert.equal(pA.assignedDoctorName, 'Dr. Kavya Rao');
            assert.equal(pA.latestAppointmentStatus, 'COMPLETED');
            assert.equal(pA.status, 'Completed');
            assert.equal(pA.registrationDate, patientA.created_at);

            // Filter by Patient ID
            const byId = await req('GET', `/api/v1/admin/patients?search=${patientA.id.slice(0, 8)}`, hdrAdmin);
            assert.equal(byId.json.patients.length, 1);
            assert.equal(byId.json.patients[0].id, patientA.id);

            // Filter by registration date range
            const byDate = await req('GET', '/api/v1/admin/patients?registeredFrom=2026-07-01&registeredTo=2026-07-31', hdrAdmin);
            assert.equal(byDate.json.patients.length, 1);
            assert.equal(byDate.json.patients[0].id, patientB.id);

            // Sub-Admin (Hyderabad) sees ONLY Patient A (Hyderabad), never Patient B (Mumbai)
            const subList = await req('GET', '/api/v1/admin/patients', hdrSub);
            assert.equal(subList.status, 200);
            assert.equal(subList.json.patients.length, 1);
            assert.equal(subList.json.patients[0].id, patientA.id);
        });

        await t.test('9. Complete Admin Patient Tracking endpoint returns all 7 real sections & enforces Sub-Admin district boundary', async () => {
            const hdrAdmin = { Authorization: `Bearer ${tokMainAdmin}` };
            const hdrSub = { Authorization: `Bearer ${tokSubAdminHyd}` };

            const trackA = await req('GET', `/api/v1/admin/patients/${patientA.id}/tracking`, hdrAdmin);
            assert.equal(trackA.status, 200);
            assert.equal(trackA.json.success, true);
            assert.equal(trackA.json.overview.id, patientA.id);
            assert.equal(trackA.json.overview.status, 'Completed');
            assert.equal(trackA.json.overview.assignedDoctor.name, 'Dr. Kavya Rao');
            assert.equal(trackA.json.appointments.length, 1);
            assert.equal(trackA.json.referrals.sent.length, 1);
            assert.ok(trackA.json.records.length >= 2);
            assert.equal(trackA.json.consultations.problemRequests.length, 1);
            assert.ok(trackA.json.consultations.consultationRecords.length >= 1);
            assert.equal(trackA.json.assignmentHistory.length, 1);
            assert.ok(trackA.json.timeline.length >= 5);
            assert.ok(trackA.json.unavailableHistoricalInfo.length >= 1);

            // Sub-Admin (Hyderabad) CAN track Hyderabad patient A, CANNOT track Mumbai patient B (403)
            assert.equal((await req('GET', `/api/v1/admin/patients/${patientA.id}/tracking`, hdrSub)).status, 200);
            assert.equal((await req('GET', `/api/v1/admin/patients/${patientB.id}/tracking`, hdrSub)).status, 403);
        });

        await t.test('10. AppointmentStatusHistory logs transitions and appears in Admin Patient Tracking timeline once Migration 09 is active', async () => {
            const origGetHist = Schemas.AppointmentStatusHistory.getByAppointmentIds;
            try {
                Schemas.AppointmentStatusHistory.getByAppointmentIds = async () => ({
                    tableAvailable: true,
                    rows: [
                        {
                            id: '99999999-9999-4999-8999-999999999995',
                            appointment_id: appointmentsStore[0].id,
                            previous_status: 'PENDING',
                            new_status: 'CONFIRMED',
                            changed_by_role: 'Dentist',
                            reason: 'Appointment confirmed',
                            created_at: '2026-08-10T10:00:00.000Z',
                        },
                    ],
                });
                const hdrAdmin = { Authorization: `Bearer ${tokMainAdmin}` };
                const trackA = await req('GET', `/api/v1/admin/patients/${patientA.id}/tracking`, hdrAdmin);
                assert.equal(trackA.status, 200);
                const statusEvent = trackA.json.timeline.find(e => e.type === 'APPOINTMENT_STATUS_CHANGED');
                assert.ok(statusEvent, 'Expected APPOINTMENT_STATUS_CHANGED event in timeline');
                assert.equal(statusEvent.title, 'Appointment Status: PENDING → CONFIRMED');
                assert.ok(
                    !trackA.json.unavailableHistoricalInfo.some(msg => msg.includes('Granular appointment status transition history')),
                    'Unavailable notice should disappear automatically once appointment_status_history table is active'
                );
            } finally {
                Schemas.AppointmentStatusHistory.getByAppointmentIds = origGetHist;
            }
        });
    } finally {
        server.close();
        Schemas.User.find = orig.userFind;
        Schemas.User.findById = orig.userFindById;
        Schemas.Dentist.find = orig.dentistFind;
        Schemas.Dentist.findById = orig.dentistFindById;
        Schemas.Dentist.findOne = orig.dentistFindOne;
        Schemas.Clinic.find = orig.clinicFind;
        Schemas.Clinic.findById = orig.clinicFindById;
        Schemas.Clinic.findOne = orig.clinicFindOne;
        Schemas.Appointment.find = orig.apptFind;
        Schemas.Appointment.findById = orig.apptFindById;
        Schemas.Appointment.findByIdAndUpdate = orig.apptUpdate;
        Schemas.MedicalRecord.find = orig.recFind;
        Schemas.MedicalRecord.findById = orig.recFindById;
        Schemas.MedicalRecord.create = orig.recCreate;
        Schemas.MedicalRecord.findByIdAndUpdate = orig.recUpdate;
        Schemas.MedicalRecord.findByIdAndDelete = orig.recDelete;
        Schemas.PatientProblemRequest.find = orig.reqFind;
        Schemas.PatientProblemRequest.findById = orig.reqFindById;
        Schemas.PatientProblemRequest.findByIdAndDelete = orig.reqDelete;
        Schemas.Referral.find = orig.refFind;
        Schemas.Notification.findForUser = orig.notifFindForUser;
        Schemas.Notification.findById = orig.notifFindById;
        Schemas.Notification.markAsRead = orig.notifMarkAsRead;
        Schemas.Notification.create = orig.notifCreate;
        Schemas.PatientAssignmentHistory.getHistory = orig.assignHistoryGet;
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = orig.subAdminDistGet;
        Schemas.SubAdminPermission.getPermissionsForUser = orig.subAdminPermGet;
        supabaseAdmin.from = orig.sbFrom;
    }
});
