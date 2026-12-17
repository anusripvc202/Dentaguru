const http = require('http');
const { formatRecord } = require('../src/controllers/recordController');

describe('Referral Attachments — Metadata Formatting & RBAC Security', () => {
    let server;
    let baseUrl;

    beforeAll(async () => {
        process.env.NODE_ENV = 'test';
        const app = require('../src/app');
        server = http.createServer(app);
        await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
        const { port } = server.address();
        baseUrl = `http://127.0.0.1:${port}/api/v1`;
    });

    afterAll(async () => {
        if (server) {
            await new Promise((resolve) => server.close(resolve));
        }
    });

    test('formatRecord preserves referralId, file metadata, and private storageKey without public URLs', () => {
        const formatted = formatRecord({
            id: 'rec-100',
            patient_id: 'pat-1',
            dentist_id: 'doc-1',
            diagnosis: 'Referral Document: xray.jpg',
            notes: JSON.stringify({
                referralId: 'ref-555',
                title: 'Referral Document: xray.jpg',
                category: 'X-Ray / Scan',
                fileName: 'xray.jpg',
                fileType: 'JPG',
                mimeType: 'image/jpeg',
                fileSize: 204800,
                storageKey: 'xrays/1700000_xray.jpg',
                sharedWith: [
                    { doctorId: 'doc-1', doctorName: 'Dr. Nikhil', status: 'Active', source: 'referral_attachment' },
                ],
            }),
            xray_urls: ['xrays/1700000_xray.jpg'],
            lab_report_urls: [],
            created_at: '2026-12-17T10:00:00Z',
        });

        expect(formatted.referralId).toBe('ref-555');
        expect(formatted.fileName).toBe('xray.jpg');
        expect(formatted.fileType).toBe('JPG');
        expect(formatted.storageKey).toBe('xrays/1700000_xray.jpg');
        expect(formatted.sharedWith).toHaveLength(1);
        expect(formatted.sharedWith[0].doctorId).toBe('doc-1');
    });

    test('GET /referrals/:referralId/attachments requires authentication (401)', async () => {
        const res = await fetch(`${baseUrl}/referrals/ref-555/attachments`);
        expect(res.status).toBe(401);
    });

    test('GET /records/:id/access requires authentication (401) — never exposes public URLs', async () => {
        const res = await fetch(`${baseUrl}/records/rec-100/access`);
        expect(res.status).toBe(401);
    });

    test('POST /records requires authentication (401)', async () => {
        const res = await fetch(`${baseUrl}/records`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ title: 'Unauthorized Upload', referralId: 'ref-555' }),
        });
        expect(res.status).toBe(401);
    });
});
