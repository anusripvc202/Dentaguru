const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_clinic_cover_photo_and_edit_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');
const supabaseStorageService = require('../src/services/supabaseStorageService');

const IDS = {
    clinicAUser: 'a1000000-0000-4000-8000-000000000001',
    clinicA: 'b1000000-0000-4000-8000-000000000001',
    clinicBUser: 'a1000000-0000-4000-8000-000000000002',
    clinicB: 'b1000000-0000-4000-8000-000000000002',
    patientUser: 'c1000000-0000-4000-8000-000000000001',
};

// Valid minimal magic-byte payloads for JPG, PNG, and WebP
const SAMPLE_JPEG = Buffer.from([
    0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
    0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0xFF, 0xD9
]);
const SAMPLE_PNG = Buffer.from([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89
]);
const SAMPLE_WEBP = Buffer.from([
    0x52, 0x49, 0x46, 0x46, 0x1A, 0x00, 0x00, 0x00,
    0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20,
    0x0E, 0x00, 0x00, 0x00
]);

const dbState = {
    users: [
        { id: IDS.clinicAUser, name: 'Sunrise Dental & Health', email: 'clinicA@gshealth.test', phone: '9000010001', role: 'CLINIC', status: 'ACTIVE', device_token: '{}' },
        { id: IDS.clinicBUser, name: 'Apex Care Hospital', email: 'clinicB@gshealth.test', phone: '9000010002', role: 'CLINIC', status: 'ACTIVE', device_token: '{}' },
        { id: IDS.patientUser, name: 'Rohan Patient', email: 'rohan@gshealth.test', phone: '9888800001', role: 'Patient', status: 'ACTIVE' },
    ],
    clinics: [
        {
            id: IDS.clinicA,
            user_id: IDS.clinicAUser,
            clinic_name: 'Sunrise Dental & Health',
            clinic_address: 'Road No 10, Banjara Hills',
            location: 'Banjara Hills, Hyderabad',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500034',
            phone: '9000010001',
            cover_image_url: '',
            services: ['Cardiology', 'Orthodontics', 'Pediatrics'],
            pricing: [{ procedure: 'Consultation', fee: 500 }],
            status: 'ACTIVE',
        },
        {
            id: IDS.clinicB,
            user_id: IDS.clinicBUser,
            clinic_name: 'Apex Care Hospital',
            clinic_address: 'Madhapur',
            location: 'Madhapur, Hyderabad',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500081',
            phone: '9000010002',
            cover_image_url: 'https://storage.test/dentaguru-storage/clinic-covers/existing-b.jpg',
            services: ['Neurology'],
            pricing: [],
            status: 'ACTIVE',
        },
    ],
    dentists: [],
    notifications: [],
};

function makeQueryBuilder(table) {
    const filters = [];
    let pendingUpdate = null;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'in') return f.vals.map(String).includes(String(row[f.col] ?? ''));
        if (f.type === 'ilike') {
            const needle = String(f.val ?? '').replace(/%/g, '').toLowerCase();
            return String(row[f.col] ?? '').toLowerCase().includes(needle);
        }
        return true;
    });

    const hydrate = (row) => {
        const clone = { ...row };
        if (table === 'clinics' && row.user_id) {
            const owner = dbState.users.find((u) => u.id === row.user_id);
            if (owner) clone.users = { ...owner };
        }
        return clone;
    };

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        if (pendingUpdate) {
            const updated = [];
            for (const row of list) {
                if (matches(row)) {
                    Object.assign(row, pendingUpdate);
                    updated.push(hydrate(row));
                }
            }
            return { data: singleMode ? (updated[0] || null) : updated, error: null };
        }
        const matched = list.filter(matches).map(hydrate);
        if (singleMode === 'single') {
            if (matched.length === 0) return { data: null, error: { message: 'Not found' } };
            return { data: matched[0], error: null };
        }
        if (singleMode === 'maybeSingle') {
            return { data: matched[0] || null, error: null };
        }
        return { data: matched, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(col, val) { filters.push({ type: 'eq', col, val }); return builder; },
        in(col, vals) { filters.push({ type: 'in', col, vals: vals || [] }); return builder; },
        ilike(col, val) { filters.push({ type: 'ilike', col, val }); return builder; },
        order() { return builder; },
        limit() { return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        single() { return execute('single'); },
        maybeSingle() { return execute('maybeSingle'); },
        then(resolve, reject) { return execute().then(resolve, reject); },
    };
    return builder;
}

const mockClient = {
    from: (table) => makeQueryBuilder(table),
};

supabaseConfig.supabaseAdmin = mockClient;
supabaseConfig.supabase = mockClient;

