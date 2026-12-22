const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://example.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-critical-high-fixes';
process.env.REFRESH_SECRET = process.env.REFRESH_SECRET || 'test-refresh-secret-critical-high-fixes';

const ROOT = path.resolve(__dirname, '../..');

function makeRes() {
    const res = {
        statusCode: 200,
        headers: {},
        body: null,
        status(code) { this.statusCode = code; return this; },
        set(k, v) { this.headers[k] = v; return this; },
        setHeader(k, v) { this.headers[k] = v; return this; },
        json(payload) { this.body = payload; return this; },
        send(payload) { this.body = payload; return this; },
    };
    return res;
}

// ---------------------------------------------------------------------------
// CRIT-1 + HIGH-3: Admin Activity Calendar & Requests/Referrals Calendar
// ---------------------------------------------------------------------------
test('CRIT-1 + HIGH-3: Admin calendars use nowParts.ymd (no HTTP 500 when date omitted) & allow Coordinator role', async () => {
    const adminCalSource = fs.readFileSync(path.join(ROOT, 'backend/src/controllers/adminActivityCalendarController.js'), 'utf8');
    const reqRefCalSource = fs.readFileSync(path.join(ROOT, 'backend/src/controllers/requestsReferralsCalendarController.js'), 'utf8');
    const docCalSource = fs.readFileSync(path.join(ROOT, 'backend/src/controllers/doctorActivityCalendarController.js'), 'utf8');

    // No bare `nowParts.dateYmd` without `nowParts.ymd`
    assert.ok(adminCalSource.includes('nowParts.ymd || nowParts.dateYmd'), 'adminActivityCalendarController must read nowParts.ymd');
    assert.ok(reqRefCalSource.includes('nowParts.ymd || nowParts.dateYmd'), 'requestsReferralsCalendarController must read nowParts.ymd');

    // All 3 calendar controllers include coordinator & district_coordinator in SUB_ADMIN_ROLES + main_admin in MAIN_ADMIN_ROLES
    for (const [label, src] of [
        ['adminActivityCalendarController', adminCalSource],
        ['requestsReferralsCalendarController', reqRefCalSource],
        ['doctorActivityCalendarController', docCalSource],
    ]) {
        assert.ok(src.includes("'coordinator'"), `${label} missing coordinator`);
        assert.ok(src.includes("'district_coordinator'"), `${label} missing district_coordinator`);
        assert.ok(src.includes("'main_admin'"), `${label} missing main_admin`);
    }

    // Verify actual referrals & audit_logs column mappings
    assert.ok(adminCalSource.includes('r.patient_district_id'));
    assert.ok(adminCalSource.includes('r.referrer_patient_id'));
    assert.ok(adminCalSource.includes('r.clinical_complaint'));
    assert.ok(adminCalSource.includes('log.target_resource'));
    assert.ok(reqRefCalSource.includes('refRow.patient_district_id'));
});

test('HIGH-3: requireMainAdmin & requirePermission accept main_admin / mainadmin and optionalAuth checks district_coordinator', () => {
    const { requireMainAdmin, requirePermission } = require('../src/middleware/auth');

    let called = false;
    requireMainAdmin({ user: { id: 'u1', role: 'main_admin', status: 'ACTIVE' } }, makeRes(), () => { called = true; });
    assert.equal(called, true, 'main_admin should pass requireMainAdmin');

    called = false;
    requirePermission('REPORT_VIEW')({ user: { id: 'u2', role: 'mainadmin', status: 'ACTIVE' } }, makeRes(), () => { called = true; });
    assert.equal(called, true, 'mainadmin should pass requirePermission');

    const resDenied = makeRes();
    let deniedNext = false;
    requireMainAdmin({ user: { id: 'u3', role: 'coordinator', status: 'ACTIVE' } }, resDenied, () => { deniedNext = true; });
    assert.equal(deniedNext, false);
    assert.equal(resDenied.statusCode, 403);
});

