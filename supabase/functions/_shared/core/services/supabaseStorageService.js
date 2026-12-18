// Auto-ported from backend/src/services/supabaseStorageService.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../config/supabase.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../config/supabase": return __dep_0;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in services/supabaseStorageService`);
  }
}

const { supabase, supabaseAdmin } = require('../config/supabase');

/**
 * Service to handle file operations using Supabase Cloud Storage
 */
class SupabaseStorageService {
    constructor() {
        this.defaultBucket = 'dentaguru-storage';
    }

    /**
     * Upload a buffer or file to Supabase Storage
     * @param {Buffer} fileBuffer - Binary content of the file
     * @param {string} fileName - Destination path/name in bucket
     * @param {string} mimeType - Content type (e.g., 'image/png', 'application/pdf')
     * @param {string} bucket - Bucket name (defaults to 'dentaguru-storage')
     */
    async uploadFile(fileBuffer, fileName, mimeType, bucket = this.defaultBucket) {
        try {
            const { data, error } = await supabaseAdmin.storage
                .from(bucket)
                .upload(fileName, fileBuffer, {
                    contentType: mimeType,
                    cacheControl: '86400',
                    upsert: true
                });

            if (error) throw error;

            // Get public or signed URL
            const publicUrlData = supabase.storage
                .from(bucket)
                .getPublicUrl(fileName);

            return {
                success: true,
                path: data.path,
                publicUrl: publicUrlData.data.publicUrl,
                bucket
            };
        } catch (err) {
            console.error('Supabase Storage Upload Error:', err.message);
            throw err;
        }
    }

    /**
     * Generate a temporary pre-signed URL for private files (e.g., dental X-Rays)
     * @param {string} filePath - Path of file in bucket
     * @param {number} expiresIn - Expiration in seconds (default: 3600 = 1 hour)
     * @param {string} bucket - Bucket name
     */
    async getSignedUrl(filePath, expiresIn = 3600, bucket = this.defaultBucket) {
        try {
            const { data, error } = await supabaseAdmin.storage
                .from(bucket)
                .createSignedUrl(filePath, expiresIn);

            if (error) throw error;

            return {
                success: true,
                signedUrl: data.signedUrl,
                expiresIn
            };
        } catch (err) {
            console.error('Supabase Signed URL Error:', err.message);
            throw err;
        }
    }

    /**
     * Upload a private file (e.g. verification certificates, medical reports) WITHOUT exposing a public URL.
     * Uses conservative private cacheControl ('0' -> max-age=0) separate from public image uploads ('86400').
     * Falls back to defaultBucket under a private prefix if the dedicated private bucket does not exist yet.
     */
    async uploadPrivateFile(fileBuffer, fileName, mimeType, bucket = 'verification-certificates') {
        const targetBucket = bucket || 'verification-certificates';
        try {
            const { data, error } = await supabaseAdmin.storage
                .from(targetBucket)
                .upload(fileName, fileBuffer, {
                    contentType: mimeType,
                    cacheControl: '0',
                    upsert: true
                });

            if (error) {
                // If dedicated private bucket isn't provisioned yet, fall back to defaultBucket with private prefix
                if (targetBucket !== this.defaultBucket) {
                    const fallbackPath = `private-verification/${fileName.replace(/^\/+/, '')}`;
                    const fb = await supabaseAdmin.storage
                        .from(this.defaultBucket)
                        .upload(fallbackPath, fileBuffer, {
                            contentType: mimeType,
                            cacheControl: '0',
                            upsert: true
                        });
                    if (fb.error) throw fb.error;
                    return {
                        success: true,
                        path: fb.data?.path || fallbackPath,
                        bucket: this.defaultBucket
                    };
                }
                throw error;
            }

            return {
                success: true,
                path: data?.path || fileName,
                bucket: targetBucket
            };
        } catch (err) {
            console.error('Supabase Private Storage Upload Error:', err.message);
            throw err;
        }
    }

    /**
     * Download a private file as a Buffer using service-role credentials (never public URL).
     */
    async downloadPrivateFile(filePath, bucket = 'verification-certificates') {
        const targetBucket = bucket || 'verification-certificates';
        try {
            const { data, error } = await supabaseAdmin.storage
                .from(targetBucket)
                .download(filePath);
            if (error) throw error;
            if (Buffer.isBuffer(data)) return data;
            if (data && typeof data.arrayBuffer === 'function') {
                const ab = await data.arrayBuffer();
                return Buffer.from(ab);
            }
            if (data instanceof Uint8Array) return Buffer.from(data);
            throw new Error('Unsupported binary payload returned from storage.');
        } catch (err) {
            console.error('Supabase Private Storage Download Error:', err.message);
            throw err;
        }
    }

    /**
     * Delete a file from Supabase Storage
     * @param {string} filePath - Path of file to delete
     * @param {string} bucket - Bucket name
     */
    async deleteFile(filePath, bucket = this.defaultBucket) {
        try {
            const { data, error } = await supabaseAdmin.storage
                .from(bucket)
                .remove([filePath]);

            if (error) throw error;

            return { success: true, deleted: data };
        } catch (err) {
            console.error('Supabase Storage Delete Error:', err.message);
            throw err;
        }
    }
}

module.exports = new SupabaseStorageService();


registerLazyModule("services/supabaseStorageService", module.exports);
export default module.exports;
