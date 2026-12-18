const assert = require('assert');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://ojinzcdldwugpnxrnjcq.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-key';

const {
    parsePaginationParams,
    paginateArray,
    stripSensitiveDirectoryFields,
} = require('../src/utils/paginationHelper');
const { formatRecord } = require('../src/controllers/recordController');

(async () => {
    // 1. Pagination parameter parsing & bounds clamping
    const pDefault = parsePaginationParams({});
    assert.strictEqual(pDefault.page, 1);
    assert.strictEqual(pDefault.limit, 50);
    assert.strictEqual(pDefault.offset, 0);

    const pClamped = parsePaginationParams({ page: '3', limit: '9999' });
    assert.strictEqual(pClamped.page, 3);
    assert.strictEqual(pClamped.limit, 100);
    assert.strictEqual(pClamped.offset, 200);
    console.log('✅ 1. parsePaginationParams enforces safe defaults (50) and max cap (100)');

    // 2. paginateArray preserves ordering, slices accurately, and computes hasMore/totalPages
    const rows = Array.from({ length: 65 }, (_, i) => ({ id: `rec-${i + 1}` }));
    const page1 = paginateArray(rows, { page: 1, limit: 25 });
    assert.strictEqual(page1.items.length, 25);
    assert.strictEqual(page1.items[0].id, 'rec-1');
    assert.strictEqual(page1.pagination.total, 65);
    assert.strictEqual(page1.pagination.totalPages, 3);
    assert.strictEqual(page1.pagination.hasMore, true);

    const page3 = paginateArray(rows, { page: 3, limit: 25 });
    assert.strictEqual(page3.items.length, 15);
    assert.strictEqual(page3.items[0].id, 'rec-51');
    assert.strictEqual(page3.pagination.hasMore, false);
    console.log('✅ 2. paginateArray slices multi-page datasets with exact total/totalPages/hasMore');

    // 3. stripSensitiveDirectoryFields removes password, refresh_tokens, and base64 biometric_token
    const rawUserRow = {
        id: 'u-1',
        name: 'Aarav Sharma',
        phone: '9876543210',
        role: 'Patient',
        city: 'Hyderabad',
        pincode: '500081',
        password: '$2b$10$hashedpasswordvalue1234567890abcdef',
        refresh_tokens: Array.from({ length: 20 }, (_, i) => `eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.token_${i}_${'x'.repeat(120)}`),
        biometric_token: `data:image/jpeg;base64,${'A'.repeat(24000)}`,
    };
    const beforeUserBytes = Buffer.byteLength(JSON.stringify(rawUserRow), 'utf8');
    const cleanUser = stripSensitiveDirectoryFields(rawUserRow);
    const afterUserBytes = Buffer.byteLength(JSON.stringify(cleanUser), 'utf8');

    assert.strictEqual(cleanUser.password, undefined);
    assert.strictEqual(cleanUser.refresh_tokens, undefined);
    assert.strictEqual(cleanUser.biometric_token, undefined);
    assert.strictEqual(cleanUser.name, 'Aarav Sharma');
    assert.strictEqual(cleanUser.pincode, '500081');
    const userReductionPct = (((beforeUserBytes - afterUserBytes) / beforeUserBytes) * 100).toFixed(1);
    console.log(`✅ 3. Directory user projection: ${beforeUserBytes} B -> ${afterUserBytes} B (${userReductionPct}% smaller)`);

    // 4. MedicalRecord listView strips inline base64 blobs & audit log while preserving metadata & storage paths
    const inlinePdf = `data:application/pdf;base64,${'B'.repeat(48000)}`;
    const mockRecordRow = {
        id: 'mr-101',
        patient_id: 'pat-1',
        diagnosis: 'Dental X-Ray Report',
        created_at: '2026-12-18T00:00:00Z',
        xray_urls: ['private/records/pat-1/xray_01.png', inlinePdf],
        notes: JSON.stringify({
            title: 'Panoramic X-Ray',
            type: 'xray',
            fileName: 'panoramic.pdf',
            mimeType: 'application/pdf',
            fileSize: 48000,
            storageKey: inlinePdf,
            patientName: 'Aarav Sharma',
            shareAuditLog: Array.from({ length: 30 }, (_, i) => ({ action: 'VIEW', at: `2026-12-01T00:00:${i}Z`, actor: 'doc-1' })),
            sharedWith: [{ doctorId: 'doc-1' }],
        }),
    };

    const fullDetail = formatRecord(mockRecordRow, { listView: false });
    const listItem = formatRecord(mockRecordRow, { listView: true });
    const fullBytes = Buffer.byteLength(JSON.stringify(fullDetail), 'utf8');
    const listBytes = Buffer.byteLength(JSON.stringify(listItem), 'utf8');
    const recReductionPct = (((fullBytes - listBytes) / fullBytes) * 100).toFixed(1);

    assert.strictEqual(listItem.id, 'mr-101');
    assert.strictEqual(listItem.title, 'Panoramic X-Ray');
    assert.strictEqual(listItem.fileName, 'panoramic.pdf');
    assert.strictEqual(listItem.storageKey, '');
    assert.strictEqual(listItem.hasInlineDocument, true);
    assert.strictEqual(listItem.requiresDetailFetch, true);
    assert.deepStrictEqual(listItem.attachments, ['private/records/pat-1/xray_01.png']);
    assert.deepStrictEqual(listItem.shareAuditLog, []);
    assert.strictEqual(fullDetail.storageKey, inlinePdf);
    console.log(`✅ 4. Medical record list metadata projection: ${fullBytes} B -> ${listBytes} B (${recReductionPct}% smaller)`);

    console.log('\n🎉 All 4 Phase B backend projection & pagination tests passed!');
})();