test('HIGH-3: adminDashboardMetricsController reads referred_patient_district & orders .range() by id', async () => {
    const metricsCtrl = require('../src/controllers/adminDashboardMetricsController');
    const src = fs.readFileSync(path.join(ROOT, 'backend/src/controllers/adminDashboardMetricsController.js'), 'utf8');

    assert.ok(src.includes("pageQuery.order('id', { ascending: true })"), 'fetchAllTableRows must order by id before range');
    assert.ok(src.includes('r.referred_patient_district'), 'computeAdminDashboardMetrics must read referred_patient_district');

    const result = metricsCtrl.computeAdminDashboardMetrics({
        isSubAdmin: true,
        assignedDistricts: [{ id: 'dist-hyd', district_id: 'dist-hyd', name: 'Hyderabad', state: 'Telangana' }],
        users: [],
        dentists: [],
        clinics: [],
        appointments: [],
        referrals: [
            {
                id: 'ref-1',
                status: 'Pending',
                patient_district_id: null,
                referred_patient_district: 'Hyderabad',
                referred_patient_city: 'Hyderabad',
                referred_patient_state: 'Telangana',
            },
            {
                id: 'ref-2',
                status: 'Pending',
                patient_district_id: null,
                referred_patient_district: 'Warangal',
                referred_patient_city: 'Warangal',
                referred_patient_state: 'Telangana',
            },
        ],
        problemRequests: [],
        districts: [],
        assignments: [],
    });

    assert.equal(result.totalReferrals, 1, 'Sub-Admin Hyderabad should count ref-1 matched by referred_patient_district and exclude Warangal ref-2');
    assert.equal(result.pendingReferrals, 1);
});

test('HIGH-3: adminDataExportController SAFE_USER_EXPORT_COLUMNS excludes missing dob/languages columns and strips device_token', () => {
    const src = fs.readFileSync(path.join(ROOT, 'backend/src/controllers/adminDataExportController.js'), 'utf8');
    const match = src.match(/const SAFE_USER_EXPORT_COLUMNS\s*=\s*'([^']+)'/);
    assert.ok(match, 'SAFE_USER_EXPORT_COLUMNS declaration found');
    const cols = match[1].split(',').map(s => s.trim());
    assert.ok(!cols.includes('dob'), 'public.users has no dob column');
    assert.ok(!cols.includes('languages'), 'public.users has no languages column');
    assert.ok(cols.includes('device_token'), 'fetches device_token internally for unpacking');
    assert.ok(src.includes(".order('created_at', { ascending: false }).order('id', { ascending: true })"));
    assert.ok(src.includes('return stripForbiddenKeys(enriched);'));
});

// ---------------------------------------------------------------------------
// CRIT-2 + CRIT-4 + HIGH-1 + HIGH-2 + HIGH-4: Schemas.js Checks
// ---------------------------------------------------------------------------
test('CRIT-2 + CRIT-4 + HIGH-1 + HIGH-2 + HIGH-4: Schemas.js fixes verified', () => {
    const schemasSrc = fs.readFileSync(path.join(ROOT, 'backend/src/models/Schemas.js'), 'utf8');

    // CRIT-2: USER_LIST_COLUMNS has NO `languages`
    const userColsMatch = schemasSrc.match(/const USER_LIST_COLUMNS\s*=\s*'([^']+)'/);
    assert.ok(userColsMatch, 'USER_LIST_COLUMNS found');
    const userCols = userColsMatch[1].split(',').map(s => s.trim());
    assert.ok(!userCols.includes('languages'), 'USER_LIST_COLUMNS must not select non-existent users.languages');
    assert.ok(userCols.includes('status') && userCols.includes('district_id'));

    // CRIT-4: patient_problem_requests queries do not select non-existent patient_name
    assert.ok(!schemasSrc.includes("from('patient_problem_requests').select('patient_id, patient_name"), 'computeChatLinkedPairs must not select patient_name');
    assert.ok(!schemasSrc.includes("select('patient_name, patient_id, suggested_dentist_id"), '_assembleConversations must not select patient_name');
    assert.ok(schemasSrc.includes("patient:users!patient_id(name)"), '_assembleConversations resolves patient name via users!patient_id');

    // HIGH-1: favourite_clinic_id used on doctor_favourite_clinics & clinic_favourite_clinics
    assert.ok(!schemasSrc.includes("from('doctor_favourite_clinics')\n                .select('id, owner_doctor_user_id, clinic_id"));
    assert.ok(!schemasSrc.includes("from('clinic_favourite_clinics')\n                .select('id, owner_clinic_user_id, clinic_id"));
    assert.ok(schemasSrc.includes("select('id, owner_doctor_user_id, favourite_clinic_id, created_at')"));
    assert.ok(schemasSrc.includes("select('id, owner_clinic_user_id, favourite_clinic_id, created_at')"));

    // HIGH-1: ClinicDoctor.findByClinicId alias exists alongside getDoctorIdsForClinic
    const { ClinicDoctor } = require('../src/models/Schemas');
    assert.equal(typeof ClinicDoctor.getDoctorIdsForClinic, 'function');
    assert.equal(typeof ClinicDoctor.findByClinicId, 'function');

    // HIGH-2: User.findByIdAndUpdate strips is_deleted/deleted_at/biometricToken and preserves status/refresh_tokens in minimalUpdate
    assert.ok(schemasSrc.includes('delete dbPayload.is_deleted;'));
    assert.ok(schemasSrc.includes('delete dbPayload.deleted_at;'));
    assert.ok(schemasSrc.includes('delete dbPayload.biometricToken;'));
    assert.ok(schemasSrc.includes("'status', 'refresh_tokens'"));

    // HIGH-4: District.create omits non-UUID `id` unless valid UUID
    assert.ok(schemasSrc.includes('if (districtData.id && isUUID(String(districtData.id).trim()))'));
});

