/**
 * Backend Tests: Patient Preferred Language in Doctor Dashboard, Appointments, and Referrals
 *
 * Run: node tests/patient_preferred_language.test.js
 */

process.env.NODE_ENV = 'test';

const assert = require('assert');
const {
    extractPatientLanguageInfo,
    parseLanguageList,
} = require('../src/utils/patientLanguageHelper');
const { sanitizePatientRecordForDoctor } = require('../src/utils/doctorPatientAccessHelper');
const { enrichAppointmentRecord } = require('../src/controllers/appointmentController');
const Schemas = require('../src/models/Schemas');
const authController = require('../src/controllers/authController');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        headers: {},
        set(k, v) { this.headers[String(k).toLowerCase()] = v; return this; },
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
}

async function runTests() {
    let passed = 0;
    let failed = 0;

    async function test(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}\n     ${err.stack || err.message}`);
            failed++;
        }
    }

    console.log('\n🧪 Running Patient Preferred Language Backend Tests...\n');

    await test('1. Patient selects Telugu -> resolves Telugu', async () => {
        const userRow = {
            id: 'pat-1',
            name: 'Raghu',
            phone: '9000000001',
            device_token: JSON.stringify({ languages: ['Telugu'] }),
        };
        const info = extractPatientLanguageInfo(userRow);
        assert.deepStrictEqual(info.languages, ['Telugu']);
        assert.strictEqual(info.preferredLanguage, 'Telugu');
        assert.strictEqual(info.hasLanguage, true);

        const sanitized = sanitizePatientRecordForDoctor(userRow, ['appointment']);
        assert.deepStrictEqual(sanitized.languages, ['Telugu']);
        assert.strictEqual(sanitized.preferredLanguage, 'Telugu');
    });

    await test('2. Patient selects English -> resolves English', async () => {
        const userRow = {
            id: 'pat-2',
            name: 'Anita',
            phone: '9000000002',
            device_token: JSON.stringify({ languages: ['English'] }),
        };
        const sanitized = sanitizePatientRecordForDoctor(userRow, ['appointment']);
        assert.deepStrictEqual(sanitized.languages, ['English']);
        assert.strictEqual(sanitized.preferredLanguage, 'English');
    });

    await test('3. Patient selects multiple languages -> resolves all without duplicates', async () => {
        const userRow = {
            id: 'pat-3',
            name: 'Pooja',
            phone: '9000000003',
            device_token: JSON.stringify({
                languages: ['Hindi', 'Telugu', 'English', 'Marathi', 'Kannada', 'hindi'],
                preferredLanguage: 'English',
            }),
        };
        const sanitized = sanitizePatientRecordForDoctor(userRow, ['appointment']);
        assert.deepStrictEqual(sanitized.languages, ['Hindi', 'Telugu', 'English', 'Marathi', 'Kannada']);
        assert.strictEqual(sanitized.preferredLanguage, 'Hindi, Telugu, English, Marathi, Kannada');
    });

    await test('4. Patient has no language selected -> returns empty array/string, NEVER defaults to English', async () => {
        const userRow = {
            id: 'pat-4',
            name: 'Anu',
            phone: '9000000004',
            device_token: JSON.stringify({ fcmToken: 'abc123' }),
        };
        const info = extractPatientLanguageInfo(userRow);
        assert.deepStrictEqual(info.languages, []);
        assert.strictEqual(info.preferredLanguage, '');
        assert.strictEqual(info.hasLanguage, false);

        const sanitized = sanitizePatientRecordForDoctor(userRow, ['appointment']);
        assert.deepStrictEqual(sanitized.languages, []);
        assert.strictEqual(sanitized.preferredLanguage, '');
    });

    await test('5. Appointment enrichment uses ONLY patient language and NEVER leaks doctor language', async () => {
        const apptWithTeluguPatient = {
            id: 'appt-1',
            patient_id: 'pat-telugu',
            dentist_id: 'doc-1',
            date: '2026-12-06',
            time_slot: '10:00 AM',
            status: 'CONFIRMED',
            patient: {
                id: 'pat-telugu',
                name: 'Surya',
                phone: '9000000010',
                device_token: JSON.stringify({ languages: ['Telugu'] }),
            },
            dentist: {
                id: 'doc-1',
                name: 'Dr. Jai',
                languages: ['Tamil', 'Malayalam'],
                users: {
                    id: 'doc-user-1',
                    name: 'Dr. Jai',
                    device_token: JSON.stringify({ languages: ['Tamil', 'Malayalam'] }),
                },
            },
        };

        const enrichedTelugu = enrichAppointmentRecord(apptWithTeluguPatient);
        assert.deepStrictEqual(enrichedTelugu.patient_languages, ['Telugu']);
        assert.strictEqual(enrichedTelugu.patient_preferred_language, 'Telugu');
        assert.deepStrictEqual(enrichedTelugu.patient.languages, ['Telugu']);
        assert.strictEqual(enrichedTelugu.patient.preferredLanguage, 'Telugu');

        const apptWithNoLanguagePatient = {
            ...apptWithTeluguPatient,
            id: 'appt-2',
            patient_id: 'pat-none',
            patient: {
                id: 'pat-none',
                name: 'Satya',
                phone: '9000000011',
                device_token: JSON.stringify({ age: '35' }),
            },
        };
        const enrichedNone = enrichAppointmentRecord(apptWithNoLanguagePatient);
        assert.deepStrictEqual(enrichedNone.patient_languages, []);
        assert.strictEqual(enrichedNone.patient_preferred_language, '');
        assert.deepStrictEqual(enrichedNone.patient.languages, []);
        assert.strictEqual(enrichedNone.patient.preferredLanguage, '');
    });

    await test('6. updatePatientProfile replaces old language cleanly without stale preferredLanguage', async () => {
        const origFindById = Schemas.User.findById;
        const origFindByIdAndUpdate = Schemas.User.findByIdAndUpdate;
        let savedRecord = {
            id: 'pat-update-1',
            name: 'Surya',
            role: 'Patient',
            phone: '9000000099',
            device_token: JSON.stringify({
                age: '30',
                gender: 'Male',
                city: 'Hyderabad',
                pincode: '500081',
                address: 'Madhapur',
                bloodGroup: 'O+',
                languages: ['Telugu'],
                preferredLanguage: 'Telugu',
            }),
        };

        Schemas.User.findById = async (id) => (id === 'pat-update-1' ? { ...savedRecord } : null);
        Schemas.User.findByIdAndUpdate = async (id, patch) => {
            savedRecord = { ...savedRecord, ...patch };
            return { ...savedRecord };
        };

        try {
            const req = {
                user: { id: 'pat-update-1', role: 'Patient' },
                body: {
                    completeProfile: false,
                    languages: ['Hindi', 'English'],
                },
            };
            const res = createMockRes();
            await authController.updatePatientProfile(req, res);

            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            assert.deepStrictEqual(res.body.user.languages, ['Hindi', 'English']);
            assert.strictEqual(res.body.user.preferredLanguage, 'Hindi, English');

            // Verify doctor-side sanitizer immediately reads the updated language
            const docView = sanitizePatientRecordForDoctor(savedRecord, ['appointment']);
            assert.deepStrictEqual(docView.languages, ['Hindi', 'English']);
            assert.strictEqual(docView.preferredLanguage, 'Hindi, English');
        } finally {
            Schemas.User.findById = origFindById;
            Schemas.User.findByIdAndUpdate = origFindByIdAndUpdate;
        }
    });

    await test('7. parseLanguageList strips placeholders and handles delimited lists', async () => {
        assert.deepStrictEqual(parseLanguageList('Telugu, Hindi / English'), ['Telugu', 'Hindi', 'English']);
        assert.deepStrictEqual(parseLanguageList(['null', 'N/A', 'Language Not Provided', 'Not Provided', '']), []);
        assert.deepStrictEqual(parseLanguageList(null), []);
    });

    await test('8. Patient registration saves exact selected language (Telugu/Hindi/English/empty) without defaulting to English', async () => {
        const origFindOne = Schemas.User.findOne;
        const origFindByMobile = Schemas.User.findByMobile;
        const origCreate = Schemas.User.create;
        const origFindByIdAndUpdate = Schemas.User.findByIdAndUpdate;

        const createdUsers = [];
        Schemas.User.findOne = async () => null;
        Schemas.User.findByMobile = async () => null;
        Schemas.User.findByIdAndUpdate = async (id, patch) => ({ id, ...patch });
        Schemas.User.create = async (payload) => {
            const row = { id: `pat-reg-${createdUsers.length + 1}`, ...payload };
            createdUsers.push(row);
            return row;
        };

        try {
            const scenarios = [
                { name: 'Anu Telugu', phone: '9111111101', languages: ['Telugu'], expectedLangs: ['Telugu'], expectedPref: 'Telugu' },
                { name: 'Riya Hindi', phone: '9111111102', languages: ['Hindi'], expectedLangs: ['Hindi'], expectedPref: 'Hindi' },
                { name: 'Sam English', phone: '9111111103', languages: ['English'], expectedLangs: ['English'], expectedPref: 'English' },
                { name: 'Nandu Unset', phone: '9111111104', languages: [], expectedLangs: [], expectedPref: '' },
            ];

            for (const s of scenarios) {
                const req = {
                    body: {
                        name: s.name,
                        phone: s.phone,
                        role: 'Patient',
                        city: 'Hyderabad',
                        pincode: '500081',
                        languages: s.languages,
                    },
                };
                const res = createMockRes();
                await authController.register(req, res);

                assert.strictEqual(res.statusCode, 201, `Expected 201 for ${s.name}, got ${res.statusCode}: ${JSON.stringify(res.body)}`);
                assert.deepStrictEqual(res.body.user.languages, s.expectedLangs);
                assert.strictEqual(res.body.user.preferredLanguage, s.expectedPref);

                const stored = createdUsers[createdUsers.length - 1];
                const docView = sanitizePatientRecordForDoctor(stored, ['appointment']);
                assert.deepStrictEqual(docView.languages, s.expectedLangs);
                assert.strictEqual(docView.preferredLanguage, s.expectedPref);
            }
        } finally {
            Schemas.User.findOne = origFindOne;
            Schemas.User.findByMobile = origFindByMobile;
            Schemas.User.create = origCreate;
            Schemas.User.findByIdAndUpdate = origFindByIdAndUpdate;
        }
    });

    await test('9. New patients selecting English, Telugu, Hindi, Tamil -> register -> getPatientProfile returns exact language', async () => {
        const origFindOne = Schemas.User.findOne;
        const origFindByMobile = Schemas.User.findByMobile;
        const origFindById = Schemas.User.findById;
        const origCreate = Schemas.User.create;
        const origFindByIdAndUpdate = Schemas.User.findByIdAndUpdate;

        const dbById = new Map();
        Schemas.User.findOne = async () => null;
        Schemas.User.findByMobile = async () => null;
        Schemas.User.findById = async (id) => dbById.get(id) || null;
        Schemas.User.findByIdAndUpdate = async (id, patch) => {
            const merged = { ...(dbById.get(id) || { id }), ...patch };
            dbById.set(id, merged);
            return merged;
        };
        Schemas.User.create = async (payload) => {
            // Simulate real staging DB where users.languages column does not exist (only device_token persists)
            const id = `pat-lang-${dbById.size + 1}`;
            const row = {
                id,
                name: payload.name,
                email: payload.email,
                phone: payload.phone,
                role: payload.role,
                city: payload.city,
                pincode: payload.pincode,
                state: payload.state,
                device_token: payload.device_token,
            };
            dbById.set(id, row);
            return row;
        };

        try {
            for (const lang of ['English', 'Telugu', 'Hindi', 'Tamil']) {
                const regReq = {
                    body: {
                        name: `Patient ${lang}`,
                        phone: `922222220${dbById.size + 1}`,
                        role: 'Patient',
                        city: 'Hyderabad',
                        pincode: '500081',
                        languages: [lang],
                        preferredLanguage: lang,
                    },
                };
                const regRes = createMockRes();
                await authController.register(regReq, regRes);
                assert.strictEqual(regRes.statusCode, 201);
                assert.deepStrictEqual(regRes.body.user.languages, [lang]);
                assert.strictEqual(regRes.body.user.preferredLanguage, lang);

                // Fetch via GET /auth/patient/profile (same endpoint Patient Dashboard uses)
                const profReq = { user: { id: regRes.body.user.id, role: 'Patient' } };
                const profRes = createMockRes();
                await authController.getPatientProfile(profReq, profRes);
                assert.strictEqual(profRes.statusCode, 200);
                assert.deepStrictEqual(profRes.body.user.languages, [lang]);
                assert.strictEqual(profRes.body.user.preferredLanguage, lang);
                assert.strictEqual(profRes.body.user.preferred_language, lang);
            }
        } finally {
            Schemas.User.findOne = origFindOne;
            Schemas.User.findByMobile = origFindByMobile;
            Schemas.User.findById = origFindById;
            Schemas.User.create = origCreate;
            Schemas.User.findByIdAndUpdate = origFindByIdAndUpdate;
        }
    });

    await test('10. Empty auto-created Patient stub upgrades cleanly on registration and persists selected Preferred Language', async () => {
        const origFindOne = Schemas.User.findOne;
        const origFindByMobile = Schemas.User.findByMobile;
        const origFindById = Schemas.User.findById;
        const origFindByIdAndUpdate = Schemas.User.findByIdAndUpdate;

        let stubUser = {
            id: 'pat-stub-1',
            name: 'Patient',
            email: 'user_9333333301@dentaguru.internal',
            phone: '9333333301',
            role: 'Patient',
            city: '',
            pincode: '',
            device_token: JSON.stringify({
                age: '',
                gender: '',
                city: '',
                pincode: '',
                languages: [],
                preferredLanguage: '',
                profileCompleted: false,
            }),
        };

        Schemas.User.findOne = async () => null;
        Schemas.User.findByMobile = async (phone) => (String(phone).includes('9333333301') ? { ...stubUser } : null);
        Schemas.User.findById = async (id) => (id === stubUser.id ? { ...stubUser } : null);
        Schemas.User.findByIdAndUpdate = async (id, patch) => {
            stubUser = { ...stubUser, ...patch };
            return { ...stubUser };
        };

        try {
            const regReq = {
                body: {
                    name: 'Lakshmi Devi',
                    phone: '9333333301',
                    role: 'Patient',
                    city: 'Vijayawada',
                    pincode: '520001',
                    languages: ['Telugu'],
                    preferredLanguage: 'Telugu',
                },
            };
            const regRes = createMockRes();
            await authController.register(regReq, regRes);
            assert.strictEqual(regRes.statusCode, 201, `Expected 201 stub upgrade, got ${regRes.statusCode}: ${JSON.stringify(regRes.body)}`);
            assert.strictEqual(regRes.body.user.id, 'pat-stub-1');
            assert.strictEqual(regRes.body.user.name, 'Lakshmi Devi');
            assert.deepStrictEqual(regRes.body.user.languages, ['Telugu']);
            assert.strictEqual(regRes.body.user.preferredLanguage, 'Telugu');

            const profReq = { user: { id: 'pat-stub-1', role: 'Patient' } };
            const profRes = createMockRes();
            await authController.getPatientProfile(profReq, profRes);
            assert.strictEqual(profRes.statusCode, 200);
            assert.deepStrictEqual(profRes.body.user.languages, ['Telugu']);
            assert.strictEqual(profRes.body.user.preferredLanguage, 'Telugu');
        } finally {
            Schemas.User.findOne = origFindOne;
            Schemas.User.findByMobile = origFindByMobile;
            Schemas.User.findById = origFindById;
            Schemas.User.findByIdAndUpdate = origFindByIdAndUpdate;
        }
    });

    console.log(`\nResults: ${passed} passed, ${failed} failed\n`);
    process.exit(failed > 0 ? 1 : 0);
}

runTests();
