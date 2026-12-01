const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const jwt = require('jsonwebtoken');

const app = require('../src/app');
const Schemas = require('../src/models/Schemas');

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
            }
        }, (res) => {
            let raw = '';
            res.on('data', (chunk) => { raw += chunk; });
            res.on('end', () => {
                let json = {};
                try {
                    json = raw ? JSON.parse(raw) : {};
                } catch (_) {
                    json = { raw };
                }
                resolve({ status: res.statusCode, json });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('Favourite Doctor Refer a Friend end-to-end backend workflow (validation, no auto-user creation, duplicate prevention, notifications, Patient/Doctor/Admin views, status update)', async () => {
    const prevEnv = process.env.NODE_ENV;
    const prevJwt = process.env.JWT_SECRET;

    const origUserFindById = Schemas.User.findById;
    const origUserFindOne = Schemas.User.findOne;
    const origUserCreate = Schemas.User.create;
    const origDentistFindById = Schemas.Dentist.findById;
    const origDentistFindOne = Schemas.Dentist.findOne;
    const origClinicFindById = Schemas.Clinic.findById;
    const origClinicFindOne = Schemas.Clinic.findOne;
    const origRefCreate = Schemas.Referral.create;
    const origRefCheckDup = Schemas.Referral.checkDuplicate;
    const origRefFind = Schemas.Referral.find;
    const origRefFindAll = Schemas.Referral.findAll;
    const origRefFindById = Schemas.Referral.findById;
    const origRefUpdate = Schemas.Referral.findByIdAndUpdate;
    const origNotifCreate = Schemas.Notification.create;
    const origPprFind = Schemas.PatientProblemRequest.find;

    const users = [
        { id: '11111111-1111-4111-8111-111111111111', name: 'Ananya Sharma', phone: '9000011111', email: 'ananya@example.com', role: 'Patient', city: 'Hyderabad', state: 'Telangana', pincode: '500032' },
        { id: '22222222-2222-4222-8222-222222222222', name: 'Dr. Kavitha Reddy', phone: '9000022222', email: 'kavitha@example.com', role: 'Dentist', city: 'Hyderabad', state: 'Telangana', pincode: '500032' },
        { id: '33333333-3333-4333-8333-333333333333', name: 'Main Admin', phone: '9000033333', email: 'admin@example.com', role: 'ADMIN' },
        { id: '44444444-4444-4444-8444-444444444444', name: 'Other Patient', phone: '9000044444', email: 'other@example.com', role: 'Patient' },
    ];
    const dentists = [
        {
            id: 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
            user_id: '22222222-2222-4222-8222-222222222222',
            name: 'Dr. Kavitha Reddy',
            speciality: 'Cardiology',
            specialty: 'Cardiology',
            qualifications: 'MBBS, MD (Cardiology)',
            experience_years: 12,
            clinic_id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
            clinic_name: 'GS Heart Center',
            clinic_address: 'Banjara Hills, Hyderabad',
            city: 'Hyderabad',
            pincode: '500034',
            is_available: true,
            availability_status: 'Available',
            users: users[1]
        }
    ];
    const clinics = [
        { id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', clinic_name: 'GS Heart Center', location: 'Banjara Hills, Hyderabad', city: 'Hyderabad', pincode: '500034' }
    ];

    const storedReferrals = [];
    const storedNotifications = [];
    let autoCreatedUserCount = 0;

    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        process.env.NODE_ENV = 'test';
        process.env.JWT_SECRET = 'test_friend_referral_secret_key_1234567890';

        Schemas.User.findById = async (id) => users.find(u => u.id === id) || null;
        Schemas.User.findOne = async (filter = {}) => {
            if (filter.phone) {
                const target = Schemas.canonicalPhone10(filter.phone);
                return users.find(u => Schemas.canonicalPhone10(u.phone) === target) || null;
            }
            if (filter.email) {
                return users.find(u => String(u.email || '').toLowerCase() === String(filter.email).toLowerCase()) || null;
            }
            return null;
        };
        Schemas.User.create = async (data) => {
            autoCreatedUserCount += 1;
            const created = { id: `auto-user-${autoCreatedUserCount}`, ...data };
            users.push(created);
            return created;
        };
        Schemas.Dentist.findById = async (id) => dentists.find(d => d.id === id) || null;
        Schemas.Dentist.findOne = async (filter = {}) => {
            if (filter.user_id) return dentists.find(d => d.user_id === filter.user_id) || null;
            if (filter.id) return dentists.find(d => d.id === filter.id) || null;
            return null;
        };
        Schemas.Clinic.findById = async (id) => clinics.find(c => c.id === id) || null;
        Schemas.Clinic.findOne = async (filter = {}) => clinics.find(c => c.clinic_name === filter.clinic_name) || null;
        Schemas.PatientProblemRequest.find = async () => [];

        Schemas.Referral.checkDuplicate = async (referrerId, mobile, doctorId) => {
            const m10 = Schemas.canonicalPhone10(mobile);
            return storedReferrals.find(r =>
                r.referrer_patient_id === referrerId &&
                Schemas.canonicalPhone10(r.referred_patient_mobile) === m10 &&
                (!doctorId || r.doctor_id === doctorId || r.assigned_doctor_id === doctorId) &&
                String(r.status).toLowerCase() === 'pending'
            ) || null;
        };
        Schemas.Referral.create = async (data) => {
            const row = {
                id: `ref-uuid-${storedReferrals.length + 1}`,
                created_at: new Date().toISOString(),
                updated_at: new Date().toISOString(),
                ...data,
            };
            storedReferrals.unshift(row);
            return row;
        };
        Schemas.Referral.find = async (filter = {}) => {
            return storedReferrals.filter(r => {
                if (filter.referrer_patient_id && r.referrer_patient_id !== filter.referrer_patient_id) return false;
                if (filter.doctor_id) {
                    if (typeof filter.doctor_id === 'object' && Array.isArray(filter.doctor_id.$in)) {
                        if (!filter.doctor_id.$in.includes(r.doctor_id) && !filter.doctor_id.$in.includes(r.assigned_doctor_id)) {
                            return false;
                        }
                    } else if (r.doctor_id !== filter.doctor_id && r.assigned_doctor_id !== filter.doctor_id) {
                        return false;
                    }
                }
                return true;
            });
        };
        if (typeof Schemas.Referral.findAll === 'function') {
            Schemas.Referral.findAll = async () => [...storedReferrals];
        }
        Schemas.Referral.findById = async (id) => storedReferrals.find(r => r.id === id) || null;
        Schemas.Referral.findByIdAndUpdate = async (id, patch) => {
            const row = storedReferrals.find(r => r.id === id);
            if (!row) return null;
            Object.assign(row, patch, { updated_at: new Date().toISOString() });
            return row;
        };
        Schemas.Notification.create = async (n) => {
            storedNotifications.push(n);
            return { id: `notif-${storedNotifications.length}`, ...n };
        };

        const req = createRequester(server);
        const patientToken = jwt.sign({ id: users[0].id, role: 'Patient' }, process.env.JWT_SECRET);
        const doctorToken = jwt.sign({ id: users[1].id, role: 'Dentist' }, process.env.JWT_SECRET);
        const adminToken = jwt.sign({ id: users[2].id, role: 'ADMIN' }, process.env.JWT_SECRET);
        const otherPatientToken = jwt.sign({ id: users[3].id, role: 'Patient' }, process.env.JWT_SECRET);

        // 1. Validation rejects invalid mobile & invalid email
        const badMobileRes = await req('POST', '/api/v1/referrals', { Authorization: `Bearer ${patientToken}` }, {
            referredPatientName: 'Rohan Verma',
            referredPatientMobile: '12345',
            requiredSpecialist: 'Cardiology',
            doctorId: dentists[0].id,
            isFriendReferral: true,
        });
        assert.strictEqual(badMobileRes.status, 400);

        const badEmailRes = await req('POST', '/api/v1/referrals', { Authorization: `Bearer ${patientToken}` }, {
            referredPatientName: 'Rohan Verma',
            referredPatientMobile: '9876543210',
            referredPatientEmail: 'not-an-email',
            requiredSpecialist: 'Cardiology',
            doctorId: dentists[0].id,
            isFriendReferral: true,
        });
        assert.strictEqual(badEmailRes.status, 400);

        // 2. Valid friend referral submission succeeds without auto-creating friend account
        const createRes = await req('POST', '/api/v1/referrals', { Authorization: `Bearer ${patientToken}` }, {
            referredPatientName: 'Rohan Verma',
            referredPatientMobile: '+91 98765 43210',
            referredPatientEmail: 'rohan.verma@example.com',
            requiredSpecialist: 'Cardiology',
            referralMessage: 'Best cardiologist for annual checkup.',
            doctorId: dentists[0].id,
            doctorName: dentists[0].name,
            doctorClinicName: dentists[0].clinic_name,
            isFriendReferral: true,
            source: 'favourite_doctor',
        });

        assert.strictEqual(createRes.status, 201, JSON.stringify(createRes.json));
        assert.strictEqual(createRes.json.success, true);
        assert.strictEqual(autoCreatedUserCount, 0, 'Must NOT auto-create user account for referred friend');
        const createdRef = createRes.json.referral;
        assert.match(createdRef.displayReferralId, /^REF-\d{8}-[A-F0-9]{6}$/);
        assert.strictEqual(createdRef.referrerPatientId, users[0].id);
        assert.strictEqual(createdRef.doctorId, dentists[0].id);
        assert.strictEqual(createdRef.referredPatientName, 'Rohan Verma');
        assert.strictEqual(createdRef.referredPatientMobile, '9876543210');
        assert.strictEqual(createdRef.referredPatientEmail, 'rohan.verma@example.com');
        assert.strictEqual(createdRef.clinicalComplaint, 'Best cardiologist for annual checkup.');
        assert.strictEqual(createdRef.status, 'Pending');

        // 3. Notifications sent to Doctor, Referring Patient, Clinic, and Admin without duplicates
        const doctorNotifs = storedNotifications.filter(n => n.recipient_role === 'Dentist' && n.recipient_id === users[1].id);
        const referrerNotifs = storedNotifications.filter(n => n.recipient_role === 'Patient' && n.recipient_id === users[0].id && n.type === 'REFERRAL_SUBMITTED');
        const adminNotifs = storedNotifications.filter(n => n.recipient_role === 'Admin');
        assert.strictEqual(doctorNotifs.length, 1, 'Doctor must receive exactly 1 notification');
        assert.strictEqual(referrerNotifs.length, 1, 'Referring patient must receive exactly 1 confirmation notification');
        assert.strictEqual(adminNotifs.length, 1, 'Admin must receive exactly 1 notification');

        // 4. Duplicate referral check catches normalized mobile variants (9876543210 vs +91 98765 43210)
        const dupRes = await req('POST', '/api/v1/referrals', { Authorization: `Bearer ${patientToken}` }, {
            referredPatientName: 'Rohan Verma',
            referredPatientMobile: '9876543210',
            requiredSpecialist: 'Cardiology',
            doctorId: dentists[0].id,
            isFriendReferral: true,
        });
        assert.strictEqual(dupRes.status, 409);
        assert.strictEqual(dupRes.json.isDuplicate, true);

        // 5. Patient, Doctor, and Admin views all see the referral; unauthorized patient is blocked (403)
        const myRefsRes = await req('GET', '/api/v1/referrals/my-referrals', { Authorization: `Bearer ${patientToken}` });
        assert.strictEqual(myRefsRes.status, 200);
        assert.strictEqual(myRefsRes.json.referrals.length, 1);
        assert.strictEqual(myRefsRes.json.referrals[0].displayReferralId, createdRef.displayReferralId);

        const docRefsRes = await req('GET', '/api/v1/referrals/doctor', { Authorization: `Bearer ${doctorToken}` });
        assert.strictEqual(docRefsRes.status, 200);
        assert.strictEqual(docRefsRes.json.referrals.length, 1);
        assert.strictEqual(docRefsRes.json.referrals[0].referrerPatientName, 'Ananya Sharma');
        assert.strictEqual(docRefsRes.json.referrals[0].referredPatientEmail, 'rohan.verma@example.com');

        const adminRefsRes = await req('GET', '/api/v1/referrals/all', { Authorization: `Bearer ${adminToken}` });
        assert.strictEqual(adminRefsRes.status, 200);
        assert.strictEqual(adminRefsRes.json.referrals.length, 1);

        const unauthRes = await req('GET', `/api/v1/referrals/${createdRef.id}`, { Authorization: `Bearer ${otherPatientToken}` });
        assert.strictEqual(unauthRes.status, 403, 'Unauthorized patient must not access friend referral details');

        // 6. Doctor accepts referral -> status transitions cleanly to Accepted
        const acceptRes = await req('PATCH', `/api/v1/referrals/${createdRef.id}/accept`, { Authorization: `Bearer ${doctorToken}` }, {});
        assert.strictEqual(acceptRes.status, 200);
        assert.strictEqual(acceptRes.json.referral.status, 'Accepted');
    } finally {
        server.close();
        Schemas.User.findById = origUserFindById;
        Schemas.User.findOne = origUserFindOne;
        Schemas.User.create = origUserCreate;
        Schemas.Dentist.findById = origDentistFindById;
        Schemas.Dentist.findOne = origDentistFindOne;
        Schemas.Clinic.findById = origClinicFindById;
        Schemas.Clinic.findOne = origClinicFindOne;
        Schemas.Referral.create = origRefCreate;
        Schemas.Referral.checkDuplicate = origRefCheckDup;
        Schemas.Referral.find = origRefFind;
        if (origRefFindAll) Schemas.Referral.findAll = origRefFindAll;
        Schemas.Referral.findById = origRefFindById;
        Schemas.Referral.findByIdAndUpdate = origRefUpdate;
        Schemas.Notification.create = origNotifCreate;
        Schemas.PatientProblemRequest.find = origPprFind;
        process.env.NODE_ENV = prevEnv;
        process.env.JWT_SECRET = prevJwt;
    }
});
