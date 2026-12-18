require('dotenv').config({ path: require('path').resolve(__dirname, '../backend/.env') });
const { createClient } = require('@supabase/supabase-js');

if (process.env.ALLOW_DESTRUCTIVE_DB_WIPE !== 'true') {
    throw new Error('Blocked: set ALLOW_DESTRUCTIVE_DB_WIPE=true explicitly to run this non-production utility.');
}
const supabaseUrl = (process.env.SUPABASE_URL || '').trim();
const supabaseKey = (process.env.SUPABASE_SERVICE_ROLE_KEY || '').trim();
if (!supabaseUrl || !supabaseKey || supabaseUrl.includes('fommrwxpqzkcktweosgp')) {
    throw new Error('Invalid or production SUPABASE_URL blocked.');
}

const supabase = createClient(supabaseUrl, supabaseKey);
console.log('Configured non-production Supabase client for wipe_db.js');
module.exports = { supabase };
