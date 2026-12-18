// =============================================================================
// GS HEALTH — Edge-Native Storage Fallback (Delegates to Supabase Storage)
// Eliminates heavy legacy `aws-sdk` v2 (~50MB) inside Supabase Edge Functions.
// =============================================================================
import supabaseStorageService from '../core/services/supabaseStorageService.js';

export const BUCKET = 'dentaguru-storage';
export const s3 = null;

export async function uploadToS3(fileBuffer, originalName, mimeType, folder = 'uploads') {
    const result = await supabaseStorageService.uploadFile(fileBuffer, originalName, mimeType, folder);
    return {
        key: result.key,
        url: result.url,
    };
}

export async function getSignedUrl(key, expiresIn = 900) {
    return supabaseStorageService.getSignedUrl(key, expiresIn);
}

export async function deleteFromS3(key) {
    return supabaseStorageService.deleteFile(key);
}

export default {
    uploadToS3,
    getSignedUrl,
    deleteFromS3,
    s3,
    BUCKET,
};