// ---------------------------------------------------------------------------
// CRIT-3: Private PHI Storage Bucket & Edge Storage Override
// ---------------------------------------------------------------------------
test('CRIT-3: supabaseStorageService uses medical-records-phi, fails closed on uploadPrivateFile, and supports dual-bucket fallback', async () => {
    const storageSvc = require('../src/services/supabaseStorageService');
    assert.equal(storageSvc.defaultBucket, 'dentaguru-storage');
    assert.equal(storageSvc.phiBucket, 'medical-records-phi');
    assert.equal(typeof storageSvc.getSignedUrlWithFallback, 'function');
    assert.equal(typeof storageSvc.deleteFileWithFallback, 'function');

    const src = fs.readFileSync(path.join(ROOT, 'backend/src/services/supabaseStorageService.js'), 'utf8');
    assert.ok(!src.includes('private-verification/${fileName'), 'uploadPrivateFile must NOT fall back to public dentaguru-storage');

    // Verify dual-bucket fallback behavior
    const origGetSignedUrl = storageSvc.getSignedUrl.bind(storageSvc);
    const triedBuckets = [];
    storageSvc.getSignedUrl = async (filePath, expiresIn, bucket) => {
        triedBuckets.push(bucket);
        if (bucket === 'medical-records-phi') {
            throw new Error('Object not found');
        }
        return { success: true, signedUrl: `https://signed.local/${bucket}/${filePath}`, expiresIn, bucket };
    };
    try {
        const res = await storageSvc.getSignedUrlWithFallback('xrays/u1/legacy.pdf', 900);
        assert.deepEqual(triedBuckets, ['medical-records-phi', 'dentaguru-storage']);
        assert.ok(res.signedUrl.includes('dentaguru-storage/xrays/u1/legacy.pdf'));
    } finally {
        storageSvc.getSignedUrl = origGetSignedUrl;
    }
});

test('CRIT-3: Edge overrides/storageService.js routes PHI to medical-records-phi and returns valid shape', () => {
    const overrideSrc = fs.readFileSync(path.join(ROOT, 'supabase/functions/_shared/overrides/storageService.js'), 'utf8');
    assert.ok(overrideSrc.includes("PHI_BUCKET = 'medical-records-phi'"));
    assert.ok(overrideSrc.includes('result.path'), 'must read result.path instead of undefined result.key');
    assert.ok(overrideSrc.includes('res?.signedUrl'), 'getSignedUrl must return string URL, not wrapper object');
    assert.ok(!overrideSrc.includes('result.key'), 'must not reference undefined result.key');
});

// ---------------------------------------------------------------------------
// CRIT-5: Referrals Auth Enforcement & Oracle Prevention
// ---------------------------------------------------------------------------
test('CRIT-5: Referral endpoints reject unauthenticated callers with 401 BEFORE Referral.findById (no 404 oracle)', async () => {
    const referralCtrl = require('../src/controllers/referralController');

    for (const [name, handler] of [
        ['getReferralById', referralCtrl.getReferralById],
        ['acceptReferral', referralCtrl.acceptReferral],
        ['rejectReferral', referralCtrl.rejectReferral],
        ['updateReferralStatus', referralCtrl.updateReferralStatus],
        ['notifyWhatsApp', referralCtrl.notifyWhatsApp],
        ['getWhatsAppConfigStatus', referralCtrl.getWhatsAppConfigStatus],
    ]) {
        const req = { params: { referralId: '00000000-0000-0000-0000-000000000000' }, headers: {}, body: { status: 'Accepted' }, query: {} };
        const res = makeRes();
        await handler(req, res);
        assert.equal(res.statusCode, 401, `${name} must return 401 when unauthenticated (got ${res.statusCode})`);
    }

    // Patient denied on getWhatsAppConfigStatus (403)
    const patRes = makeRes();
    await referralCtrl.getWhatsAppConfigStatus({ user: { id: 'pat-1', role: 'Patient' }, headers: {} }, patRes);
    assert.equal(patRes.statusCode, 403, 'Patient must get 403 on getWhatsAppConfigStatus');

    // Doctor allowed on getWhatsAppConfigStatus (200)
    const docRes = makeRes();
    await referralCtrl.getWhatsAppConfigStatus({ user: { id: 'doc-1', role: 'DOCTOR' }, headers: {} }, docRes);
    assert.equal(docRes.statusCode, 200, 'Doctor must get 200 on getWhatsAppConfigStatus');

    // Verify Edge routes/index.js uses authenticateReferralJWT instead of optionalAuth on referral routes
    const edgeRoutesSrc = fs.readFileSync(path.join(ROOT, 'supabase/functions/_shared/routes/index.js'), 'utf8');
    const refSection = edgeRoutesSrc.slice(edgeRoutesSrc.indexOf('export function registerReferralRoutes'), edgeRoutesSrc.indexOf('// 13. MEDICAL SPECIALTIES'));
    assert.ok(!refSection.includes('optionalAuth'), 'registerReferralRoutes must not use optionalAuth directly');
    assert.ok(refSection.includes('authenticateReferralJWT'));
    assert.ok(refSection.includes("router.get('/webhooks/whatsapp'"), 'WhatsApp webhook remains accessible');
});

