const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://example.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-appt-wa';
process.env.REFRESH_SECRET = process.env.REFRESH_SECRET || 'test-refresh-secret-appt-wa';

// Stub Notification & supabaseAdmin so tests run instantaneously offline without hitting Supabase
const schemasPath = require.resolve('../src/models/Schemas');
const supabasePath = require.resolve('../src/config/supabase');
const auditRows = [];
require.cache[schemasPath] = {
    id: schemasPath,
    filename: schemasPath,
    loaded: true,
    exports: {
        Notification: {
            async create(row) {
                auditRows.push(row);
                return row;
            },
        },
    },
};
require.cache[supabasePath] = {
    id: supabasePath,
    filename: supabasePath,
    loaded: true,
    exports: {
        supabaseAdmin: {
            from() {
                return {
                    select() { return this; },
                    eq() { return this; },
                    order() { return this; },
                    limit() { return Promise.resolve({ data: [], error: null }); },
                };
            },
        },
    },
};

const waService = require('../src/services/whatsappService');

test('Appointment confirmation WhatsApp & soft-delete routing', async (t) => {
    const savedEnv = {
        WHATSAPP_API_TOKEN: process.env.WHATSAPP_API_TOKEN,
        WHATSAPP_PHONE_NUMBER_ID: process.env.WHATSAPP_PHONE_NUMBER_ID,
        TWILIO_ACCOUNT_SID: process.env.TWILIO_ACCOUNT_SID,
        TWILIO_AUTH_TOKEN: process.env.TWILIO_AUTH_TOKEN,
    };

    t.after(() => {
        waService._internal.setProviderTransportForTesting(null);
        waService._internal.clearDispatchCacheForTesting();
        for (const [k, v] of Object.entries(savedEnv)) {
            if (v === undefined) delete process.env[k];
            else process.env[k] = v;
        }
    });

    t.beforeEach(() => {
        waService._internal.setProviderTransportForTesting(null);
        waService._internal.clearDispatchCacheForTesting();
        delete process.env.WHATSAPP_API_TOKEN;
        delete process.env.WHATSAPP_PHONE_NUMBER_ID;
        delete process.env.TWILIO_ACCOUNT_SID;
        delete process.env.TWILIO_AUTH_TOKEN;
    });

    await t.test('1. Message includes patient, doctor, clinic, date, time, and Confirmed status', () => {
        const msg = waService.buildAppointmentConfirmedWhatsAppMessage({
            patientName: 'Anu Rao',
            doctorName: 'Sri',
            clinicName: 'Raghu Hospital',
            appointmentDate: '2026-12-25',
            appointmentTime: '10:30 AM',
            consultationMode: 'In-Person',
        });
        assert.ok(msg.includes('Patient Name: Anu Rao'));
        assert.ok(msg.includes('Doctor Name: Dr. Sri'));
        assert.ok(msg.includes('Clinic Name: Raghu Hospital'));
        assert.ok(msg.includes('Appointment Date: 2026-12-25'));
        assert.ok(msg.includes('Appointment Time: 10:30 AM'));
        assert.ok(msg.includes('Appointment Status: Confirmed'));
    });

    await t.test('2. Reports NotConfigured honestly with missing env var names and never simulates success', async () => {
        const res = await waService.sendAppointmentConfirmedWhatsApp({
            appointmentId: 'appt-unconf-1',
            patientPhone: '9876543210',
            patientName: 'Anu Rao',
            doctorName: 'Dr. Sri',
            clinicName: 'Raghu Hospital',
            appointmentDate: '2026-12-25',
            appointmentTime: '10:30 AM',
        });
        assert.equal(res.success, false);
        assert.equal(res.providerConfigured, false);
        assert.equal(res.deliveryConfirmed, false);
        assert.ok(['NotConfigured', 'ProviderNotConfigured', 'TestingModeBlocked'].includes(res.whatsappStatus), `Unexpected status: ${res.whatsappStatus}`);
        assert.ok(Array.isArray(res.missingEnvVars) && res.missingEnvVars.includes('WHATSAPP_API_TOKEN'));
        assert.ok(res.waMeUrl.startsWith('https://wa.me/919876543210'));
    });

    await t.test('3. Sends once via provider and deduplicates repeated accepts for the same appointmentId', async () => {
        process.env.WHATSAPP_API_TOKEN = 'mock-meta-token';
        process.env.WHATSAPP_PHONE_NUMBER_ID = 'mock-phone-id';
        let transportCalls = 0;
        waService._internal.setProviderTransportForTesting(async () => {
            transportCalls++;
            return {
                success: true,
                statusCode: 200,
                provider: 'meta_cloud_api',
                messageId: 'wamid.test123',
                whatsappStatus: 'Sent',
            };
        });

        const first = await waService.sendAppointmentConfirmedWhatsApp({
            appointmentId: 'appt-dedup-1',
            patientPhone: '9876543210',
            patientName: 'Anu Rao',
            doctorName: 'Dr. Sri',
            clinicName: 'Raghu Hospital',
            appointmentDate: '2026-12-25',
            appointmentTime: '10:30 AM',
        });
        assert.equal(first.success, true);
        assert.equal(first.whatsappStatus, 'Sent');
        assert.equal(first.deliveryConfirmed, false, 'Must not fake Delivered before webhook');
        assert.equal(transportCalls, 1);

        const second = await waService.sendAppointmentConfirmedWhatsApp({
            appointmentId: 'appt-dedup-1',
            patientPhone: '9876543210',
            patientName: 'Anu Rao',
            doctorName: 'Dr. Sri',
            clinicName: 'Raghu Hospital',
            appointmentDate: '2026-12-25',
            appointmentTime: '10:30 AM',
        });
        assert.equal(second.duplicateSkipped, true);
        assert.equal(second.whatsappStatus, 'AlreadySent');
        assert.equal(transportCalls, 1, 'Duplicate accept must NOT re-send WhatsApp');
    });

    await t.test('4. Invalid phone number returns InvalidPhone without calling provider', async () => {
        process.env.WHATSAPP_API_TOKEN = 'mock-meta-token';
        process.env.WHATSAPP_PHONE_NUMBER_ID = 'mock-phone-id';
        let transportCalls = 0;
        waService._internal.setProviderTransportForTesting(async () => {
            transportCalls++;
            return { statusCode: 200, body: '{}' };
        });

        const res = await waService.sendAppointmentConfirmedWhatsApp({
            appointmentId: 'appt-bad-phone',
            patientPhone: '123',
            patientName: 'Anu Rao',
            doctorName: 'Dr. Sri',
            appointmentDate: '2026-12-25',
            appointmentTime: '10:30 AM',
        });
        assert.equal(res.success, false);
        assert.equal(res.whatsappStatus, 'InvalidPhone');
        assert.equal(transportCalls, 0);
    });

    await t.test('5. Soft-delete route (DELETE /appointments/:id -> cancelAppointment) & Edge Core sync', () => {
        const root = path.resolve(__dirname, '../..');
        const expressRoutes = fs.readFileSync(path.join(root, 'backend/src/routes/api.js'), 'utf8');
        const edgeRoutes = fs.readFileSync(path.join(root, 'supabase/functions/_shared/routes/index.js'), 'utf8');
        const edgeApptCtrl = fs.readFileSync(path.join(root, 'supabase/functions/_shared/core/controllers/appointmentController.js'), 'utf8');
        const edgeWaSvc = fs.readFileSync(path.join(root, 'supabase/functions/_shared/core/services/whatsappService.js'), 'utf8');

        assert.ok(expressRoutes.includes("router.delete('/appointments/:id', authenticateJWT, appointments.cancelAppointment)"));
        assert.ok(edgeRoutes.includes("router.delete('/appointments/:id', authenticateJWT, appointments.cancelAppointment)"));
        assert.ok(edgeApptCtrl.includes('sendAppointmentConfirmedWhatsApp'));
        assert.ok(edgeWaSvc.includes('sendAppointmentConfirmedWhatsApp'));
    });
});
