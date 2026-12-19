// =============================================================================
// GS HEALTH — Web Request/Response <-> Express-Compatible Router Bridge
// Enables every existing Express controller & middleware chain to run natively
// inside Supabase Edge Functions (`Deno.serve`) with zero Express overhead.
// =============================================================================
import crypto from 'node:crypto';
import { Buffer } from 'node:buffer';
import { process, runInBackground } from './env.js';
import { buildCorsHeaders } from './cors.js';
import logger from './core/utils/logger.js';
const { shouldLogHttpRequest } = logger;

function compileRoutePattern(pattern) {
    const clean = pattern === '/' ? '/' : String(pattern || '/').replace(/\/+$/, '');
    const paramNames = [];
    const escaped = clean
        .split('/')
        .map((seg) => {
            if (seg.startsWith(':')) {
                paramNames.push(seg.slice(1));
                return '([^/]+)';
            }
            return seg.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
        })
        .join('/');
    return {
        regex: new RegExp(`^${escaped}/?$`),
        paramNames,
    };
}

function flattenHandlers(handlers) {
    const out = [];
    for (const h of handlers) {
        if (Array.isArray(h)) {
            out.push(...flattenHandlers(h));
        } else if (typeof h === 'function') {
            out.push(h);
        }
    }
    return out;
}

export function createEdgeRouter() {
    const middlewares = [];
    const routes = [];

    const addRoute = (method, pattern, ...handlers) => {
        const { regex, paramNames } = compileRoutePattern(pattern);
        routes.push({
            method: method.toUpperCase(),
            pattern,
            regex,
            paramNames,
            handlers: flattenHandlers(handlers),
        });
    };

    const router = {
        use: (...handlers) => {
            middlewares.push(...flattenHandlers(handlers));
        },
        get: (p, ...h) => addRoute('GET', p, ...h),
        post: (p, ...h) => addRoute('POST', p, ...h),
        put: (p, ...h) => addRoute('PUT', p, ...h),
        patch: (p, ...h) => addRoute('PATCH', p, ...h),
        delete: (p, ...h) => addRoute('DELETE', p, ...h),
        all: (p, ...h) => addRoute('ALL', p, ...h),
        _middlewares: middlewares,
        _routes: routes,
    };
    return router;
}

function normalizeCandidatePaths(rawPathname, functionName) {
    let p = String(rawPathname || '/').replace(/\/{2,}/g, '/');
    // Strip Supabase gateway prefix if present (e.g., /functions/v1/auth/login -> /auth/login)
    p = p.replace(/^\/functions\/v1(?=\/|$)/i, '') || '/';
    // Strip legacy /api/v1 prefix if present
    p = p.replace(/^\/api\/v1(?=\/|$)/i, '') || '/';

    // Prefer function-prefix-stripped path FIRST so routes like
    // `/functions/v1/clinics/admin/dentists` resolve to `/admin/dentists`
    // instead of matching `/clinics/:clinicId/dentists` with clinicId="admin".
    const candidates = [];
    if (functionName) {
        const prefix = `/${functionName}`;
        if (p === prefix || p === `${prefix}/`) {
            candidates.push('/');
        } else if (p.startsWith(`${prefix}/`)) {
            candidates.push(p.slice(prefix.length) || '/');
        }
    }
    candidates.push(p);
    return [...new Set(candidates)];
}

async function parseRequestBody(webReq) {
    const method = (webReq.method || 'GET').toUpperCase();
    if (method === 'GET' || method === 'HEAD' || method === 'OPTIONS') {
        return { body: {}, rawBody: Buffer.alloc(0), multipartFiles: {} };
    }

    const contentType = (webReq.headers.get('content-type') || '').toLowerCase();
    if (contentType.includes('multipart/form-data')) {
        const formData = await webReq.formData();
        const body = {};
        const multipartFiles = {};
        for (const [key, value] of formData.entries()) {
            if (typeof value === 'object' && value !== null && typeof value.arrayBuffer === 'function') {
                const ab = await value.arrayBuffer();
                const buffer = Buffer.from(ab);
                multipartFiles[key] = {
                    fieldname: key,
                    originalname: value.name || 'upload.bin',
                    mimetype: value.type || 'application/octet-stream',
                    size: buffer.length,
                    buffer,
                };
            } else {
                body[key] = String(value);
            }
        }
        return { body, rawBody: Buffer.alloc(0), multipartFiles };
    }

    const rawText = await webReq.text();
    const rawBody = Buffer.from(rawText, 'utf8');
    if (!rawText || !rawText.trim()) {
        return { body: {}, rawBody, multipartFiles: {} };
    }

    if (contentType.includes('application/x-www-form-urlencoded')) {
        const params = new URLSearchParams(rawText);
        const body = {};
        for (const [k, v] of params.entries()) {
            body[k] = v;
        }
        return { body, rawBody, multipartFiles: {} };
    }

    if (contentType.includes('application/json') || rawText.trim().startsWith('{') || rawText.trim().startsWith('[')) {
        try {
            return { body: JSON.parse(rawText), rawBody, multipartFiles: {} };
        } catch (err) {
            const parseErr = new SyntaxError('Malformed JSON request body.');
            parseErr.status = 400;
            parseErr.type = 'entity.parse.failed';
            throw parseErr;
        }
    }

    return { body: { raw: rawText }, rawBody, multipartFiles: {} };
}