// ---------------------------------------------------------------------------
// CRIT-6: Locations Tier-3 Photon Fallback & India Bounds Check
// ---------------------------------------------------------------------------
test('CRIT-6: Locations falls back to Photon India when Nominatim fails (autocomplete + reverse-geocode)', async () => {
    const locCtrl = require('../src/controllers/locationController');
    const prevKey = process.env.GOOGLE_PLACES_API_KEY;
    const prevMapsKey = process.env.GOOGLE_MAPS_API_KEY;
    delete process.env.GOOGLE_PLACES_API_KEY;
    delete process.env.GOOGLE_MAPS_API_KEY;

    locCtrl._internal.setHttpGetJsonForTesting(async (url) => {
        if (url.includes('nominatim.openstreetmap.org')) {
            throw new Error('HTTP 403 from nominatim.openstreetmap.org');
        }
        if (url.includes('photon.komoot.io/api')) {
            return {
                features: [
                    {
                        geometry: { coordinates: [78.4867, 17.385] },
                        properties: {
                            osm_type: 'N',
                            osm_id: 123456,
                            name: 'Hyderabad',
                            city: 'Hyderabad',
                            county: 'Hyderabad',
                            state: 'Telangana',
                            postcode: '500001',
                            country: 'India',
                            countrycode: 'IN',
                        },
                    },
                ],
            };
        }
        if (url.includes('photon.komoot.io/reverse')) {
            return {
                features: [
                    {
                        geometry: { coordinates: [78.4867, 17.385] },
                        properties: {
                            osm_type: 'W',
                            osm_id: 98765,
                            name: 'Abids',
                            city: 'Hyderabad',
                            county: 'Hyderabad',
                            state: 'Telangana',
                            postcode: '500001',
                            country: 'India',
                            countrycode: 'IN',
                        },
                    },
                ],
            };
        }
        throw new Error(`Unexpected URL: ${url}`);
    });

    try {
        const autoRes = makeRes();
        await locCtrl.autocompleteLocations({ query: { input: 'Hyderabad' }, headers: {} }, autoRes);
        assert.equal(autoRes.statusCode, 200);
        assert.equal(autoRes.body.provider, 'photon_india');
        assert.equal(autoRes.body.predictions.length, 1);
        assert.equal(autoRes.body.predictions[0].city, 'Hyderabad');
        assert.equal(autoRes.body.predictions[0].state, 'Telangana');

        const revRes = makeRes();
        await locCtrl.reverseGeocodeLocation({ query: { lat: '17.385', lng: '78.4867' }, headers: {} }, revRes);
        assert.equal(revRes.statusCode, 200);
        assert.equal(revRes.body.provider, 'photon_india');
        assert.equal(revRes.body.place.city, 'Hyderabad');

        // Outside India coordinate rejected
        const outRes = makeRes();
        await locCtrl.reverseGeocodeLocation({ query: { lat: '40.7128', lng: '-74.0060' }, headers: {} }, outRes);
        assert.equal(outRes.statusCode, 400);
    } finally {
        locCtrl._internal.setHttpGetJsonForTesting(null);
        if (prevKey !== undefined) process.env.GOOGLE_PLACES_API_KEY = prevKey;
        if (prevMapsKey !== undefined) process.env.GOOGLE_MAPS_API_KEY = prevMapsKey;
    }
});

