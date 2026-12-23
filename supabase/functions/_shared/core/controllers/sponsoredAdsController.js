// GS HEALTH — Admin-Managed Sponsored Ads Controller (Supabase Edge Functions ESM)
import { registerLazyModule } from '../registry.js';
import __dep_0 from '../config/supabase.js';
import __dep_1 from '../services/supabaseStorageService.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../config/supabase": return __dep_0;
    case "../services/supabaseStorageService": return __dep_1;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/sponsoredAdsController`);
  }
}

const { supabaseAdmin } = require('../config/supabase');
const supabaseStorageService = require('../services/supabaseStorageService');

const ALLOWED_AUDIENCES = new Set(['patient', 'doctor', 'clinic', 'all']);
const MAIN_ADMIN_ROLES = new Set([
    'admin',
    'superadmin',
    'super_admin',
    'primaryadmin',
    'primary_admin',
    'mainadmin',
    'main_admin',
]);
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function isMainAdminCaller(req) {
    const role = String(req?.user?.role || '').trim().toLowerCase();
    return MAIN_ADMIN_ROLES.has(role);
}

function isSafeTargetUrl(raw) {
    const str = String(raw || '').trim();
    if (!str) return true;
    // Allow internal app routes such as `/patient/find-doctors` or `/patient/ai-triage`
    if (str.startsWith('/') && !str.startsWith('//')) {
        return !/\s/.test(str);
    }
    try {
        const parsed = new URL(str);
        return parsed.protocol === 'https:' || parsed.protocol === 'http:';
    } catch (_) {
        return false;
    }
}

function isSafeImageUrl(raw) {
    const str = String(raw || '').trim();
    if (!str) return true;
    try {
        const parsed = new URL(str);
        return parsed.protocol === 'https:' || parsed.protocol === 'http:';
    } catch (_) {
        return false;
    }
}

function normalizeAudience(raw, fallback = 'patient') {
    const clean = String(raw || fallback).trim().toLowerCase();
    return ALLOWED_AUDIENCES.has(clean) ? clean : null;
}

function formatAdRow(row) {
    if (!row || typeof row !== 'object') return null;
    return {
        id: row.id,
        title: String(row.title || '').trim(),
        subtitle: String(row.subtitle || '').trim(),
        description: String(row.description || '').trim(),
        badgeLabel: String(row.badge_label || 'SPONSORED').trim() || 'SPONSORED',
        ctaLabel: String(row.cta_label || 'Open').trim() || 'Open',
        imageUrl: String(row.image_url || '').trim(),
        targetUrl: String(row.target_url || '').trim(),
        targetAudience: String(row.target_audience || 'patient').trim().toLowerCase(),
        displayOrder: Number.isFinite(Number(row.display_order)) ? Number(row.display_order) : 0,
        isActive: row.is_active !== false,
        createdBy: row.created_by || null,
        createdAt: row.created_at || null,
        updatedAt: row.updated_at || null,
        // snake_case aliases for convenience
        badge_label: String(row.badge_label || 'SPONSORED').trim() || 'SPONSORED',
        cta_label: String(row.cta_label || 'Open').trim() || 'Open',
        image_url: String(row.image_url || '').trim(),
        target_url: String(row.target_url || '').trim(),
        target_audience: String(row.target_audience || 'patient').trim().toLowerCase(),
        display_order: Number.isFinite(Number(row.display_order)) ? Number(row.display_order) : 0,
        is_active: row.is_active !== false,
    };
}

function extractStorageKeyIfAdsBucket(imageUrl) {
    const raw = String(imageUrl || '').trim();
    if (!raw) return null;
    const match = raw.match(/\/object\/public\/[^/]+\/(ads\/[^?#]+)/i);
    if (match && match[1]) return decodeURIComponent(match[1]);
    if (raw.startsWith('ads/')) return raw;
    return null;
}

/**
 * GET /ads?audience=patient|doctor|clinic|all
 * Public read endpoint returning active ads for the requested audience.
 */
exports.getActiveAds = async (req, res) => {
    try {
        const rawAudience = String(req.query?.audience || '').trim().toLowerCase();
        if (rawAudience && !ALLOWED_AUDIENCES.has(rawAudience)) {
            return res.status(400).json({ success: false, message: 'Invalid audience filter.' });
        }

        let query = supabaseAdmin
            .from('sponsored_ads')
            .select('*')
            .eq('is_active', true)
            .order('display_order', { ascending: true })
            .order('created_at', { ascending: false });

        if (rawAudience && rawAudience !== 'all') {
            query = query.in('target_audience', [rawAudience, 'all']);
        }

        const { data, error } = await query;
        if (error) {
            const msg = String(error.message || '').toLowerCase();
            if (msg.includes('does not exist') || msg.includes('schema cache')) {
                return res.json({ success: true, ads: [], migrationPending: true });
            }
            console.error('getActiveAds DB error:', error.message);
            return res.status(500).json({ success: false, message: 'Failed to load sponsored ads.' });
        }

        const ads = (data || []).map(formatAdRow).filter(Boolean);
        return res.json({ success: true, ads });
    } catch (err) {
        console.error('getActiveAds error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to load sponsored ads.' });
    }
};

/**
 * GET /admin/ads
 * Main Admin only — lists ALL sponsored ads (active and inactive).
 */
exports.getAdminAds = async (req, res) => {
    if (!isMainAdminCaller(req)) {
        return res.status(403).json({ success: false, message: 'Access Denied: Main Admin required.' });
    }
    try {
        const { data, error } = await supabaseAdmin
            .from('sponsored_ads')
            .select('*')
            .order('display_order', { ascending: true })
            .order('created_at', { ascending: false });

        if (error) {
            const msg = String(error.message || '').toLowerCase();
            if (msg.includes('does not exist') || msg.includes('schema cache')) {
                return res.status(503).json({
                    success: false,
                    code: 'ADS_MIGRATION_PENDING',
                    message: 'sponsored_ads table is not created yet. Run the migration SQL in Supabase first.',
                    ads: [],
                });
            }
            console.error('getAdminAds DB error:', error.message);
            return res.status(500).json({ success: false, message: 'Failed to load sponsored ads.' });
        }

        const ads = (data || []).map(formatAdRow).filter(Boolean);
        return res.json({ success: true, ads });
    } catch (err) {
        console.error('getAdminAds error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to load sponsored ads.' });
    }
};

/**
 * POST /admin/ads
 * Main Admin only — creates a new sponsored ad.
 */
exports.createAdminAd = async (req, res) => {
    if (!isMainAdminCaller(req)) {
        return res.status(403).json({ success: false, message: 'Access Denied: Main Admin required.' });
    }
    try {
        const body = req.body || {};
        const title = String(body.title || '').trim();
        if (!title) {
            return res.status(400).json({ success: false, message: 'Ad title is required.' });
        }
        const subtitle = String(body.subtitle || '').trim();
        const description = String(body.description || '').trim();
        const badgeLabel = String(body.badgeLabel ?? body.badge_label ?? 'SPONSORED').trim() || 'SPONSORED';
        const ctaLabel = String(body.ctaLabel ?? body.cta_label ?? 'Open').trim() || 'Open';
        const imageUrl = String(body.imageUrl ?? body.image_url ?? '').trim();
        const targetUrl = String(body.targetUrl ?? body.target_url ?? '').trim();
        const targetAudience = normalizeAudience(body.targetAudience ?? body.target_audience ?? 'patient');
        if (!targetAudience) {
            return res.status(400).json({
                success: false,
                message: 'Audience must be one of: patient, doctor, clinic, all.',
            });
        }
        if (!isSafeTargetUrl(targetUrl)) {
            return res.status(400).json({
                success: false,
                message: 'Link must be a valid https:// URL or an internal app route (e.g. /patient/find-doctors).',
            });
        }
        if (!isSafeImageUrl(imageUrl)) {
            return res.status(400).json({
                success: false,
                message: 'Image URL must be a valid https:// or http:// URL.',
            });
        }
        const displayOrderRaw = Number(body.displayOrder ?? body.display_order ?? 0);
        const displayOrder = Number.isFinite(displayOrderRaw) ? Math.trunc(displayOrderRaw) : 0;
        const isActive = body.isActive !== undefined ? Boolean(body.isActive)
            : (body.is_active !== undefined ? Boolean(body.is_active) : true);
        const callerId = String(req.user?.id || '').trim();

        const payload = {
            title,
            subtitle,
            description,
            badge_label: badgeLabel,
            cta_label: ctaLabel,
            image_url: imageUrl,
            target_url: targetUrl,
            target_audience: targetAudience,
            display_order: displayOrder,
            is_active: isActive,
            created_by: UUID_RE.test(callerId) ? callerId : null,
            updated_at: new Date().toISOString(),
        };

        const { data, error } = await supabaseAdmin
            .from('sponsored_ads')
            .insert(payload)
            .select()
            .single();

        if (error) {
            console.error('createAdminAd DB error:', error.message);
            return res.status(500).json({ success: false, message: error.message || 'Failed to create sponsored ad.' });
        }

        return res.status(201).json({ success: true, ad: formatAdRow(data) });
    } catch (err) {
        console.error('createAdminAd error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to create sponsored ad.' });
    }
};

/**
 * PUT /admin/ads/:id
 * Main Admin only — updates an existing sponsored ad.
 */
exports.updateAdminAd = async (req, res) => {
    if (!isMainAdminCaller(req)) {
        return res.status(403).json({ success: false, message: 'Access Denied: Main Admin required.' });
    }
    const id = String(req.params?.id || '').trim();
    if (!UUID_RE.test(id)) {
        return res.status(400).json({ success: false, message: 'Invalid ad ID.' });
    }
    try {
        const body = req.body || {};
        const patch = { updated_at: new Date().toISOString() };

        if (body.title !== undefined) {
            const title = String(body.title || '').trim();
            if (!title) return res.status(400).json({ success: false, message: 'Ad title cannot be empty.' });
            patch.title = title;
        }
        if (body.subtitle !== undefined) patch.subtitle = String(body.subtitle || '').trim();
        if (body.description !== undefined) patch.description = String(body.description || '').trim();
        if (body.badgeLabel !== undefined || body.badge_label !== undefined) {
            patch.badge_label = String(body.badgeLabel ?? body.badge_label ?? 'SPONSORED').trim() || 'SPONSORED';
        }
        if (body.ctaLabel !== undefined || body.cta_label !== undefined) {
            patch.cta_label = String(body.ctaLabel ?? body.cta_label ?? 'Open').trim() || 'Open';
        }
        if (body.imageUrl !== undefined || body.image_url !== undefined || body.removeImage === true) {
            const nextImg = body.removeImage === true ? '' : String(body.imageUrl ?? body.image_url ?? '').trim();
            if (!isSafeImageUrl(nextImg)) {
                return res.status(400).json({ success: false, message: 'Image URL must be a valid https:// or http:// URL.' });
            }
            patch.image_url = nextImg;
        }
        if (body.targetUrl !== undefined || body.target_url !== undefined) {
            const nextUrl = String(body.targetUrl ?? body.target_url ?? '').trim();
            if (!isSafeTargetUrl(nextUrl)) {
                return res.status(400).json({
                    success: false,
                    message: 'Link must be a valid https:// URL or an internal app route (e.g. /patient/find-doctors).',
                });
            }
            patch.target_url = nextUrl;
        }
        if (body.targetAudience !== undefined || body.target_audience !== undefined) {
            const aud = normalizeAudience(body.targetAudience ?? body.target_audience);
            if (!aud) {
                return res.status(400).json({
                    success: false,
                    message: 'Audience must be one of: patient, doctor, clinic, all.',
                });
            }
            patch.target_audience = aud;
        }
        if (body.displayOrder !== undefined || body.display_order !== undefined) {
            const ord = Number(body.displayOrder ?? body.display_order);
            if (Number.isFinite(ord)) patch.display_order = Math.trunc(ord);
        }
        if (body.isActive !== undefined || body.is_active !== undefined) {
            patch.is_active = body.isActive !== undefined ? Boolean(body.isActive) : Boolean(body.is_active);
        }

        const { data: existing } = await supabaseAdmin
            .from('sponsored_ads')
            .select('id, image_url')
            .eq('id', id)
            .maybeSingle();

        const { data, error } = await supabaseAdmin
            .from('sponsored_ads')
            .update(patch)
            .eq('id', id)
            .select()
            .single();

        if (error) {
            console.error('updateAdminAd DB error:', error.message);
            return res.status(500).json({ success: false, message: error.message || 'Failed to update sponsored ad.' });
        }

        // Best-effort cleanup of replaced/removed image inside ads/ folder
        if (patch.image_url !== undefined && existing?.image_url && existing.image_url !== patch.image_url) {
            const oldKey = extractStorageKeyIfAdsBucket(existing.image_url);
            if (oldKey && typeof supabaseStorageService.deleteFile === 'function') {
                supabaseStorageService.deleteFile(oldKey).catch(() => {});
            }
        }

        return res.json({ success: true, ad: formatAdRow(data) });
    } catch (err) {
        console.error('updateAdminAd error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to update sponsored ad.' });
    }
};

/**
 * DELETE /admin/ads/:id
 * Main Admin only — deletes a sponsored ad and cleans up its uploaded photo.
 */
exports.deleteAdminAd = async (req, res) => {
    if (!isMainAdminCaller(req)) {
        return res.status(403).json({ success: false, message: 'Access Denied: Main Admin required.' });
    }
    const id = String(req.params?.id || '').trim();
    if (!UUID_RE.test(id)) {
        return res.status(400).json({ success: false, message: 'Invalid ad ID.' });
    }
    try {
        const { data: existing } = await supabaseAdmin
            .from('sponsored_ads')
            .select('id, image_url')
            .eq('id', id)
            .maybeSingle();

        const { error } = await supabaseAdmin
            .from('sponsored_ads')
            .delete()
            .eq('id', id);

        if (error) {
            console.error('deleteAdminAd DB error:', error.message);
            return res.status(500).json({ success: false, message: error.message || 'Failed to delete sponsored ad.' });
        }

        if (existing?.image_url) {
            const oldKey = extractStorageKeyIfAdsBucket(existing.image_url);
            if (oldKey && typeof supabaseStorageService.deleteFile === 'function') {
                supabaseStorageService.deleteFile(oldKey).catch(() => {});
            }
        }

        return res.json({ success: true, deletedId: id });
    } catch (err) {
        console.error('deleteAdminAd error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to delete sponsored ad.' });
    }
};

registerLazyModule('controllers/sponsoredAdsController', module.exports);
export default module.exports;