function buildErrorPayload(err, reqId) {
    if (err && (err.type === 'entity.too.large' || err.status === 413 || (err.name === 'MulterError' && err.code === 'LIMIT_FILE_SIZE'))) {
        return {
            status: 413,
            body: {
                success: false,
                code: 'PAYLOAD_TOO_LARGE',
                message: 'Uploaded file or payload is too large. Please keep files within the size limit.',
            },
        };
    }
    if (err && err.name === 'MulterError') {
        return {
            status: 400,
            body: {
                success: false,
                code: 'INVALID_UPLOAD',
                message: 'Invalid file upload request.',
            },
        };
    }
    if (err && (err.type === 'entity.parse.failed' || (err instanceof SyntaxError && err.status === 400))) {
        return {
            status: 400,
            body: {
                success: false,
                code: 'INVALID_JSON',
                message: 'Malformed JSON request body.',
            },
        };
    }
    if (err && typeof err.statusCode === 'number' && err.statusCode >= 400 && err.statusCode < 500) {
        return {
            status: err.statusCode,
            body: {
                success: false,
                message: err.message || 'Bad request.',
            },
        };
    }
    console.error(`[EDGE ERROR] [${reqId || 'no-id'}]`, err?.stack || err);
    return {
        status: 500,
        body: {
            success: false,
            message: 'Internal server error occurred.',
        },
    };
}

