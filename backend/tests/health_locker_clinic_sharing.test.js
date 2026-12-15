/**
 * GS HEALTH — Health Locker Favourite Clinics & Doctors Record Sharing Tests
 *
 * Verifies:
 * 1. Sharing a prescription with a Favourite Doctor still works + records audit entry.
 * 2. Explicit patient consent is strictly enforced before sharing with Clinics.
 * 3. Sharing a prescription with a Favourite Clinic grants access ONLY to that clinic.
 * 4. Sharing multiple records (Prescription + Lab Report) with multiple Clinics simultaneously.
 * 5. Strict clinic isolation (unselected clinic gets 403 / 0 records; cross-clinic query gets 403;
 *    other clinics & doctors are stripped from clinic viewer payload).
 * 6. Authenticated private signed URL access for selected clinic (no public URL exposure) & owner checks.
 * 7. Clinic access revocation immediately blocks revoked clinic, appends REVOKE_CLINIC audit entry,
 *    while preserving other Clinics' and Favourite Doctor's access.
 * 8. Doctor revocation preserves Clinic access (strict separation of Doctor & Clinic authorization).
 */

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://test-project.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key-valid-unit-fixture-123456';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key-valid-unit-fixture-123456';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const supabaseStorageService = require('../src/services/supabaseStorageService');
const recordController = require('../src/controllers/recordController');

function createMockRes() {
    let statusCode = 200;
    let body = null;
    return {
        status(code) { statusCode = code; return this; },
        json(payload) { body = payload; return this; },
        set() { return this; },
        getStatus() { return statusCode; },
        getBody() { return body; },
    };
}