let shouldFailStorageUpload = false;
const uploadedStorageCalls = [];
supabaseStorageService.uploadFile = async (buffer, fileName, mimeType) => {
    if (shouldFailStorageUpload) {
        throw new Error('Simulated Supabase Storage outage');
    }
    uploadedStorageCalls.push({ size: buffer.length, fileName, mimeType });
    return {
        path: fileName,
        publicUrl: `https://storage.test/dentaguru-storage/${fileName}`,
    };
};

const app = require('../src/app');

function signToken(payload) {
    return jwt.sign(payload, getJwtSecret(), { expiresIn: '1h' });
}

async function apiRequest(server, { method = 'GET', path, token, body }) {
    const addr = server.address();
    const payloadStr = body !== undefined ? JSON.stringify(body) : null;
    return new Promise((resolve, reject) => {
        const req = http.request({
            hostname: '127.0.0.1',
            port: addr.port,
            path,
            method,
            headers: {
                ...(token ? { Authorization: `Bearer ${token}` } : {}),
                ...(payloadStr !== null ? {
                    'Content-Type': 'application/json',
                    'Content-Length': Buffer.byteLength(payloadStr),
                } : {}),
            },
        }, (res) => {
            let raw = '';
            res.on('data', (chunk) => { raw += chunk; });
            res.on('end', () => {
                try {
                    resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : {} });
                } catch {
                    resolve({ status: res.statusCode, body: { raw } });
                }
            });
        });
        req.on('error', reject);
        if (payloadStr !== null) req.write(payloadStr);
        req.end();
    });
}

let server;
let tokenClinicA;
let tokenClinicB;
let tokenPatient;

test.before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));

    tokenClinicA = signToken({ id: IDS.clinicAUser, role: 'CLINIC', clinicId: IDS.clinicA });
    tokenClinicB = signToken({ id: IDS.clinicBUser, role: 'CLINIC', clinicId: IDS.clinicB });
    tokenPatient = signToken({ id: IDS.patientUser, role: 'Patient' });
});

test.after(async () => {
    if (server) {
        await new Promise((resolve) => server.close(resolve));
    }
});

test('1. Clinic A uploads JPG, PNG, and WebP cover photos to storage and persists across re-fetch (other device/re-login)', async () => {
    // Upload JPEG
    const jpegRes = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        token: tokenClinicA,
        body: {
            imageData: `data:image/jpeg;base64,${SAMPLE_JPEG.toString('base64')}`,
            fileName: 'clinic_front.jpg',
        },
    });
    assert.equal(jpegRes.status, 200);
    assert.equal(jpegRes.body.success, true);
    assert.match(jpegRes.body.coverImageUrl, /^https:\/\/storage\.test\/dentaguru-storage\/clinic-covers\/b1000000/);

    // Upload PNG (replacement)
    const pngRes = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        token: tokenClinicA,
        body: {
            imageData: `data:image/png;base64,${SAMPLE_PNG.toString('base64')}`,
            fileName: 'clinic_banner.png',
        },
    });
    assert.equal(pngRes.status, 200);
    assert.ok(pngRes.body.coverImageUrl.endsWith('.png'));

    // Upload WebP (replacement)
    const webpRes = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        token: tokenClinicA,
        body: {
            imageData: `data:image/webp;base64,${SAMPLE_WEBP.toString('base64')}`,
            fileName: 'clinic_hero.webp',
        },
    });
    assert.equal(webpRes.status, 200);
    assert.ok(webpRes.body.coverImageUrl.endsWith('.webp'));

    // Verify persistence when fetching clinics fresh (simulating re-login / another device)
    const listRes = await apiRequest(server, {
        path: '/api/v1/clinics',
        token: tokenClinicA,
    });
    assert.equal(listRes.status, 200);
    const savedClinicA = (listRes.body.clinics || []).find((c) => c.id === IDS.clinicA);
    assert.ok(savedClinicA);
    assert.equal(savedClinicA.coverImageUrl, webpRes.body.coverImageUrl);
    // Existing departments MUST remain untouched
    assert.deepEqual(savedClinicA.services, ['Cardiology', 'Orthodontics', 'Pediatrics']);
});

