const http = require('http');
const path = require('path');
require('dotenv').config({ path: path.resolve(__dirname, '../.env') });
const jwt = require('jsonwebtoken');

describe('Clinic Registration Mandatory Fields (Clinic Name, City, Pincode)', () => {
    let server;
    let baseUrl;
    let clinicToken;

    beforeAll(async () => {
        process.env.NODE_ENV = 'test';
        const app = require('../src/app');
        server = http.createServer(app);
        await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
        const { port } = server.address();
        baseUrl = `http://127.0.0.1:${port}/api/v1`;
        const { getJwtSecret } = require('../src/config/secrets');
        clinicToken = jwt.sign({ id: 'test-clinic-user-1', role: 'Clinic' }, getJwtSecret(), { expiresIn: '1h' });
    });

    afterAll(async () => {
        if (server) {
            await new Promise((resolve) => server.close(resolve));
        }
    });

    test('POST /clinics rejects empty/whitespace Clinic Name with exact message', async () => {
        const res = await fetch(`${baseUrl}/clinics`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${clinicToken}`,
            },
            body: JSON.stringify({
                clinicName: '   ',
                city: 'Warangal',
                pincode: '506001',
            }),
        });
        expect(res.status).toBe(400);
        const body = await res.json();
        expect(body.message).toBe('Clinic name is required.');
    });

    test('POST /clinics rejects empty/whitespace City with exact message', async () => {
        const res = await fetch(`${baseUrl}/clinics`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${clinicToken}`,
            },
            body: JSON.stringify({
                clinicName: 'Test Smile Clinic',
                city: '   ',
                pincode: '506001',
            }),
        });
        expect(res.status).toBe(400);
        const body = await res.json();
        expect(body.message).toBe('City is required.');
    });

    test('POST /clinics rejects empty Pincode with exact message', async () => {
        const res = await fetch(`${baseUrl}/clinics`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${clinicToken}`,
            },
            body: JSON.stringify({
                clinicName: 'Test Smile Clinic',
                city: 'Warangal',
                pincode: '',
            }),
        });
        expect(res.status).toBe(400);
        const body = await res.json();
        expect(body.message).toBe('Pincode is required.');
    });

    test('POST /clinics rejects non-6-digit and non-numeric Pincodes', async () => {
        for (const badPin of ['5060', '50600A', '1234567']) {
            const res = await fetch(`${baseUrl}/clinics`, {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    Authorization: `Bearer ${clinicToken}`,
                },
                body: JSON.stringify({
                    clinicName: 'Test Smile Clinic',
                    city: 'Warangal',
                    pincode: badPin,
                }),
            });
            expect(res.status).toBe(400);
            const body = await res.json();
            expect(body.message).toBe('Please enter a valid 6-digit pincode.');
        }
    });
});
