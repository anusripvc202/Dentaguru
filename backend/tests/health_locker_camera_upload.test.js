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

test('Health Locker backend API: camera & multi-page PDF uploads across Health Record, Prescription, Medical Report, file validation, and strict patient ownership (403)', async () => {
    const prevEnv = process.env.NODE_ENV;
    const prevJwt = process.env.JWT_SECRET;

    const origUserFindById = Schemas.User.findById;
    const origRecordCreate = Schemas.MedicalRecord.create;
    const origRecordFind = Schemas.MedicalRecord.find;
    const origRecordFindById = Schemas.MedicalRecord.findById;
    const origRecordUpdate = Schemas.MedicalRecord.findByIdAndUpdate;
    const origRecordDelete = Schemas.MedicalRecord.findByIdAndDelete;

    const patientAId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const patientBId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    const users = [
        { id: patientAId, name: 'Ananya Sharma', phone: '9000011111', role: 'Patient' },
        { id: patientBId, name: 'Other Patient', phone: '9000022222', role: 'Patient' },
    ];
    const storedRecords = [];

    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        process.env.NODE_ENV = 'test';
        process.env.JWT_SECRET = 'health_locker_test_jwt_secret_1234567890';

        Schemas.User.findById = async (id) => users.find(u => u.id === id) || null;
        Schemas.MedicalRecord.create = async (data) => {
            const row = {
                id: `rec-uuid-${storedRecords.length + 1}`,
                created_at: new Date().toISOString(),
                updated_at: new Date().toISOString(),
                ...data,
            };
            storedRecords.unshift(row);
            return row;
        };
        Schemas.MedicalRecord.find = async (filter = {}) => {
            return storedRecords.filter(r => !filter.patient_id || r.patient_id === filter.patient_id);
        };
        Schemas.MedicalRecord.findById = async (id) => storedRecords.find(r => r.id === id) || null;
        Schemas.MedicalRecord.findByIdAndUpdate = async (id, patch) => {
            const row = storedRecords.find(r => r.id === id);
            if (!row) return null;
            Object.assign(row, patch, { updated_at: new Date().toISOString() });
            return row;
        };
        Schemas.MedicalRecord.findByIdAndDelete = async (id) => {
            const idx = storedRecords.findIndex(r => r.id === id);
            if (idx === -1) return null;
            return storedRecords.splice(idx, 1)[0];
        };

        const req = createRequester(server);
        const tokenA = jwt.sign({ id: patientAId, role: 'Patient' }, process.env.JWT_SECRET);
        const tokenB = jwt.sign({ id: patientBId, role: 'Patient' }, process.env.JWT_SECRET);

        // 1. Upload Health Record via camera
        const hrRes = await req('POST', '/api/v1/records', { Authorization: `Bearer ${tokenA}` }, {
            patientId: patientAId,
            recordSource: 'patient_upload',
            title: 'Annual Wellness Summary',
            category: 'Health Record',
            description: 'Routine physical checkup notes',
            recordDate: '2026-11-28',
            captureSource: 'camera',
            pageCount: 1,
            fileName: 'camera_scan_1.jpg',
            fileType: 'JPG',
            mimeType: 'image/jpeg',
            fileSize: 185400,
            storageKey: 'documents/camera_scan_1.jpg',
        });
        assert.strictEqual(hrRes.status, 201, JSON.stringify(hrRes.json));
        assert.strictEqual(hrRes.json.record.category, 'Health Record');
        assert.strictEqual(hrRes.json.record.recordDate, '2026-11-28');
        assert.strictEqual(hrRes.json.record.captureSource, 'camera');

        // 2. Upload Prescription (multi-page combined PDF) with doctor name & prescription date
        const rxRes = await req('POST', '/api/v1/records', { Authorization: `Bearer ${tokenA}` }, {
            patientId: patientAId,
            recordSource: 'patient_upload',
            title: 'Cardiology Prescription',
            category: 'Prescription',
            doctorName: 'Dr. Kavitha Narayanan',
            recordDate: '2026-11-29',
            captureSource: 'camera_multipage_pdf',
            pageCount: 2,
            fileName: 'cardiology_rx_2pages.pdf',
            fileType: 'PDF',
            mimeType: 'application/pdf',
            fileSize: 412000,
            storageKey: 'documents/cardiology_rx_2pages.pdf',
        });
        assert.strictEqual(rxRes.status, 201, JSON.stringify(rxRes.json));
        assert.strictEqual(rxRes.json.record.category, 'Prescription');
        assert.strictEqual(rxRes.json.record.doctorName, 'Dr. Kavitha Narayanan');
        assert.strictEqual(rxRes.json.record.pageCount, 2);

        // 3. Upload Medical Report with hospital/lab name & report date
        const mrRes = await req('POST', '/api/v1/records', { Authorization: `Bearer ${tokenA}` }, {
            patientId: patientAId,
            recordSource: 'patient_upload',
            title: 'Complete Blood Count (CBC)',
            category: 'Medical Report',
            hospitalOrLabName: 'Apollo Diagnostics',
            recordDate: '2026-11-30',
            captureSource: 'camera_multipage_pdf',
            pageCount: 3,
            fileName: 'cbc_report_3pages.pdf',
            fileType: 'PDF',
            mimeType: 'application/pdf',
            fileSize: 650000,
            storageKey: 'documents/cbc_report_3pages.pdf',
        });
        assert.strictEqual(mrRes.status, 201, JSON.stringify(mrRes.json));
        assert.strictEqual(mrRes.json.record.category, 'Medical Report');
        assert.strictEqual(mrRes.json.record.hospitalOrLabName, 'Apollo Diagnostics');
        assert.strictEqual(mrRes.json.record.pageCount, 3);

        // 4. Reject invalid file type & oversized (> 20MB) uploads
        const badExt = await req('POST', '/api/v1/records', { Authorization: `Bearer ${tokenA}` }, {
            patientId: patientAId,
            recordSource: 'patient_upload',
            title: 'Malicious Script',
            category: 'Health Record',
            fileName: 'payload.exe',
            fileType: 'EXE',
            mimeType: 'application/x-msdownload',
            fileSize: 1024,
            storageKey: 'documents/payload.exe',
        });
        assert.strictEqual(badExt.status, 400);

        const oversized = await req('POST', '/api/v1/records', { Authorization: `Bearer ${tokenA}` }, {
            patientId: patientAId,
            recordSource: 'patient_upload',
            title: 'Huge Scan',
            category: 'Medical Report',
            fileName: 'huge.pdf',
            fileType: 'PDF',
            mimeType: 'application/pdf',
            fileSize: 25 * 1024 * 1024,
            storageKey: 'documents/huge.pdf',
        });
        assert.strictEqual(oversized.status, 400);

        // 5. Patient A retrieves all 3 uploaded documents cleanly
        const fetchARes = await req('GET', `/api/v1/records?patientId=${patientAId}`, { Authorization: `Bearer ${tokenA}` });
        assert.strictEqual(fetchARes.status, 200);
        assert.strictEqual(fetchARes.json.records.length, 3);

        // 6. Unauthorized access prevention: Patient B cannot view, upload to, or edit Patient A's records
        const unauthGet = await req('GET', `/api/v1/records?patientId=${patientAId}`, { Authorization: `Bearer ${tokenB}` });
        assert.strictEqual(unauthGet.status, 403);

        const unauthPost = await req('POST', '/api/v1/records', { Authorization: `Bearer ${tokenB}` }, {
            patientId: patientAId,
            recordSource: 'patient_upload',
            title: 'Forged Record',
            category: 'Health Record',
            fileName: 'forged.jpg',
            fileType: 'JPG',
            mimeType: 'image/jpeg',
            fileSize: 2048,
            storageKey: 'documents/forged.jpg',
        });
        assert.strictEqual(unauthPost.status, 403);

        const unauthEdit = await req('PUT', `/api/v1/records/${hrRes.json.record.id}`, { Authorization: `Bearer ${tokenB}` }, {
            title: 'Tampered Title',
        });
        assert.strictEqual(unauthEdit.status, 403);
    } finally {
        server.close();
        Schemas.User.findById = origUserFindById;
        Schemas.MedicalRecord.create = origRecordCreate;
        Schemas.MedicalRecord.find = origRecordFind;
        Schemas.MedicalRecord.findById = origRecordFindById;
        Schemas.MedicalRecord.findByIdAndUpdate = origRecordUpdate;
        Schemas.MedicalRecord.findByIdAndDelete = origRecordDelete;
        process.env.NODE_ENV = prevEnv;
        process.env.JWT_SECRET = prevJwt;
    }
});
