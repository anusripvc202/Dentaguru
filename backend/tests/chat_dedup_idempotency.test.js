const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://example.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-jwt-secret-chat-dedup';
process.env.REFRESH_SECRET = process.env.REFRESH_SECRET || 'test-refresh-secret-chat-dedup';

test('Chat deduplication & clientMessageId idempotency', async (t) => {
    const supabasePath = require.resolve('../src/config/supabase');
    const schemasPath = require.resolve('../src/models/Schemas');
    const saved = new Map([
        [supabasePath, require.cache[supabasePath]],
        [schemasPath, require.cache[schemasPath]],
    ]);

    const DOC_UUID = '22222222-2222-4222-8222-222222222222';
    const PAT_UUID = '11111111-1111-4111-8111-111111111111';
    const insertedRows = [];
    let insertCalls = 0;

    const users = new Map([
        [PAT_UUID, { id: PAT_UUID, name: 'Anu', role: 'Patient', status: 'ACTIVE' }],
        [DOC_UUID, { id: DOC_UUID, name: 'Dr. Sri', role: 'Dentist', status: 'ACTIVE' }],
    ]);

    require.cache[supabasePath] = {
        id: supabasePath,
        filename: supabasePath,
        loaded: true,
        exports: {
            supabaseAdmin: {
                from(table) {
                    if (table === 'users') {
                        return {
                            select() { return this; },
                            eq(col, val) { this._id = val; return this; },
                            limit() { return this; },
                            maybeSingle() { return Promise.resolve({ data: users.get(this._id) || null, error: null }); },
                            single() { return Promise.resolve({ data: users.get(this._id) || null, error: null }); },
                        };
                    }
                    if (table === 'chat_messages') {
                        const state = { filters: {}, limitVal: null };
                        const builder = {
                            select() { return this; },
                            eq(col, val) { state.filters[col] = val; return this; },
                            gte() { return this; },
                            limit(n) { state.limitVal = n; return this; },
                            then(resolve, reject) {
                                const hit = insertedRows.filter((r) =>
                                    (!state.filters.room_id || r.room_id === state.filters.room_id) &&
                                    (!state.filters.message || r.message === state.filters.message) &&
                                    (!state.filters.sender_id || r.sender_id === state.filters.sender_id)
                                );
                                const sliced = state.limitVal ? hit.slice(0, state.limitVal) : hit;
                                return Promise.resolve({ data: sliced, error: null }).then(resolve, reject);
                            },
                            insert(payload) {
                                insertCalls++;
                                const row = {
                                    id: `msg-${insertedRows.length + 1}`,
                                    created_at: new Date().toISOString(),
                                    ...payload,
                                };
                                insertedRows.push(row);
                                return {
                                    select() {
                                        return Promise.resolve({ data: [row], error: null });
                                    },
                                };
                            },
                        };
                        return builder;
                    }
                    return {
                        select() { return this; },
                        eq() { return this; },
                        limit() { return Promise.resolve({ data: [], error: null }); },
                    };
                },
            },
        },
    };

    delete require.cache[schemasPath];
    const { ChatMessage } = require(schemasPath);

    t.after(() => {
        for (const [p, entry] of saved.entries()) {
            if (entry) require.cache[p] = entry;
            else delete require.cache[p];
        }
    });

    await t.test('1. Duplicate send with same clientMessageId inserts EXACTLY ONE row', async () => {
        const caller = { id: PAT_UUID, role: 'Patient', status: 'ACTIVE' };
        const msg1 = await ChatMessage.create(
            {
                room_id: `CHAT_${PAT_UUID}_${DOC_UUID}`,
                sender_id: PAT_UUID,
                receiver_id: DOC_UUID,
                message: 'Hello Doctor',
                type: 'patient',
                clientMessageId: 'cli_test_abc_1',
            },
            { authorizedCaller: caller, authorizedChatRole: 'PATIENT' }
        );
        const msg2 = await ChatMessage.create(
            {
                room_id: `CHAT_${PAT_UUID}_${DOC_UUID}`,
                sender_id: PAT_UUID,
                receiver_id: DOC_UUID,
                message: 'Hello Doctor',
                type: 'patient',
                clientMessageId: 'cli_test_abc_1',
            },
            { authorizedCaller: caller, authorizedChatRole: 'PATIENT' }
        );
        assert.equal(insertCalls, 1, 'Expected exactly 1 DB insert');
        assert.equal(msg1.id, msg2.id);
    });

    await t.test('2. Rapid double-submit without clientMessageId deduplicates within 5s window', async () => {
        const caller = { id: PAT_UUID, role: 'Patient', status: 'ACTIVE' };
        const before = insertCalls;
        const m1 = await ChatMessage.create(
            {
                room_id: `CHAT_${PAT_UUID}_${DOC_UUID}`,
                sender_id: PAT_UUID,
                receiver_id: DOC_UUID,
                message: 'Rapid tap test',
                type: 'patient',
            },
            { authorizedCaller: caller, authorizedChatRole: 'PATIENT' }
        );
        const m2 = await ChatMessage.create(
            {
                room_id: `CHAT_${PAT_UUID}_${DOC_UUID}`,
                sender_id: PAT_UUID,
                receiver_id: DOC_UUID,
                message: 'Rapid tap test',
                type: 'patient',
            },
            { authorizedCaller: caller, authorizedChatRole: 'PATIENT' }
        );
        assert.equal(insertCalls - before, 1, 'Expected exactly 1 DB insert for rapid double submit');
        assert.equal(m1.id, m2.id);
    });

    await t.test('3. Source & Edge Core parity checks (no blind retry on non-column errors)', () => {
        const root = path.resolve(__dirname, '../..');
        const schemasSrc = fs.readFileSync(path.join(root, 'backend/src/models/Schemas.js'), 'utf8');
        const edgeSchemas = fs.readFileSync(path.join(root, 'supabase/functions/_shared/core/models/Schemas.js'), 'utf8');
        const edgeChatCtrl = fs.readFileSync(path.join(root, 'supabase/functions/_shared/core/controllers/chatController.js'), 'utf8');

        assert.ok(schemasSrc.includes('_chatIdempotencyCache'));
        assert.ok(schemasSrc.includes('PGRST204'));
        assert.ok(edgeSchemas.includes('_chatIdempotencyCache'));
        assert.ok(edgeChatCtrl.includes('clientMessageId'));
    });
});
