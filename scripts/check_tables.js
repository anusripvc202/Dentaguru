require('dotenv').config({ path: require('path').resolve(__dirname, '../backend/.env') });
const { createClient } = require('@supabase/supabase-js');

const supabaseUrl = (process.env.SUPABASE_URL || '').trim();
const supabaseKey = (process.env.SUPABASE_SERVICE_ROLE_KEY || '').trim();
if (!supabaseUrl || !supabaseKey) {
    throw new Error('Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY in environment.');
}

const supabase = createClient(supabaseUrl, supabaseKey);

async function checkTables() {
    const tables = [
        'users',
        'clinics',
        'dentists',
        'appointments',
        'medical_records',
        'chat_messages',
        'notifications',
        'dentist_suggestions',
        'patient_problem_requests',
    ];
    for (const t of tables) {
        const { count, error } = await supabase.from(t).select('*', { count: 'exact', head: true });
        console.log(t, error ? `ERROR: ${error.message}` : `count=${count}`);
    }
}

checkTables();
