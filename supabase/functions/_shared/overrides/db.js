// =============================================================================
// GS HEALTH — Edge-Native DB Health Shim
// =============================================================================
import { supabaseAdmin } from './supabase.js';

let isConnectedFlag = true;

export const isConnected = () => isConnectedFlag;
export const isPostgresConnected = () => isConnectedFlag;

export async function connectDB() {
    try {
        const { error } = await supabaseAdmin
            .from('users')
            .select('id', { count: 'exact', head: true });
        isConnectedFlag = !error;
        return isConnectedFlag;
    } catch (_) {
        isConnectedFlag = false;
        return false;
    }
}

export const connectPostgresDB = connectDB;

export default {
    connectDB,
    connectPostgresDB,
    isConnected,
    isPostgresConnected,
};