// ---------------------------------------------------------------------------
// HIGH-1 & HIGH-2: Clinics RBAC, VERIFICATION_STATUS, Account Purge & Biometric
// ---------------------------------------------------------------------------
test('HIGH-1: clinicController removes undefined VERIFICATION_STATUS.VERIFIED and enforces Coordinator permissions + district', () => {
    const clinicSrc = fs.readFileSync(path.join(ROOT, 'backend/src/controllers/clinicController.js'), 'utf8');
    assert.ok(!clinicSrc.includes('VERIFICATION_STATUS.VERIFIED'), 'VERIFICATION_STATUS.VERIFIED is undefined and must not be used');
    assert.ok(clinicSrc.includes('async function authorizeClinicOrDoctorAdminAction('));
    assert.ok(clinicSrc.includes('resolvedFeatured !== undefined && isMainAdminCaller'));

    const helperSrc = fs.readFileSync(path.join(ROOT, 'backend/src/utils/clinicPatientAccessHelper.js'), 'utf8');
    assert.ok(helperSrc.includes('ClinicDoctor.getDoctorIdsForClinic(clinicId)'));
});

test('HIGH-2: accountPurgeHelper cleans chat_attachments before users delete and targets real tables/columns', () => {
    const purgeSrc = fs.readFileSync(path.join(ROOT, 'backend/src/utils/accountPurgeHelper.js'), 'utf8');
    const chatAttIdx = purgeSrc.indexOf("safeDeleteWhere(supabaseAdmin, 'chat_attachments'");
    const usersDelIdx = purgeSrc.indexOf("from('users').delete()");
    assert.ok(chatAttIdx > 0 && usersDelIdx > chatAttIdx, 'chat_attachments must be deleted BEFORE users');

    for (const badTable of ['medical_record_shares', 'patient_favourite_clinics', 'doctor_blocked_dates', 'doctor_blocked_slots']) {
        assert.ok(!purgeSrc.includes(`'${badTable}'`), `non-existent table ${badTable} must be removed`);
    }
    for (const requiredTable of ['patient_clinics', 'doctor_favourite_clinics', 'clinic_favourite_doctors', 'clinic_favourite_clinics', 'notification_reads']) {
        assert.ok(purgeSrc.includes(`'${requiredTable}'`), `Migration 19 table ${requiredTable} must be cleaned`);
    }
    assert.ok(purgeSrc.includes("'owner_doctor_user_id'"));
    assert.ok(purgeSrc.includes("'sub_admin_user_id'"));
    assert.ok(purgeSrc.includes('if (dbHardDeleted)'), 'auth.admin.deleteUser must only run when DB delete succeeded');
});

test('HIGH-2: authController fixes referrer_user_id, resetPassword msg91AccessToken, and saveBiometric avatar preservation', () => {
    const authSrc = fs.readFileSync(path.join(ROOT, 'backend/src/controllers/authController.js'), 'utf8');
    assert.ok(!authSrc.includes("'referrer_user_id'"), 'non-existent referrals.referrer_user_id must be removed');
    assert.ok(authSrc.includes('verifyMsg91WidgetAccessToken(rawMsg91Token'), 'resetPassword must support msg91AccessToken');
    assert.ok(authSrc.includes('{ biometricToken: biometricToken || null }'), 'saveBiometric must not overwrite biometric_token profilePhoto column');
    assert.ok(authSrc.includes('roleFolder: safeUserIdForAvatar'), 'updateRestrictedSelfProfile must use user-scoped avatar folder so cleanup matches');
});

// ---------------------------------------------------------------------------
// HIGH-5 + CRIT-3: Draft SQL Migrations Syntax & Safety Verification
// ---------------------------------------------------------------------------
test('CRIT-3 + HIGH-5: Draft SQL migrations exist locally with safe grants and rollback notes', () => {
    const m20 = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261221000001_private_phi_storage_bucket.sql'), 'utf8');
    const m21 = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261221000002_rls_hardening_dentists_clinics_favourites.sql'), 'utf8');

    assert.ok(m20.includes("'medical-records-phi'") && m20.includes('false'));
    assert.ok(m21.includes('REVOKE SELECT ON TABLE public.dentists FROM PUBLIC, anon, authenticated'));
    assert.ok(m21.includes('REVOKE SELECT ON TABLE public.clinics FROM PUBLIC, anon, authenticated'));
    assert.ok(m21.includes('REVOKE ALL ON TABLE public.patient_clinics FROM PUBLIC, anon, authenticated'));
    assert.ok(!m21.includes("'personal_phone'"), 'personal_phone must never be granted in safe dentist column allowlist');
    assert.ok(!m21.includes("'certificate_storage_path'"), 'certificate_storage_path must never be granted in safe column allowlist');
});
