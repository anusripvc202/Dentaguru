const assert = require('assert');
const jwt = require('jsonwebtoken');
const zlib = require('zlib');

process.env.JWT_SECRET = process.env.JWT_SECRET || 'admin-cal-export-test-secret-0123456789';
process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://isolated-unit-test.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'isolated-unit-test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'isolated-unit-test-service-role-key';

const Schemas = require('../src/models/Schemas');
const { authenticateJWT, requireMainAdmin, requirePermission } = require('../src/middleware/auth');
const adminActivityCalendar = require('../src/controllers/adminActivityCalendarController');
const adminDataExport = require('../src/controllers/adminDataExportController');

function createMockRes() {
    return {
        statusCode: 200,
        headers: {},
        body: null,
        setHeader(k, v) { this.headers[String(k).toLowerCase()] = v; },
        getHeader(k) { return this.headers[String(k).toLowerCase()]; },
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
        send(payload) { this.body = payload; return this; },
    };
}

async function runMiddlewareChain(middlewares, handler, req) {
    const res = createMockRes();
    for (const mw of middlewares) {
        let nextCalled = false;
        await mw(req, res, () => { nextCalled = true; });
        if (!nextCalled) return res;
    }
    await handler(req, res);
    return res;
}

function signToken(user) {
    return jwt.sign({ id: user.id, role: user.role, email: user.email }, process.env.JWT_SECRET, { expiresIn: '1h' });
}

/**
 * Minimal ZIP reader to verify every entry in the generated .xlsx archive decompresses cleanly.
 */
function parseZipEntries(zipBuf) {
    assert.strictEqual(zipBuf.readUInt32LE(0), 0x04034B50, 'XLSX must begin with ZIP local header PK\\x03\\x04');
    const entries = {};
    let offset = 0;
    while (offset + 30 <= zipBuf.length && zipBuf.readUInt32LE(offset) === 0x04034B50) {
        const compSize = zipBuf.readUInt32LE(offset + 18);
        const nameLen = zipBuf.readUInt16LE(offset + 26);
        const extraLen = zipBuf.readUInt16LE(offset + 28);
        const name = zipBuf.slice(offset + 30, offset + 30 + nameLen).toString('utf8');
        const dataStart = offset + 30 + nameLen + extraLen;
        const compressed = zipBuf.slice(dataStart, dataStart + compSize);
        entries[name] = zlib.inflateRawSync(compressed).toString('utf8');
        offset = dataStart + compSize;
    }
    return entries;
}