export function createEdgeHandler({ name = 'api', router }) {
    return async function handleEdgeRequest(webReq) {
        const startedAt = Date.now();
        const corsHeaders = buildCorsHeaders(webReq, process.env);
        const reqIdHeader = webReq.headers.get('x-request-id');
        const reqId = reqIdHeader
            ? String(reqIdHeader).replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 64)
            : (typeof crypto.randomUUID === 'function' ? crypto.randomUUID() : `req_${Date.now()}`);

        if ((webReq.method || '').toUpperCase() === 'OPTIONS') {
            return new Response(null, {
                status: 204,
                headers: {
                    ...corsHeaders,
                    'X-Request-Id': reqId,
                },
            });
        }

        const url = new URL(webReq.url);
        const method = (webReq.method || 'GET').toUpperCase();
        const candidatePaths = normalizeCandidatePaths(url.pathname, name);

        let matchedRoute = null;
        let matchedParams = {};
        let matchedPath = candidatePaths[0];

        for (const cand of candidatePaths) {
            for (const route of router._routes) {
                if (route.method !== method && route.method !== 'ALL') continue;
                const m = cand.match(route.regex);
                if (m) {
                    matchedRoute = route;
                    matchedPath = cand;
                    matchedParams = {};
                    route.paramNames.forEach((paramName, idx) => {
                        matchedParams[paramName] = decodeURIComponent(m[idx + 1] || '');
                    });
                    break;
                }
            }
            if (matchedRoute) break;
        }

        if (!matchedRoute) {
            return new Response(
                JSON.stringify({ success: false, message: 'Resource endpoint not found.' }),
                {
                    status: 404,
                    headers: {
                        ...corsHeaders,
                        'Content-Type': 'application/json; charset=utf-8',
                        'X-Request-Id': reqId,
                    },
                },
            );
        }

        let parsedBody;
        try {
            parsedBody = await parseRequestBody(webReq);
        } catch (err) {
            const { status, body } = buildErrorPayload(err, reqId);
            return new Response(JSON.stringify(body), {
                status,
                headers: {
                    ...corsHeaders,
                    'Content-Type': 'application/json; charset=utf-8',
                    'X-Request-Id': reqId,
                },
            });
        }

        const reqHeaders = {};
        for (const [k, v] of webReq.headers.entries()) {
            reqHeaders[k.toLowerCase()] = v;
        }

        const queryObj = {};
        for (const [k, v] of url.searchParams.entries()) {
            if (queryObj[k] !== undefined) {
                queryObj[k] = Array.isArray(queryObj[k]) ? [...queryObj[k], v] : [queryObj[k], v];
            } else {
                queryObj[k] = v;
            }
        }

        const forwardedFor = reqHeaders['cf-connecting-ip'] || reqHeaders['x-forwarded-for'] || '';
        const clientIp = String(forwardedFor).split(',')[0].trim() || 'edge';

        const req = {
            id: reqId,
            method,
            url: `${matchedPath}${url.search}`,
            originalUrl: `${matchedPath}${url.search}`,
            baseUrl: '/api/v1',
            path: matchedPath,
            params: matchedParams,
            query: queryObj,
            headers: reqHeaders,
            body: parsedBody.body,
            rawBody: parsedBody.rawBody,
            _multipartFiles: parsedBody.multipartFiles,
            ip: clientIp,
            protocol: url.protocol.replace(':', ''),
            app: { locals: {} },
            get(headerName) {
                return reqHeaders[String(headerName || '').toLowerCase()];
            },
            header(headerName) {
                return reqHeaders[String(headerName || '').toLowerCase()];
            },
            is(type) {
                const ct = reqHeaders['content-type'] || '';
                return ct.toLowerCase().includes(String(type || '').toLowerCase()) ? type : false;
            },
        };

        const resHeaders = new Headers({
            ...corsHeaders,
            'X-Request-Id': reqId,
        });
        const finishListeners = [];
        let responseResolved = false;
        let finalResponse = null;

        const finalize = (bodyInit, defaultContentType) => {
            if (responseResolved) return res;
            responseResolved = true;
            res.headersSent = true;
            if (defaultContentType && !resHeaders.has('Content-Type')) {
                resHeaders.set('Content-Type', defaultContentType);
            }
            finalResponse = new Response(bodyInit, {
                status: res.statusCode,
                headers: resHeaders,
            });
            for (const fn of finishListeners) {
                try {
                    runInBackground(Promise.resolve().then(() => fn()));
                } catch (_) { }
            }
            if (process.env.NODE_ENV !== 'test') {
                const durationMs = Date.now() - startedAt;
                if (shouldLogHttpRequest({ method, path: matchedPath, statusCode: res.statusCode })) {
                    const line = `[EDGE:${name}] [${reqId}] ${method} ${matchedPath} -> ${res.statusCode} (${durationMs}ms)`;
                    if (res.statusCode >= 500) console.error(line);
                    else if (res.statusCode >= 400) console.warn(line);
                    else console.log(line);
                }
            }
            return res;
        };

        const res = {
            statusCode: 200,
            headersSent: false,
            locals: {},
            status(code) {
                this.statusCode = Number(code) || 200;
                return this;
            },
            setHeader(k, v) {
                if (Array.isArray(v)) {
                    resHeaders.delete(k);
                    v.forEach((item) => resHeaders.append(k, String(item)));
                } else if (v !== undefined && v !== null) {
                    resHeaders.set(k, String(v));
                }
                return this;
            },
            set(k, v) {
                if (typeof k === 'object' && k !== null) {
                    for (const [hk, hv] of Object.entries(k)) this.setHeader(hk, hv);
                    return this;
                }
                return this.setHeader(k, v);
            },
            header(k, v) {
                return this.set(k, v);
            },
            getHeader(k) {
                return resHeaders.get(k);
            },
            removeHeader(k) {
                resHeaders.delete(k);
                return this;
            },
            type(ct) {
                resHeaders.set('Content-Type', ct);
                return this;
            },
            json(payload) {
                resHeaders.set('Content-Type', 'application/json; charset=utf-8');
                return finalize(JSON.stringify(payload), 'application/json; charset=utf-8');
            },
            send(payload) {
                if (payload === undefined || payload === null) {
                    return finalize(null);
                }
                if (Buffer.isBuffer(payload) || payload instanceof Uint8Array) {
                    return finalize(payload, 'application/octet-stream');
                }
                if (typeof payload === 'object') {
                    return this.json(payload);
                }
                return finalize(String(payload), 'text/plain; charset=utf-8');
            },
            end(payload) {
                return this.send(payload ?? null);
            },
            redirect(statusOrUrl, maybeUrl) {
                const status = typeof statusOrUrl === 'number' ? statusOrUrl : 302;
                const target = typeof statusOrUrl === 'number' ? maybeUrl : statusOrUrl;
                this.statusCode = status;
                resHeaders.set('Location', String(target || '/'));
                return finalize(null);
            },
            on(event, fn) {
                if ((event === 'finish' || event === 'close') && typeof fn === 'function') {
                    finishListeners.push(fn);
                }
                return this;
            },
        };

        const chain = [...router._middlewares, ...matchedRoute.handlers];
        let index = 0;

        try {
            const runNext = async (err) => {
                if (err) throw err;
                if (responseResolved || index >= chain.length) return;
                const fn = chain[index++];
                let nextCalled = false;
                let nextErr = null;
                let nextPromise = null;

                const next = (e) => {
                    if (nextCalled) return;
                    nextCalled = true;
                    nextErr = e || null;
                    if (!e && !responseResolved) {
                        nextPromise = runNext();
                    }
                };

                const maybePromise = fn(req, res, next);
                if (maybePromise && typeof maybePromise.then === 'function') {
                    await maybePromise;
                }
                if (nextErr) throw nextErr;
                if (nextPromise) await nextPromise;
            };

            await runNext();

            if (!responseResolved) {
                return new Response(
                    JSON.stringify({ success: false, message: 'No response returned by handler.' }),
                    {
                        status: 500,
                        headers: {
                            ...corsHeaders,
                            'Content-Type': 'application/json; charset=utf-8',
                            'X-Request-Id': reqId,
                        },
                    },
                );
            }
            return finalResponse;
        } catch (err) {
            if (responseResolved && finalResponse) return finalResponse;
            const { status, body } = buildErrorPayload(err, reqId);
            res.statusCode = status;
            res.json(body);
            return finalResponse;
        }
    };
}
