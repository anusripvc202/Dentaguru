const assert = require('assert');
const {
    resolvePushBadgeCount,
    buildPushNotificationMessage,
} = require('../src/services/notificationService');

async function runTests() {
    let passed = 0;

    // 1. Explicit unreadCount / badge in data payload
    {
        assert.strictEqual(await resolvePushBadgeCount({ unreadCount: 5 }), 5);
        assert.strictEqual(await resolvePushBadgeCount({ badge: '12' }), 12);
        assert.strictEqual(await resolvePushBadgeCount({ unread_count: 0 }), 0);
        passed++;
        console.log('✓ 1. resolvePushBadgeCount honors explicit unreadCount/badge');
    }

    // 2. Resolves unread count dynamically from recipient DB query when omitted
    {
        const queriedArgs = [];
        const count = await resolvePushBadgeCount(
            { recipientId: 'patient-123', recipientRole: 'Patient' },
            async (opts) => {
                queriedArgs.push(opts);
                return 4;
            }
        );
        assert.strictEqual(count, 4);
        assert.deepStrictEqual(queriedArgs[0], { role: 'Patient', userId: 'patient-123' });
        passed++;
        console.log('✓ 2. resolvePushBadgeCount queries recipient unread count dynamically');
    }

    // 3. Defaults safely to 1 when no count or resolver data is available
    {
        assert.strictEqual(await resolvePushBadgeCount({}), 1);
        assert.strictEqual(
            await resolvePushBadgeCount(
                { recipientId: 'doc-1', recipientRole: 'Dentist' },
                async () => {
                    throw new Error('offline');
                }
            ),
            1
        );
        passed++;
        console.log('✓ 3. resolvePushBadgeCount falls back safely to 1 on incoming push');
    }

    // 4. buildPushNotificationMessage sets Android notificationCount, APNs badge, channelId, and data fields
    {
        const msg = buildPushNotificationMessage(
            'fcm-token-xyz',
            'Appointment Confirmed',
            'Your visit is confirmed for 10:00 AM',
            { type: 'appointment', recipientId: 'pat-1', recipientRole: 'Patient' },
            7
        );
        assert.strictEqual(msg.token, 'fcm-token-xyz');
        assert.strictEqual(msg.android.notification.channelId, 'dentaguru_high_importance');
        assert.strictEqual(msg.android.notification.notificationCount, 7);
        assert.strictEqual(msg.apns.payload.aps.badge, 7);
        assert.strictEqual(msg.data.unreadCount, '7');
        assert.strictEqual(msg.data.badge, '7');
        passed++;
        console.log('✓ 4. buildPushNotificationMessage includes Android notificationCount & APNs badge');
    }

    console.log(`\nAll ${passed} backend notification badge payload tests passed!`);
}

runTests().catch((err) => {
    console.error('❌ Test failed:', err);
    process.exit(1);
});