async function runTests() {
    const PATIENT_1_ID = '11111111-1111-4111-8111-111111111111';
    const PATIENT_2_ID = '22222222-2222-4222-8222-222222222222';
    const DOC_1_ID = '33333333-3333-4333-8333-333333333333';
    const DOC_1_UID = '33333333-3333-4333-8333-333333333334';
    const CLINIC_A_ID = '44444444-4444-4444-8444-444444444441';
    const CLINIC_A_UID = '44444444-4444-4444-8444-444444444442';
    const CLINIC_B_ID = '55555555-5555-4555-8555-555555555551';
    const CLINIC_B_UID = '55555555-5555-4555-8555-555555555552';
    const CLINIC_C_ID = '66666666-6666-4666-8666-666666666661';
    const CLINIC_C_UID = '66666666-6666-4666-8666-666666666662';

    const clinicsById = {
        [CLINIC_A_ID]: {
            id: CLINIC_A_ID,
            user_id: CLINIC_A_UID,
            clinic_name: 'Devis Clinic',
            email: 'devis@clinic.test',
            location: 'Hyderabad',
        },
        [CLINIC_B_ID]: {
            id: CLINIC_B_ID,
            user_id: CLINIC_B_UID,
            clinic_name: 'Raghu Hospital',
            email: 'raghu@clinic.test',
            location: 'Vijayawada',
        },
        [CLINIC_C_ID]: {
            id: CLINIC_C_ID,
            user_id: CLINIC_C_UID,
            clinic_name: 'Unselected Care Clinic',
            email: 'unselected@clinic.test',
            location: 'Chennai',
        },
    };

    const recordsStore = new Map([
        ['rec-rx-1', {
            id: 'rec-rx-1',
            patient_id: PATIENT_1_ID,
            diagnosis: 'Prescription',
            created_at: '2026-12-14T04:25:17.714Z',
            updated_at: '2026-12-14T04:25:17.714Z',
            prescriptions: [{ medicine: 'Amoxicillin', dosage: '500mg' }],
            notes: JSON.stringify({
                recordSource: 'patient_upload',
                type: 'prescription',
                title: 'prescription',
                category: 'Prescription',
                patientId: PATIENT_1_ID,
                patientName: 'Asha Patient',
                storageKey: 'documents/rec-rx-1.pdf',
                fileName: 'rx_asha.pdf',
                fileType: 'PDF',
                uploadedAt: '2026-12-14T04:25:17.714Z',
                sharedWith: [],
                sharedWithClinics: [],
                shareAuditLog: [],
            }),
        }],
        ['rec-lab-2', {
            id: 'rec-lab-2',
            patient_id: PATIENT_1_ID,
            diagnosis: 'Complete Blood Count',
            created_at: '2026-12-14T05:10:00.000Z',
            updated_at: '2026-12-14T05:10:00.000Z',
            prescriptions: [],
            notes: JSON.stringify({
                recordSource: 'patient_upload',
                type: 'document',
                title: 'CBC Lab Report',
                category: 'Lab Report',
                patientId: PATIENT_1_ID,
                patientName: 'Asha Patient',
                storageKey: 'documents/rec-lab-2.pdf',
                fileName: 'cbc_report.pdf',
                fileType: 'PDF',
                uploadedAt: '2026-12-14T05:10:00.000Z',
                sharedWith: [],
                sharedWithClinics: [],
                shareAuditLog: [],
            }),
        }],
    ]);

    const createdNotifications = [];

    // Save originals
    const orig = {
        recFind: Schemas.MedicalRecord.find,
        recFindById: Schemas.MedicalRecord.findById,
        recUpdate: Schemas.MedicalRecord.findByIdAndUpdate,
        userFindById: Schemas.User.findById,
        dentistFindById: Schemas.Dentist.findById,
        clinicFindById: Schemas.Clinic.findById,
        clinicFindOne: Schemas.Clinic.findOne,
        notifCreate: Schemas.Notification.create,
        getSignedUrl: supabaseStorageService.getSignedUrl,
    };

    // Mock stores (zero real DB calls)
    Schemas.MedicalRecord.find = async (query = {}) => {
        const all = Array.from(recordsStore.values());
        if (query.patient_id) return all.filter(r => r.patient_id === query.patient_id);
        return all;
    };
    Schemas.MedicalRecord.findById = async (id) => recordsStore.get(id) || null;
    Schemas.MedicalRecord.findByIdAndUpdate = async (id, patch) => {
        const cur = recordsStore.get(id);
        if (!cur) return null;
        const next = { ...cur, ...patch, updated_at: new Date().toISOString() };
        recordsStore.set(id, next);
        return next;
    };
    Schemas.User.findById = async (id) => {
        if (id === PATIENT_1_ID) return { id: PATIENT_1_ID, name: 'Asha Patient', role: 'Patient' };
        if (id === PATIENT_2_ID) return { id: PATIENT_2_ID, name: 'Other Patient', role: 'Patient' };
        return null;
    };
    Schemas.Dentist.findById = async (id) => {
        if (id === DOC_1_ID || id === DOC_1_UID) {
            return { id: DOC_1_ID, user_id: DOC_1_UID, name: 'Dr. Loke', users: { email: 'loke@doc.test' } };
        }
        return null;
    };
    Schemas.Clinic.findById = async (id) => clinicsById[id] || null;
    Schemas.Clinic.findOne = async (query = {}) => {
        if (query.user_id) {
            return Object.values(clinicsById).find(c => c.user_id === query.user_id) || null;
        }
        return null;
    };
    Schemas.Notification.create = async (payload) => {
        createdNotifications.push(payload);
        return { id: `notif-${createdNotifications.length}`, ...payload };
    };
    supabaseStorageService.getSignedUrl = async (key, ttl) => ({
        signedUrl: `https://signed.private.local/${key}?token=ephemeral&ttl=${ttl}`,
    });

    const patient1User = { id: PATIENT_1_ID, role: 'Patient', name: 'Asha Patient' };
    const patient2User = { id: PATIENT_2_ID, role: 'Patient', name: 'Other Patient' };
    const doctor1User = { id: DOC_1_UID, role: 'Dentist', email: 'loke@doc.test' };
    const clinicAUser = { id: CLINIC_A_UID, role: 'Clinic', email: 'devis@clinic.test' };
    const clinicBUser = { id: CLINIC_B_UID, role: 'Clinic', email: 'raghu@clinic.test' };
    const clinicCUser = { id: CLINIC_C_UID, role: 'Clinic', email: 'unselected@clinic.test' };

    let passed = 0;
    let failed = 0;
    async function testCase(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}\n     ${err.stack || err.message}`);
            failed++;
        }
    }

    console.log('\n🧪 Running Health Locker Favourite Clinics & Doctors Sharing Tests\n');

    try {
        await testCase('1. Share a prescription with a Favourite Doctor still works & writes audit history', async () => {
            const res = createMockRes();
            await recordController.shareRecordsWithDoctor({
                user: patient1User,
                body: {
                    patientId: PATIENT_1_ID,
                    patientName: 'Asha Patient',
                    recordIds: ['rec-rx-1'],
                    doctorId: DOC_1_ID,
                    doctorUserId: DOC_1_UID,
                    doctorEmail: 'loke@doc.test',
                    doctorName: 'Dr. Loke',
                    doctorSpecialty: 'General Dentistry',
                    doctorClinic: 'Devis Clinic',
                },
            }, res);

            assert.strictEqual(res.getStatus(), 200);
            const body = res.getBody();
            assert.strictEqual(body.success, true);
            assert.strictEqual(body.records.length, 1);
            assert.strictEqual(body.records[0].sharedWith.length, 1);
            assert.strictEqual(body.records[0].sharedWithClinics.length, 0);
            assert.ok(body.records[0].shareAuditLog.some(a => a.action === 'SHARE_DOCTOR' && a.recipientType === 'doctor'));
        });

        await testCase('2. Clinic sharing rejects requests without explicit patient consent', async () => {
            const res = createMockRes();
            await recordController.shareRecordsWithClinics({
                user: patient1User,
                body: {
                    recordIds: ['rec-rx-1'],
                    clinics: [{ clinicId: CLINIC_A_ID, clinicName: 'Devis Clinic' }],
                    consentConfirmed: false,
                },
            }, res);

            assert.strictEqual(res.getStatus(), 400);
            assert.strictEqual(res.getBody().code, 'PATIENT_CONSENT_REQUIRED');
        });

        await testCase('3. Share a prescription with a single Favourite Clinic (preserves patient, date & audit)', async () => {
            const res = createMockRes();
            await recordController.shareRecordsWithClinics({
                user: patient1User,
                body: {
                    patientName: 'Asha Patient',
                    recordIds: ['rec-rx-1'],
                    clinics: [{ clinicId: CLINIC_A_ID, clinicUserId: CLINIC_A_UID, clinicName: 'Devis Clinic' }],
                    consentConfirmed: true,
                },
            }, res);

            assert.strictEqual(res.getStatus(), 200);
            const body = res.getBody();
            assert.strictEqual(body.success, true);
            assert.strictEqual(body.records.length, 1);
            const rec = body.records[0];
            assert.strictEqual(rec.sharedWithClinics.length, 1);
            assert.strictEqual(rec.sharedWithClinics[0].clinicId, CLINIC_A_ID);
            assert.strictEqual(rec.sharedWithClinics[0].sharedByPatientName, 'Asha Patient');
            assert.ok(rec.sharedWithClinics[0].sharedAt);
            // Doctor grant remains untouched
            assert.strictEqual(rec.sharedWith.length, 1);
            assert.ok(rec.shareAuditLog.some(a => a.action === 'SHARE_CLINIC' && a.recipientId === CLINIC_A_ID && a.consentConfirmed === true));
            assert.ok(createdNotifications.some(n => n.recipient_role === 'Clinic' && n.recipient_id === CLINIC_A_ID));
        });

        await testCase('4. Share multiple records (Prescription + Lab Report) with multiple Clinics simultaneously', async () => {
            const res = createMockRes();
            await recordController.shareRecordsWithClinics({
                user: patient1User,
                body: {
                    patientName: 'Asha Patient',
                    recordIds: ['rec-rx-1', 'rec-lab-2'],
                    clinics: [
                        { clinicId: CLINIC_A_ID, clinicName: 'Devis Clinic' },
                        { clinicId: CLINIC_B_ID, clinicName: 'Raghu Hospital' },
                    ],
                    consentConfirmed: true,
                },
            }, res);

            assert.strictEqual(res.getStatus(), 200);
            const body = res.getBody();
            assert.strictEqual(body.records.length, 2);
            for (const rec of body.records) {
                const cIds = rec.sharedWithClinics.map(c => c.clinicId).sort();
                assert.deepStrictEqual(cIds, [CLINIC_A_ID, CLINIC_B_ID].sort());
            }
        });

        await testCase('5. Strict clinic isolation: only selected clinics see records, never other clinics or doctor grants', async () => {
            // Clinic A sees both shared records, with ONLY its own clinicShareMeta (no Clinic B, no Doctor)
            const resA = createMockRes();
            await recordController.getSharedRecordsForClinic({ user: clinicAUser, query: {} }, resA);
            assert.strictEqual(resA.getStatus(), 200);
            assert.strictEqual(resA.getBody().count, 2);
            for (const r of resA.getBody().records) {
                assert.strictEqual(r.patientName, 'Asha Patient');
                assert.ok(r.sharedAt);
                assert.deepStrictEqual(r.sharedWith, [], 'Clinic must not see doctor sharing metadata');
                assert.strictEqual(r.sharedWithClinics.length, 1);
                assert.strictEqual(r.sharedWithClinics[0].clinicId, CLINIC_A_ID);
                assert.strictEqual(r.shareAuditLog, undefined, 'Clinic must not see full audit log');
            }

            // Clinic C (not selected) sees 0 records
            const resC = createMockRes();
            await recordController.getSharedRecordsForClinic({ user: clinicCUser, query: {} }, resC);
            assert.strictEqual(resC.getStatus(), 200);
            assert.strictEqual(resC.getBody().count, 0);

            // Clinic C attempting to query Clinic A's clinicId gets 403
            const resCross = createMockRes();
            await recordController.getSharedRecordsForClinic({ user: clinicCUser, query: { clinicId: CLINIC_A_ID } }, resCross);
            assert.strictEqual(resCross.getStatus(), 403);
        });

        await testCase('6. Authenticated private file access: selected clinic gets signed URL; unselected clinic & non-owner get 403', async () => {
            // Selected Clinic A gets signed URL
            const resA = createMockRes();
            await recordController.getRecordFileAccess({ user: clinicAUser, params: { id: 'rec-rx-1' } }, resA);
            assert.strictEqual(resA.getStatus(), 200);
            assert.strictEqual(resA.getBody().authorized, true);
            assert.ok(resA.getBody().signedUrl.includes('token=ephemeral'), 'Must return private signed URL');
            assert.strictEqual(resA.getBody().expiresIn, 900);

            // Unselected Clinic C gets 403
            const resC = createMockRes();
            await recordController.getRecordFileAccess({ user: clinicCUser, params: { id: 'rec-rx-1' } }, resC);
            assert.strictEqual(resC.getStatus(), 403);
            assert.strictEqual(resC.getBody().authorized, false);

            // Non-owner patient cannot share Patient 1's record
            const resNonOwner = createMockRes();
            await recordController.shareRecordsWithClinics({
                user: patient2User,
                body: {
                    recordIds: ['rec-rx-1'],
                    clinics: [{ clinicId: CLINIC_C_ID, clinicName: 'Unselected Care Clinic' }],
                    consentConfirmed: true,
                },
            }, resNonOwner);
            assert.strictEqual(resNonOwner.getStatus(), 403);
        });

        await testCase('7. Revoking Clinic A access immediately blocks Clinic A while preserving Clinic B and Doctor access', async () => {
            const resRevoke = createMockRes();
            await recordController.revokeClinicRecordShare({
                user: patient1User,
                params: { id: 'rec-rx-1' },
                body: { clinicId: CLINIC_A_ID },
                query: {},
            }, resRevoke);
            assert.strictEqual(resRevoke.getStatus(), 200);
            const recAfter = resRevoke.getBody().record;
            assert.deepStrictEqual(recAfter.sharedWithClinics.map(c => c.clinicId), [CLINIC_B_ID]);
            assert.strictEqual(recAfter.sharedWith.length, 1, 'Doctor access must remain untouched');
            assert.ok(recAfter.shareAuditLog.some(a => a.action === 'REVOKE_CLINIC' && a.recipientId === CLINIC_A_ID));

            // Clinic A now gets 403 on rec-rx-1
            const resFileA = createMockRes();
            await recordController.getRecordFileAccess({ user: clinicAUser, params: { id: 'rec-rx-1' } }, resFileA);
            assert.strictEqual(resFileA.getStatus(), 403);

            // Clinic A now sees only rec-lab-2 (not rec-rx-1)
            const resListA = createMockRes();
            await recordController.getSharedRecordsForClinic({ user: clinicAUser, query: {} }, resListA);
            assert.deepStrictEqual(resListA.getBody().records.map(r => r.id), ['rec-lab-2']);

            // Clinic B STILL has access to rec-rx-1
            const resFileB = createMockRes();
            await recordController.getRecordFileAccess({ user: clinicBUser, params: { id: 'rec-rx-1' } }, resFileB);
            assert.strictEqual(resFileB.getStatus(), 200);

            // Doctor 1 STILL has access to rec-rx-1
            const resFileDoc = createMockRes();
            await recordController.getRecordFileAccess({ user: doctor1User, params: { id: 'rec-rx-1' } }, resFileDoc);
            assert.strictEqual(resFileDoc.getStatus(), 200);
        });

        await testCase('8. Revoking Doctor access preserves Clinic B access (separate Doctor & Clinic authorization)', async () => {
            const resRevokeDoc = createMockRes();
            await recordController.revokeRecordShare({
                user: patient1User,
                params: { id: 'rec-rx-1' },
                body: { doctorId: DOC_1_ID },
                query: {},
            }, resRevokeDoc);
            assert.strictEqual(resRevokeDoc.getStatus(), 200);
            const recAfter = resRevokeDoc.getBody().record;
            assert.strictEqual(recAfter.sharedWith.length, 0);
            assert.deepStrictEqual(recAfter.sharedWithClinics.map(c => c.clinicId), [CLINIC_B_ID]);
            assert.ok(recAfter.shareAuditLog.some(a => a.action === 'REVOKE_DOCTOR'));

            // Doctor 1 now gets 403
            const resDocAccess = createMockRes();
            await recordController.getRecordFileAccess({ user: doctor1User, params: { id: 'rec-rx-1' } }, resDocAccess);
            assert.strictEqual(resDocAccess.getStatus(), 403);

            // Clinic B STILL gets 200
            const resClinicBAccess = createMockRes();
            await recordController.getRecordFileAccess({ user: clinicBUser, params: { id: 'rec-rx-1' } }, resClinicBAccess);
            assert.strictEqual(resClinicBAccess.getStatus(), 200);
        });
    } finally {
        Schemas.MedicalRecord.find = orig.recFind;
        Schemas.MedicalRecord.findById = orig.recFindById;
        Schemas.MedicalRecord.findByIdAndUpdate = orig.recUpdate;
        Schemas.User.findById = orig.userFindById;
        Schemas.Dentist.findById = orig.dentistFindById;
        Schemas.Clinic.findById = orig.clinicFindById;
        Schemas.Clinic.findOne = orig.clinicFindOne;
        Schemas.Notification.create = orig.notifCreate;
        supabaseStorageService.getSignedUrl = orig.getSignedUrl;
    }

    console.log(`\n📊 Results: ${passed} passed, ${failed} failed\n`);
    process.exit(failed > 0 ? 1 : 0);
}

runTests();