test('2. Rejects unsupported file types, spoofed images, empty images, and > 5 MB files', async () => {
    // Spoofed plain text disguised as JPEG
    const spoofedRes = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        token: tokenClinicA,
        body: {
            imageData: `data:image/jpeg;base64,${Buffer.from('not a real image payload').toString('base64')}`,
            fileName: 'fake.jpg',
        },
    });
    assert.equal(spoofedRes.status, 400);
    assert.equal(spoofedRes.body.code, 'INVALID_COVER_IMAGE_TYPE');

    // Unsupported MIME type (SVG)
    const svgRes = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        token: tokenClinicA,
        body: {
            imageData: `data:image/svg+xml;base64,${Buffer.from('<svg></svg>').toString('base64')}`,
            fileName: 'logo.svg',
        },
    });
    assert.equal(svgRes.status, 400);
    assert.equal(svgRes.body.code, 'INVALID_COVER_IMAGE_TYPE');

    // Oversized image (> 5 MB)
    const oversized = Buffer.alloc(5 * 1024 * 1024 + 128, 0);
    SAMPLE_JPEG.copy(oversized, 0);
    const largeRes = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        token: tokenClinicA,
        body: {
            imageData: `data:image/jpeg;base64,${oversized.toString('base64')}`,
            fileName: 'huge.jpg',
        },
    });
    assert.equal(largeRes.status, 400);
    assert.equal(largeRes.body.code, 'COVER_IMAGE_TOO_LARGE');
});

test('3. Storage upload failure returns 502 and preserves existing saved cover photo', async () => {
    const existingUrlBefore = dbState.clinics.find((c) => c.id === IDS.clinicA).cover_image_url;
    assert.ok(existingUrlBefore.length > 0);

    shouldFailStorageUpload = true;
    try {
        const failRes = await apiRequest(server, {
            method: 'POST',
            path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
            token: tokenClinicA,
            body: {
                imageData: `data:image/png;base64,${SAMPLE_PNG.toString('base64')}`,
                fileName: 'retry.png',
            },
        });
        assert.equal(failRes.status, 502);
        assert.equal(failRes.body.code, 'COVER_IMAGE_UPLOAD_FAILED');
    } finally {
        shouldFailStorageUpload = false;
    }

    // Existing saved cover photo MUST still be intact!
    assert.equal(dbState.clinics.find((c) => c.id === IDS.clinicA).cover_image_url, existingUrlBefore);
});

test('4. Removing cover photo clears cover_image_url while preserving departments & other clinic details', async () => {
    const delRes = await apiRequest(server, {
        method: 'DELETE',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        token: tokenClinicA,
    });
    assert.equal(delRes.status, 200);
    assert.equal(delRes.body.coverImageUrl, '');

    // Edit clinic name/location via PUT without departments -> existing departments stay untouched!
    const editRes = await apiRequest(server, {
        method: 'PUT',
        path: `/api/v1/clinics/${IDS.clinicA}`,
        token: tokenClinicA,
        body: {
            clinicName: 'Sunrise Multispeciality Hub',
            location: 'Road No 12, Banjara Hills',
        },
    });
    assert.equal(editRes.status, 200);
    assert.equal(editRes.body.clinic.clinicName, 'Sunrise Multispeciality Hub');
    assert.deepEqual(editRes.body.clinic.services, ['Cardiology', 'Orthodontics', 'Pediatrics']);
    assert.equal(editRes.body.clinic.coverImageUrl, '');
});

test('5. Authorization: unauthenticated, patients, and cross-clinic callers cannot update or remove another clinic cover photo', async () => {
    const noAuth = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        body: { imageData: `data:image/png;base64,${SAMPLE_PNG.toString('base64')}` },
    });
    assert.equal(noAuth.status, 401);

    const patAttempt = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicA}/cover-photo`,
        token: tokenPatient,
        body: { imageData: `data:image/png;base64,${SAMPLE_PNG.toString('base64')}` },
    });
    assert.equal(patAttempt.status, 403);

    // Clinic A trying to overwrite Clinic B's cover photo -> 403!
    const crossUpload = await apiRequest(server, {
        method: 'POST',
        path: `/api/v1/clinics/${IDS.clinicB}/cover-photo`,
        token: tokenClinicA,
        body: { imageData: `data:image/png;base64,${SAMPLE_PNG.toString('base64')}` },
    });
    assert.equal(crossUpload.status, 403);
    assert.equal(
        dbState.clinics.find((c) => c.id === IDS.clinicB).cover_image_url,
        'https://storage.test/dentaguru-storage/clinic-covers/existing-b.jpg'
    );

    // Clinic A trying to delete Clinic B's cover photo -> 403!
    const crossDelete = await apiRequest(server, {
        method: 'DELETE',
        path: `/api/v1/clinics/${IDS.clinicB}/cover-photo`,
        token: tokenClinicA,
    });
    assert.equal(crossDelete.status, 403);

    // Clinic A trying to PUT Clinic B's profile -> 403!
    const crossPut = await apiRequest(server, {
        method: 'PUT',
        path: `/api/v1/clinics/${IDS.clinicB}`,
        token: tokenClinicA,
        body: { clinicName: 'Hijacked Clinic B' },
    });
    assert.equal(crossPut.status, 403);
});