async function run() {
    console.log('\n🧪 Running Admin Activity Calendar & Complete Data Export Backend Tests\n');

    const SECRET_CANARY_PASSWORD = 'SUPER_SECRET_HASH_$2b$10$DO_NOT_EXPORT';
    const SECRET_CANARY_REFRESH = 'REFRESH_TOKEN_SECRET_XYZ_999';
    const SECRET_CANARY_DEVICE = '{"secretDeviceToken":"DEV_TOK_DO_NOT_EXPORT"}';
    const SECRET_CANARY_BIOMETRIC = 'BIO_SECRET_KEY_888';

    const usersList = [
        {
            id: 'usr-admin-1',
            name: 'GS Main Admin',
            email: 'admin@gshealth.in',
            phone: '9000000001',
            role: 'Admin',
            status: 'ACTIVE',
            password: SECRET_CANARY_PASSWORD,
            password_hash: SECRET_CANARY_PASSWORD,
            refresh_tokens: [SECRET_CANARY_REFRESH],
            device_token: SECRET_CANARY_DEVICE,
            biometric_token: SECRET_CANARY_BIOMETRIC,
            created_at: '2026-11-01T04:00:00.000Z',
        },
        {
            id: 'usr-sub-1',
            name: 'Hyderabad Coordinator',
            email: 'subhyd@gshealth.in',
            phone: '9000000002',
            role: 'Sub-Admin',
            status: 'ACTIVE',
            district: 'Hyderabad',
            password: SECRET_CANARY_PASSWORD,
            refresh_tokens: [SECRET_CANARY_REFRESH],
            created_at: '2026-12-05T05:00:00.000Z',
        },
        {
            id: 'usr-pat-1',
            name: 'Anu Reddy',
            email: 'anu@test.in',
            phone: '+91 9876543210',
            role: 'Patient',
            status: 'ACTIVE',
            gender: 'Female',
            city: 'Hyderabad',
            district: 'Hyderabad',
            state: 'Telangana',
            pincode: '500034',
            password: SECRET_CANARY_PASSWORD,
            password_hash: SECRET_CANARY_PASSWORD,
            refresh_tokens: [SECRET_CANARY_REFRESH],
            device_token: SECRET_CANARY_DEVICE,
            biometric_token: SECRET_CANARY_BIOMETRIC,
            created_at: '2026-12-10T04:30:00.000Z', // 10:00 AM IST on 2026-12-10
        },
        {
            id: 'usr-pat-2',
            name: '=CMD() Ravi Kumar',
            email: 'ravi@test.in',
            phone: '+91 9876500002',
            role: 'Patient',
            status: 'ACTIVE',
            gender: 'Male',
            city: 'Bengaluru',
            district: 'Bengaluru',
            state: 'Karnataka',
            pincode: '560038',
            password: SECRET_CANARY_PASSWORD,
            device_token: SECRET_CANARY_DEVICE,
            created_at: '2026-12-05T06:00:00.000Z', // 2026-12-05
        },
        {
            id: 'usr-doc-1',
            name: 'Dr. Priya Rao',
            email: 'priya@test.in',
            phone: '9888800001',
            role: 'Doctor',
            status: 'ACTIVE',
            city: 'Hyderabad',
            district: 'Hyderabad',
            created_at: '2026-12-10T05:00:00.000Z',
        },
        {
            id: 'usr-cln-1',
            name: 'Apex Dental & Care',
            email: 'apex@test.in',
            phone: '9111100001',
            role: 'Clinic',
            status: 'ACTIVE',
            city: 'Hyderabad',
            district: 'Hyderabad',
            created_at: '2026-12-10T05:15:00.000Z',
        },
    ];

    const clinicsList = [
        {
            id: 'cln-1',
            user_id: 'usr-cln-1',
            clinic_name: 'Apex Dental & Care',
            city: 'Hyderabad',
            district: 'Hyderabad',
            state: 'Telangana',
            pincode: '500034',
            phone: '+91 9111100001',
            email: 'apex@test.in',
            verification_status: 'APPROVED',
            status: 'ACTIVE',
            created_at: '2026-12-10T05:15:00.000Z',
        },
        {
            id: 'cln-2',
            user_id: 'usr-cln-2',
            clinic_name: 'Lotus Heart Hospital',
            city: 'Bengaluru',
            district: 'Bengaluru',
            state: 'Karnataka',
            pincode: '560038',
            phone: '+91 9222200002',
            email: 'lotus@test.in',
            verification_status: 'APPROVED',
            status: 'ACTIVE',
            created_at: '2026-12-05T05:15:00.000Z',
        },
    ];

    const dentistsList = [
        {
            id: 'dent-1',
            user_id: 'usr-doc-1',
            name: 'Dr. Priya Rao',
            speciality: 'Cardiology',
            qualifications: 'MBBS, MD',
            experience_years: 10,
            clinic_id: 'cln-1',
            clinic_name: 'Apex Dental & Care',
            clinic_phone: '+91 9111100001',
            city: 'Hyderabad',
            district: 'Hyderabad',
            verification_status: 'APPROVED',
            availability_status: 'Available',
            status: 'ACTIVE',
            created_at: '2026-12-10T05:00:00.000Z',
        },
        {
            id: 'dent-2',
            user_id: 'usr-doc-2',
            name: 'Dr. Vikram Sen',
            speciality: 'Orthodontics',
            qualifications: 'BDS, MDS',
            experience_years: 7,
            clinic_id: 'cln-2',
            clinic_name: 'Lotus Heart Hospital',
            clinic_phone: '+91 9222200002',
            city: 'Bengaluru',
            district: 'Bengaluru',
            verification_status: 'PENDING_VERIFICATION',
            availability_status: 'Available',
            status: 'ACTIVE',
            created_at: '2026-12-05T05:00:00.000Z',
        },
    ];

    const referralsList = [
        {
            id: 'ref-10-a',
            referral_code: 'REF-10A',
            patient_id: 'usr-pat-1',
            patient_name: 'Anu Reddy',
            patient_phone: '+91 9876543210',
            referred_by_id: 'usr-pat-2',
            referred_by_name: 'Ravi Kumar',
            referred_by_role: 'Patient',
            doctor_id: 'dent-1',
            doctor_name: 'Dr. Priya Rao',
            clinic_id: 'cln-1',
            clinic_name: 'Apex Dental & Care',
            specialty: 'Cardiology',
            status: 'Pending',
            created_at: '2026-12-10T05:30:00.000Z', // 11:00 AM IST on 2026-12-10
        },
        {
            id: 'ref-05-b',
            referral_code: 'REF-05B',
            patient_id: 'usr-pat-2',
            patient_name: 'Ravi Kumar',
            patient_phone: '+91 9876500002',
            referred_by_name: 'Dr. Priya Rao',
            referred_by_role: 'Doctor',
            doctor_id: 'dent-2',
            doctor_name: 'Dr. Vikram Sen',
            clinic_id: 'cln-2',
            clinic_name: 'Lotus Heart Hospital',
            specialty: 'Orthodontics',
            status: 'Accepted',
            created_at: '2026-12-05T08:00:00.000Z',
        },
    ];

    const appointmentsList = [
        {
            id: 'appt-10-completed',
            patient_id: 'usr-pat-1',
            patient_name: 'Anu Reddy',
            dentist_id: 'dent-1',
            clinic_id: 'cln-1',
            date: '2026-12-10',
            time_slot: '10:00 AM',
            consultation_type: 'In-Person',
            treatment: 'Cardiac Checkup',
            status: 'COMPLETED',
            actual_start_at: '2026-12-10T04:35:00.000Z',
            actual_end_at: '2026-12-10T05:00:00.000Z',
            created_at: '2026-12-09T09:00:00.000Z',
        },
        {
            id: 'appt-10-pending',
            patient_id: 'usr-pat-2',
            patient_name: 'Ravi Kumar',
            dentist_id: 'dent-2',
            clinic_id: 'cln-2',
            date: '2026-12-10',
            time_slot: '02:00 PM',
            consultation_type: 'Online',
            treatment: 'Braces Review',
            status: 'CONFIRMED',
            created_at: '2026-12-10T06:00:00.000Z',
        },
        {
            id: 'appt-10-cancelled',
            patient_id: 'usr-pat-1',
            patient_name: 'Anu Reddy',
            dentist_id: 'dent-1',
            clinic_id: 'cln-1',
            date: '2026-12-10',
            time_slot: '04:00 PM',
            consultation_type: 'In-Person',
            treatment: 'Follow-up',
            status: 'CANCELLED',
            created_at: '2026-12-10T06:30:00.000Z',
        },
    ];

    const problemRequestsList = [
        {
            id: 'prob-10-1',
            patient_id: 'usr-pat-1',
            patient_name: 'Anu Reddy',
            problem_category: 'Chest Pain',
            severity: 'High',
            specialty: 'Cardiology',
            assigned_dentist_id: 'dent-1',
            status: 'ADMIN_REVIEWED',
            created_at: '2026-12-10T04:45:00.000Z',
        },
    ];

    const assignmentsList = [
        {
            id: 'asgn-10-1',
            patient_id: 'usr-pat-1',
            dentist_id: 'dent-1',
            district: 'Hyderabad',
            assignment_source: 'ADMIN_ASSIGNED',
            status: 'ASSIGNED',
            created_at: '2026-12-10T05:05:00.000Z',
        },
    ];

    const orig = {
        userFind: Schemas.User.find,
        userFindById: Schemas.User.findById,
        dentistFind: Schemas.Dentist.find,
        clinicFind: Schemas.Clinic.find,
        apptFind: Schemas.Appointment.find,
        refFind: Schemas.Referral.find,
        prFind: Schemas.PatientProblemRequest.find,
        asgnFind: Schemas.PatientAssignmentHistory.find,
        shFind: Schemas.AppointmentStatusHistory.find,
        auditFind: Schemas.AuditLog.find,
        subPerms: Schemas.SubAdminPermission.getPermissionsForUser,
        subDists: Schemas.SubAdminDistrict.getDistrictsForSubAdmin,
    };

    try {
        Schemas.User.find = async () => usersList.map((u) => ({ ...u }));
        Schemas.User.findById = async (id) => usersList.find((u) => u.id === String(id || '').trim()) || null;
        Schemas.Dentist.find = async () => dentistsList.map((d) => ({ ...d }));
        Schemas.Clinic.find = async () => clinicsList.map((c) => ({ ...c }));
        Schemas.Appointment.find = async () => appointmentsList.map((a) => ({ ...a }));
        Schemas.Referral.find = async () => referralsList.map((r) => ({ ...r }));
        Schemas.PatientProblemRequest.find = async () => problemRequestsList.map((p) => ({ ...p }));
        Schemas.PatientAssignmentHistory.find = async () => assignmentsList.map((a) => ({ ...a }));
        Schemas.AppointmentStatusHistory.find = async () => [];
        Schemas.AuditLog.find = async () => [];
        Schemas.SubAdminPermission.getPermissionsForUser = async () => ['REPORT_VIEW', 'PATIENT_VIEW', 'APPOINTMENT_VIEW'];
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = async () => [{ district_id: 'dist-hyd', district_name: 'Hyderabad' }];

        const tokenAdmin = signToken(usersList[0]);
        const tokenSubAdmin = signToken(usersList[1]);
        const tokenPatient = signToken(usersList[2]);
        const tokenDoctor = signToken(usersList[4]);
        const tokenClinic = signToken(usersList[5]);

        const calMiddleware = [
            authenticateJWT,
            requirePermission('REPORT_VIEW', ['PATIENT_VIEW', 'APPOINTMENT_VIEW', 'REFERRAL_VIEW', 'ASSIGNMENT_VIEW']),
        ];
        const exportMiddleware = [authenticateJWT, requireMainAdmin];

        let passed = 0;

        // 1. Monthly Activity Calendar accurately aggregates active dates
        {
            const res = await runMiddlewareChain(calMiddleware, adminActivityCalendar.getMonthlyActivityCalendar, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { month: '2026-12', date: '2026-12-10' },
            });
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.strictEqual(res.body.month, '2026-12');
            assert.strictEqual(res.body.days['2026-12-10'].hasActivity, true);
            assert.strictEqual(res.body.days['2026-12-10'].referralsCount, 1);
            assert.strictEqual(res.body.days['2026-12-10'].appointmentsCount, 3);
            assert.strictEqual(res.body.days['2026-12-10'].completedVisitsCount, 1);
            assert.strictEqual(res.body.days['2026-12-05'].referralsCount, 1);
            assert.strictEqual(res.body.days['2026-12-15'], undefined);
            console.log('  ✅ 1. Monthly activity calendar highlights active dates with accurate counts');
            passed++;
        }

        // 2. Selected date daily summary distinguishes referrals, scheduled appointments, completed visits & cancelled
        {
            const res = await runMiddlewareChain(calMiddleware, adminActivityCalendar.getDailyActivitySummary, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { date: '2026-12-10' },
            });
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.referrals.length, 1);
            assert.strictEqual(res.body.referrals[0].id, 'ref-10-a');
            assert.strictEqual(res.body.appointmentsAndVisits.totals.scheduled, 3);
            assert.strictEqual(res.body.appointmentsAndVisits.totals.completed, 1);
            assert.strictEqual(res.body.appointmentsAndVisits.totals.pending, 1);
            assert.strictEqual(res.body.appointmentsAndVisits.totals.cancelled, 1);
            assert.strictEqual(res.body.appointmentsAndVisits.totals.completedVisits, 1);
            assert.strictEqual(res.body.patients.registeredCount, 1);
            assert.strictEqual(res.body.patients.visitedCount, 1); // ONLY Anu Reddy who had a COMPLETED visit (NOT Ravi who only had CONFIRMED)
            assert.strictEqual(res.body.doctors.length, 2);
            // Verify zero sensitive fields leaked anywhere in daily response
            const serialized = JSON.stringify(res.body);
            assert(!serialized.includes(SECRET_CANARY_PASSWORD), 'Must never leak password');
            assert(!serialized.includes(SECRET_CANARY_REFRESH), 'Must never leak refresh_tokens');
            assert(!serialized.includes(SECRET_CANARY_DEVICE), 'Must never leak device_token');
            assert(!serialized.includes(SECRET_CANARY_BIOMETRIC), 'Must never leak biometric_token');
            console.log('  ✅ 2. Daily summary isolates exact date, separates visits vs scheduled vs referrals, leaks zero secrets');
            passed++;
        }

        // 3. Empty date returns clean empty state (no dummy data)
        {
            const res = await runMiddlewareChain(calMiddleware, adminActivityCalendar.getDailyActivitySummary, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { date: '2026-12-20' },
            });
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.summary.totalActivities, 0);
            assert.deepStrictEqual(res.body.referrals, []);
            assert.deepStrictEqual(res.body.appointmentsAndVisits.items, []);
            assert.deepStrictEqual(res.body.otherActivities, []);
            console.log('  ✅ 3. Empty date returns clean empty state with zero dummy fallback records');
            passed++;
        }

        // 4. Sub-Admin calendar access is strictly district-scoped (sees Hyderabad only, not Bengaluru)
        {
            const res = await runMiddlewareChain(calMiddleware, adminActivityCalendar.getDailyActivitySummary, {
                headers: { authorization: `Bearer ${tokenSubAdmin}` },
                query: { date: '2026-12-10' },
            });
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.appointmentsAndVisits.items.length, 2); // Only Hyderabad appointments (cln-1)
            assert(res.body.appointmentsAndVisits.items.every((a) => a.clinicId === 'cln-1'));
            console.log('  ✅ 4. Sub-Admin activity calendar is strictly scoped to assigned districts');
            passed++;
        }

        // 5. Data Export Preview & Filter accuracy (Date range, All Dates, Doctor, Clinic, Visits-only)
        {
            const allPatients = await runMiddlewareChain(exportMiddleware, adminDataExport.getExportPreview, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { category: 'patients' },
            });
            assert.strictEqual(allPatients.statusCode, 200);
            assert.strictEqual(allPatients.body.totalRecords, 2);

            const datedPatients = await runMiddlewareChain(exportMiddleware, adminDataExport.getExportPreview, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { category: 'patients', fromDate: '2026-12-10', toDate: '2026-12-10' },
            });
            assert.strictEqual(datedPatients.statusCode, 200);
            assert.strictEqual(datedPatients.body.totalRecords, 1);

            const visitsOnly = await runMiddlewareChain(exportMiddleware, adminDataExport.getExportPreview, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { category: 'consultations_visits' },
            });
            assert.strictEqual(visitsOnly.statusCode, 200);
            assert.strictEqual(visitsOnly.body.totalRecords, 1, 'Consultations/Visits must only count actual completed/in-progress visits');

            const byDoctor = await runMiddlewareChain(exportMiddleware, adminDataExport.getExportPreview, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { category: 'referrals', doctorId: 'dent-1' },
            });
            assert.strictEqual(byDoctor.statusCode, 200);
            assert.strictEqual(byDoctor.body.totalRecords, 1);
            console.log('  ✅ 5. Export preview & filters (All Dates, Date Range, Doctor, Clinic, Visits-only) are accurate');
            passed++;
        }

        // 6. CSV, Excel (.xlsx), and PDF (.pdf) generation integrity + formula neutralization + zero sensitive data
        {
            // CSV
            const csvRes = await runMiddlewareChain(exportMiddleware, adminDataExport.downloadExportFile, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { category: 'patients', format: 'csv' },
            });
            assert.strictEqual(csvRes.statusCode, 200);
            assert(csvRes.getHeader('content-type').includes('text/csv'));
            assert.strictEqual(csvRes.getHeader('x-export-record-count'), '2');
            const csvStr = csvRes.body.toString('utf8');
            assert(csvStr.startsWith('\uFEFF'), 'CSV should include UTF-8 BOM');
            assert(csvStr.includes('Patient ID,Patient Name'), 'CSV must have meaningful headers');
            assert(csvStr.includes("'=CMD() Ravi Kumar"), 'CSV formula injection must be neutralized');
            assert(!csvStr.includes(SECRET_CANARY_PASSWORD));
            assert(!csvStr.includes(SECRET_CANARY_REFRESH));
            assert(!csvStr.includes(SECRET_CANARY_DEVICE));
            assert(!csvStr.includes(SECRET_CANARY_BIOMETRIC));

            // Excel .xlsx
            const xlsxRes = await runMiddlewareChain(exportMiddleware, adminDataExport.downloadExportFile, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { category: 'patients', format: 'xlsx' },
            });
            assert.strictEqual(xlsxRes.statusCode, 200);
            assert(xlsxRes.getHeader('content-type').includes('spreadsheetml.sheet'));
            assert.strictEqual(xlsxRes.getHeader('x-export-record-count'), '2');
            const entries = parseZipEntries(xlsxRes.body);
            assert(entries['[Content_Types].xml']);
            assert(entries['xl/workbook.xml']);
            assert(entries['xl/styles.xml']);
            assert(entries['xl/worksheets/sheet1.xml'].includes('Anu Reddy'));
            assert(entries['xl/worksheets/sheet1.xml'].includes('&apos;=CMD() Ravi Kumar'));
            assert(entries['xl/worksheets/sheet2.xml'].includes('Total Exported Records'));
            assert(!entries['xl/worksheets/sheet1.xml'].includes(SECRET_CANARY_PASSWORD));
            assert(!entries['xl/worksheets/sheet1.xml'].includes(SECRET_CANARY_DEVICE));

            // PDF .pdf
            const pdfRes = await runMiddlewareChain(exportMiddleware, adminDataExport.downloadExportFile, {
                headers: { authorization: `Bearer ${tokenAdmin}` },
                query: { category: 'appointments', format: 'pdf', fromDate: '2026-12-10', toDate: '2026-12-10' },
            });
            assert.strictEqual(pdfRes.statusCode, 200);
            assert.strictEqual(pdfRes.getHeader('content-type'), 'application/pdf');
            assert.strictEqual(pdfRes.getHeader('x-export-record-count'), '3');
            const pdfStr = pdfRes.body.toString('utf8');
            assert(pdfStr.startsWith('%PDF-1.4\n'), 'PDF must start with %PDF-1.4');
            assert(pdfStr.includes('xref\n'), 'PDF must include valid xref table');
            assert(pdfStr.trim().endsWith('%%EOF'), 'PDF must end with %%EOF');
            assert(pdfStr.includes('Total Records: 3'));
            assert(!pdfStr.includes(SECRET_CANARY_PASSWORD));
            console.log('  ✅ 6. CSV, Excel (.xlsx OOXML), and PDF (%PDF-1.4) generate validly with zero secret leakage');
            passed++;
        }

        // 7. Strict Authorization Enforcement (401 Unauthenticated & 403 Non-Admin / Sub-Admin on Export)
        {
            const unauthCal = await runMiddlewareChain(calMiddleware, adminActivityCalendar.getDailyActivitySummary, {
                headers: {}, query: { date: '2026-12-10' },
            });
            assert.strictEqual(unauthCal.statusCode, 401);

            const patCal = await runMiddlewareChain(calMiddleware, adminActivityCalendar.getDailyActivitySummary, {
                headers: { authorization: `Bearer ${tokenPatient}` }, query: { date: '2026-12-10' },
            });
            assert.strictEqual(patCal.statusCode, 403);

            const unauthExp = await runMiddlewareChain(exportMiddleware, adminDataExport.downloadExportFile, {
                headers: {}, query: { category: 'patients', format: 'csv' },
            });
            assert.strictEqual(unauthExp.statusCode, 401);

            for (const [label, tok] of [
                ['Patient', tokenPatient],
                ['Doctor', tokenDoctor],
                ['Clinic', tokenClinic],
                ['Sub-Admin', tokenSubAdmin],
            ]) {
                const blocked = await runMiddlewareChain(exportMiddleware, adminDataExport.downloadExportFile, {
                    headers: { authorization: `Bearer ${tok}` },
                    query: { category: 'patients', format: 'xlsx' },
                });
                assert.strictEqual(blocked.statusCode, 403, `${label} must be blocked from complete data export with 403`);
            }
            console.log('  ✅ 7. Unauthorized callers (401) and non-Main-Admin roles (403) strictly blocked on Calendar & Export');
            passed++;
        }

        console.log(`\n📊 Results: ${passed} passed, 0 failed\n`);
    } finally {
        Schemas.User.find = orig.userFind;
        Schemas.User.findById = orig.userFindById;
        Schemas.Dentist.find = orig.dentistFind;
        Schemas.Clinic.find = orig.clinicFind;
        Schemas.Appointment.find = orig.apptFind;
        Schemas.Referral.find = orig.refFind;
        Schemas.PatientProblemRequest.find = orig.prFind;
        Schemas.PatientAssignmentHistory.find = orig.asgnFind;
        Schemas.AppointmentStatusHistory.find = orig.shFind;
        Schemas.AuditLog.find = orig.auditFind;
        Schemas.SubAdminPermission.getPermissionsForUser = orig.subPerms;
        Schemas.SubAdminDistrict.getDistrictsForSubAdmin = orig.subDists;
    }
}

run().catch((err) => {
    console.error('❌ Test failed:', err);
    process.exit(1);
});
