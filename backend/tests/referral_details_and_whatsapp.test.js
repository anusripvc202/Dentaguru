const assert = require('assert');
const whatsappService = require('../src/services/whatsappService');
const referralController = require('../src/controllers/referralController');

async function runTests() {
    let passed = 0;

    try {
        // 1. Exact GS Health WhatsApp message format (Anu -> Nandu -> Dr. Sri @ CARE Hospitals Visakhapatnam)
        whatsappService._internal.clearDispatchCacheForTesting();
        const dispatches = [];
        whatsappService._internal.setProviderTransportForTesting(async (req) => {
            dispatches.push(req);
            return {
                success: true,
                provider: 'meta_cloud_api',
                whatsappStatus: 'Sent',
                messageId: 'wamid.HBgMOTE4NjE4MDM3MTg3_01',
            };
        });

        const waRes = await whatsappService.sendNewReferralWhatsApp({
            referralDbId: 'ref-db-001',
            referralId: 'REF-20261202-4B7C2B',
            referredPatientName: 'Nandu',
            referredPatientMobile: '8618037187',
            referrerName: 'Anu',
            doctorName: 'Dr. Sri',
            doctorSpecialty: 'Neurology',
            clinicName: 'CARE Hospitals Visakhapatnam',
            clinicAddress: '10-50-11/5, Waltair Main Rd, Ram Nagar',
            doctorCity: 'Visakhapatnam',
            doctorDistrict: 'Visakhapatnam',
            doctorState: 'Andhra Pradesh',
            doctorPincode: '530002',
            clinicContactNumber: '+91 8916165656',
            clinicLatitude: 17.718619,
            clinicLongitude: 83.310821,
            clinicPlaceId: 'ChIJ_vtz_care_07',
            referralReason: 'Specialist consultation requested.',
        });

        assert.strictEqual(dispatches.length, 1);
        assert.strictEqual(dispatches[0].to, '918618037187', 'Nandu (referred patient) MUST be the recipient');
        assert.notStrictEqual(dispatches[0].to, '919063663180', 'Anu (referrer) MUST NOT be the recipient');
        assert.strictEqual(waRes.success, true);
        assert.strictEqual(waRes.whatsappStatus, 'Sent', 'API acceptance must report Sent, NOT Delivered');
        assert.strictEqual(waRes.deliveryConfirmed, false);
        assert.strictEqual(waRes.messageId, 'wamid.HBgMOTE4NjE4MDM3MTg3_01');
        assert.strictEqual(waRes.recipient, '+918618037187');

        const msg = dispatches[0].message;
        assert.ok(msg.startsWith('Hello Nandu,\n\nYou have been referred through GS Health.'));
        assert.ok(msg.includes('Referral ID: REF-20261202-4B7C2B'));
        assert.ok(msg.includes('Referred By: Anu'));
        assert.ok(msg.includes('Specialist Doctor: Dr. Sri'));
        assert.ok(msg.includes('Speciality: Neurology'));
        assert.ok(msg.includes('Clinic / Hospital: CARE Hospitals Visakhapatnam'));
        assert.ok(msg.includes('Clinic Address: 10-50-11/5, Waltair Main Rd, Ram Nagar, Visakhapatnam, Andhra Pradesh, 530002'));
        assert.ok(msg.includes('Contact Number: +91 8916165656'));
        assert.ok(msg.includes('Referral Reason: Specialist consultation requested.'));
        assert.ok(msg.includes('Clinic Location: https://www.google.com/maps/search/?api=1&'));
        assert.ok(msg.includes('query_place_id=ChIJ_vtz_care_07'));
        assert.ok(msg.endsWith('Thank you,\nGS Health Team'));
        passed++;

        // 2. Deduplication prevents duplicate notifications for same referral + recipient
        const dupRes = await whatsappService.sendNewReferralWhatsApp({
            referralDbId: 'ref-db-001',
            referralId: 'REF-20261202-4B7C2B',
            referredPatientName: 'Nandu',
            referredPatientMobile: '8618037187',
            referrerName: 'Anu',
            doctorName: 'Dr. Sri',
            doctorSpecialty: 'Neurology',
            clinicName: 'CARE Hospitals Visakhapatnam',
            clinicAddress: '10-50-11/5, Waltair Main Rd, Ram Nagar',
        });
        assert.strictEqual(dupRes.deduplicated, true);
        assert.strictEqual(dispatches.length, 1, 'Duplicate call must NOT fire second external WhatsApp send');
        passed++;

        // 3. Truthful Delivery Confirmation via Meta Webhook transitions Sent -> Delivered ONLY on confirmation
        const webhookRes = {
            statusCode: 200,
            body: null,
            status(c) { this.statusCode = c; return this; },
            json(b) { this.body = b; return this; },
        };
        await referralController.handleWhatsAppWebhook({
            body: {
                entry: [{
                    changes: [{
                        value: {
                            statuses: [{
                                id: 'wamid.HBgMOTE4NjE4MDM3MTg3_01',
                                status: 'delivered',
                            }],
                        },
                    }],
                }],
            },
        }, webhookRes);
        assert.strictEqual(webhookRes.statusCode, 200);
        const updatedLog = await whatsappService.getLatestWhatsAppDeliveryLog('ref-db-001');
        assert.strictEqual(updatedLog.whatsappStatus, 'Delivered');
        assert.strictEqual(updatedLog.deliveryConfirmed, true);
        passed++;

        // 4. Failed WhatsApp delivery retries transient failure cleanly and returns Failed without throwing
        whatsappService._internal.clearDispatchCacheForTesting();
        let failAttempts = 0;
        whatsappService._internal.setProviderTransportForTesting(async () => {
            failAttempts++;
            return { success: false, retryable: true, error: 'Provider 503 temporarily unavailable' };
        });
        const failedRes = await whatsappService.sendNewReferralWhatsApp({
            referralDbId: 'ref-db-002',
            referralId: 'REF-20261202-FAIL01',
            referredPatientName: 'Nandu',
            referredPatientMobile: '8618037187',
            referrerName: 'Anu',
            doctorName: 'Dr. Sri',
            doctorSpecialty: 'Neurology',
            clinicName: 'Clinic Without Address',
            clinicAddress: '',
        });
        assert.strictEqual(failedRes.success, false);
        assert.strictEqual(failedRes.whatsappStatus, 'Failed');
        assert.strictEqual(failedRes.deliveryConfirmed, false);
        assert.strictEqual(failAttempts, 3, 'Should perform 1 initial + 2 retries on transient errors');
        assert.ok(failedRes.messagePreview.includes('Clinic Address: Clinic Address Not Available'), 'Missing address must show Clinic Address Not Available');
        assert.ok(!failedRes.messagePreview.includes('Hyderabad'), 'Must NEVER fabricate Hyderabad fallback address');
        assert.ok(!failedRes.messagePreview.includes('Clinic Location:'), 'Must omit Clinic Location link when coords unavailable');
        passed++;

        // 5. Privacy check: sensitive medical record/prescription/lab text is sanitized from WhatsApp message
        const safeReason = whatsappService.sanitizePublicReferralReason(
            'Patient HIV biopsy lab report attached at https://private.example.com/report.pdf'
        );
        assert.strictEqual(safeReason, 'Specialist consultation requested.');
        assert.ok(!safeReason.includes('HIV') && !safeReason.includes('https://'));
        passed++;

        // 6. Consent opt-out skips external WhatsApp send cleanly
        whatsappService._internal.clearDispatchCacheForTesting();
        let calledWhenOptedOut = false;
        whatsappService._internal.setProviderTransportForTesting(async () => {
            calledWhenOptedOut = true;
            return { success: true, messageId: 'should-not-happen' };
        });
        const optOutRes = await whatsappService.sendNewReferralWhatsApp({
            referralDbId: 'ref-db-003',
            referralId: 'REF-20261202-OPT01',
            referredPatientName: 'Nandu',
            referredPatientMobile: '8618037187',
            referrerName: 'Anu',
            doctorName: 'Dr. Sri',
            doctorSpecialty: 'Neurology',
            consentGranted: false,
        });
        assert.strictEqual(calledWhenOptedOut, false);
        assert.strictEqual(optOutRes.whatsappStatus, 'ConsentNotGranted');
        passed++;

        console.log(`✅ All ${passed}/${passed} Referral Details & WhatsApp backend tests passed!`);
    } finally {
        whatsappService._internal.setProviderTransportForTesting(null);
        whatsappService._internal.clearDispatchCacheForTesting();
    }
}

runTests().catch((err) => {
    console.error('❌ Referral Details & WhatsApp backend test failed:', err);
    process.exit(1);
});
