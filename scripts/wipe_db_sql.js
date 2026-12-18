require('dotenv').config({ path: require('path').resolve(__dirname, '../backend/.env') });

if (process.env.ALLOW_DESTRUCTIVE_DB_WIPE !== 'true') {
    throw new Error('Blocked: set ALLOW_DESTRUCTIVE_DB_WIPE=true explicitly to run this non-production utility.');
}
const dbUrl = (process.env.DATABASE_URL || '').trim();
if (!dbUrl || dbUrl.includes('fommrwxpqzkcktweosgp')) {
    throw new Error('Invalid or production DATABASE_URL blocked.');
}
console.log('wipe_db_sql.js requires explicit non-production DATABASE_URL (hardcoded credentials removed).');
