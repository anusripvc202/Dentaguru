require('dotenv').config({ path: require('path').resolve(__dirname, '../backend/.env') });

if (process.env.ALLOW_DESTRUCTIVE_DB_WIPE !== 'true') {
    throw new Error('Blocked: set ALLOW_DESTRUCTIVE_DB_WIPE=true explicitly to run this non-production utility.');
}
const supabaseUrl = (process.env.SUPABASE_URL || '').trim();
if (!supabaseUrl || supabaseUrl.includes('fommrwxpqzkcktweosgp')) {
    throw new Error('Invalid or production SUPABASE_URL blocked.');
}
console.log('wipe_db_rpc.js requires explicit non-production environment variables (hardcoded credentials removed).');
