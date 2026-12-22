// =============================================================================
// GS HEALTH — Edge-Native Storage Fallback (Delegates to Supabase Storage)
// Eliminates heavy legacy `aws-sdk` v2 (~50MB) inside Supabase Edge Functions.
// =============================================================================
import supabaseStorageService from '../core/services/supabaseStorageService.js';

export const BUCKET = 'dentaguru-storage';
export const PHI_BUCKET = 'medical-records-phi';
export const s3 = null;

const PRIVATE_PHI_PREFIXES = ['xrays/', 'documents/'];

function isPrivatePhiPath(keyPath) {
    const clean = String(keyPath || '').trim().toLowerCase().replace(/^\/+/, '');
    return PRIVATE_PHI_PREFIXES.some((prefix) => clean.startsWith(prefix));
}

export async function uploadToS3(fileBuffer, originalName, mimeType, folder = 'uploads') {
    const cleanFolder = String(folder || 'uploads').trim().replace(/^\/+|\/+$/g, '');
    const cleanName = String(originalName || 'file').trim().replace(/^\/+/, '');
    const objectPath = cleanFolder ? `${cleanFolder}/${cleanName}` : cleanName;
    const isPhi = isPrivatePhiPath(objectPath);

    if (isPhi) {
        const result = await supabaseStorageService.uploadPrivateFile(fileBuffer, objectPath, mimeType, PHI_BUCKET);
        return {
            key: result.path,
            url: null,
            bucket: result.bucket || PHI_BUCKET,
        };
    }

    const result = await supabaseStorageService.uploadFile(fileBuffer, objectPath, mimeType, BUCKET);
    return {
        key: result.path,
        url: result.publicUrl || null,
        bucket: result.bucket || BUCKET,
    };
}

export async function getSignedUrl(key, expiresIn = 900) {
    const primaryBucket = isPrivatePhiPath(key) ? PHI_BUCKET : BUCKET;
    const res = await supabaseStorageService.getSignedUrlWithFallback(key, expiresIn, primaryBucket, BUCKET);
    return res?.signedUrl || null;
}

export async function deleteFromS3(key) {
    const primaryBucket = isPrivatePhiPath(key) ? PHI_BUCKET : BUCKET;
    return supabaseStorageService.deleteFileWithFallback(key, primaryBucket, BUCKET);
}

export default {
    uploadToS3,
    getSignedUrl,
    deleteFromS3,
    s3,
    BUCKET,
    PHI_BUCKET,
};
