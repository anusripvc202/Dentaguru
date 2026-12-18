// =============================================================================
// GS HEALTH — Zero-Dependency HS256 JWT Compatibility Layer (node:crypto)
// Drop-in replacement for `jsonwebtoken` in Supabase Edge Functions (Deno).
// =============================================================================
import crypto from 'node:crypto';
import { Buffer } from 'node:buffer';

export class JsonWebTokenError extends Error {
    constructor(message) {
        super(message);
        this.name = 'JsonWebTokenError';
    }
}

export class TokenExpiredError extends JsonWebTokenError {
    constructor(message, expiredAt) {
        super(message);
        this.name = 'TokenExpiredError';
        this.expiredAt = expiredAt;
    }
}

function base64UrlEncode(input) {
    const buf = Buffer.isBuffer(input) ? input : Buffer.from(String(input), 'utf8');
    return buf.toString('base64').replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
}

function base64UrlDecodeToString(str) {
    const normalized = String(str || '').replace(/-/g, '+').replace(/_/g, '/');
    const pad = normalized.length % 4 === 0 ? '' : '='.repeat(4 - (normalized.length % 4));
    return Buffer.from(normalized + pad, 'base64').toString('utf8');
}

function parseExpiresInSeconds(expiresIn) {
    if (typeof expiresIn === 'number' && Number.isFinite(expiresIn)) {
        return Math.floor(expiresIn);
    }
    if (typeof expiresIn !== 'string') return null;
    const raw = expiresIn.trim();
    if (/^\d+$/.test(raw)) return Number.parseInt(raw, 10);
    const match = raw.match(/^(\d+(?:\.\d+)?)\s*(ms|s|m|h|d|w|y)$/i);
    if (!match) return null;
    const num = Number.parseFloat(match[1]);
    const unit = match[2].toLowerCase();
    const mult = {
        ms: 0.001,
        s: 1,
        m: 60,
        h: 3600,
        d: 86400,
        w: 604800,
        y: 31557600,
    }[unit] || 1;
    return Math.floor(num * mult);
}

function hmacSign(signingInput, secret, alg = 'HS256') {
    const hashAlg = alg === 'HS512' ? 'sha512' : alg === 'HS384' ? 'sha384' : 'sha256';
    const key = Buffer.isBuffer(secret) || secret instanceof Uint8Array
        ? secret
        : Buffer.from(String(secret), 'utf8');
    return base64UrlEncode(crypto.createHmac(hashAlg, key).update(signingInput).digest());
}

export function sign(payload, secret, options = {}) {
    if (!secret) throw new JsonWebTokenError('secretOrPrivateKey must have a value');
    const alg = options.algorithm || 'HS256';
    if (!['HS256', 'HS384', 'HS512'].includes(alg)) {
        throw new JsonWebTokenError(`Unsupported JWT algorithm: ${alg}`);
    }

    const header = { alg, typ: 'JWT', ...(options.header || {}) };
    const nowSec = Math.floor(Date.now() / 1000);
    const body = typeof payload === 'object' && payload !== null ? { ...payload } : { data: payload };

    if (!options.noTimestamp && body.iat === undefined) {
        body.iat = nowSec;
    }
    if (options.expiresIn !== undefined && body.exp === undefined) {
        const ttl = parseExpiresInSeconds(options.expiresIn);
        if (ttl !== null) body.exp = nowSec + ttl;
    }
    if (options.jwtid !== undefined && body.jti === undefined) {
        body.jti = String(options.jwtid);
    }
    if (options.audience !== undefined && body.aud === undefined) {
        body.aud = options.audience;
    }
    if (options.issuer !== undefined && body.iss === undefined) {
        body.iss = options.issuer;
    }
    if (options.subject !== undefined && body.sub === undefined) {
        body.sub = String(options.subject);
    }

    const encodedHeader = base64UrlEncode(JSON.stringify(header));
    const encodedPayload = base64UrlEncode(JSON.stringify(body));
    const signingInput = `${encodedHeader}.${encodedPayload}`;
    const signature = hmacSign(signingInput, secret, alg);
    return `${signingInput}.${signature}`;
}

export function decode(token, options = {}) {
    if (!token || typeof token !== 'string') return null;
    const parts = token.split('.');
    if (parts.length !== 3) return null;
    try {
        const header = JSON.parse(base64UrlDecodeToString(parts[0]));
        const payload = JSON.parse(base64UrlDecodeToString(parts[1]));
        if (options && options.complete) {
            return { header, payload, signature: parts[2] };
        }
        return payload;
    } catch (_) {
        return null;
    }
}

export function verify(token, secret, options = {}) {
    if (!token || typeof token !== 'string') {
        throw new JsonWebTokenError('jwt must be provided');
    }
    if (!secret) {
        throw new JsonWebTokenError('secret or public key must be provided');
    }
    const parts = token.split('.');
    if (parts.length !== 3) {
        throw new JsonWebTokenError('jwt malformed');
    }

    let header;
    let payload;
    try {
        header = JSON.parse(base64UrlDecodeToString(parts[0]));
        payload = JSON.parse(base64UrlDecodeToString(parts[1]));
    } catch (_) {
        throw new JsonWebTokenError('invalid token');
    }

    const alg = String(header?.alg || '');
    const allowedAlgs = Array.isArray(options.algorithms) && options.algorithms.length > 0
        ? options.algorithms
        : ['HS256', 'HS384', 'HS512'];
    if (!allowedAlgs.includes(alg)) {
        throw new JsonWebTokenError('invalid algorithm');
    }

    const expectedSig = hmacSign(`${parts[0]}.${parts[1]}`, secret, alg);
    const actualBuf = Buffer.from(parts[2], 'utf8');
    const expectedBuf = Buffer.from(expectedSig, 'utf8');
    if (actualBuf.length !== expectedBuf.length || !crypto.timingSafeEqual(actualBuf, expectedBuf)) {
        throw new JsonWebTokenError('invalid signature');
    }

    const nowSec = Math.floor(Date.now() / 1000);
    const clockTolerance = Number(options.clockTolerance) || 0;

    if (!options.ignoreExpiration && typeof payload.exp === 'number') {
        if (nowSec >= payload.exp + clockTolerance) {
            throw new TokenExpiredError('jwt expired', new Date(payload.exp * 1000));
        }
    }
    if (!options.ignoreNotBefore && typeof payload.nbf === 'number') {
        if (nowSec + clockTolerance < payload.nbf) {
            throw new JsonWebTokenError('jwt not active');
        }
    }
    if (options.issuer && payload.iss !== options.issuer) {
        throw new JsonWebTokenError('jwt issuer invalid');
    }
    if (options.audience) {
        const auds = Array.isArray(options.audience) ? options.audience : [options.audience];
        const tokenAuds = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
        if (!tokenAuds.some((a) => auds.includes(a))) {
            throw new JsonWebTokenError('jwt audience invalid');
        }
    }

    return payload;
}

export default {
    sign,
    verify,
    decode,
    JsonWebTokenError,
    TokenExpiredError,
};
