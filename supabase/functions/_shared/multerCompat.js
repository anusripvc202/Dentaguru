// =============================================================================
// GS HEALTH — Zero-Dependency Multipart Upload Adapter (replaces `multer`)
// Uses Web Standard FormData parsed in `edgeHttp.js` and populates `req.file`.
// =============================================================================

export class MulterError extends Error {
    constructor(code, field) {
        super(code === 'LIMIT_FILE_SIZE' ? 'File too large' : `Multipart error: ${code}`);
        this.name = 'MulterError';
        this.code = code;
        this.field = field;
        this.status = code === 'LIMIT_FILE_SIZE' ? 413 : 400;
    }
}

export function memoryStorage() {
    return { _type: 'memory' };
}

export default function multer(options = {}) {
    const maxFileSize = Number(options?.limits?.fileSize) || 20 * 1024 * 1024;
    const fileFilter = typeof options?.fileFilter === 'function' ? options.fileFilter : null;

    return {
        single(fieldName) {
            return async (req, res, next) => {
                try {
                    const filesMap = req._multipartFiles || {};
                    const picked = filesMap[fieldName] || Object.values(filesMap)[0] || null;
                    if (!picked) {
                        req.file = undefined;
                        return next();
                    }
                    if (picked.size > maxFileSize) {
                        return next(new MulterError('LIMIT_FILE_SIZE', fieldName));
                    }
                    if (fileFilter) {
                        let accepted = true;
                        let filterErr = null;
                        await new Promise((resolve) => {
                            fileFilter(req, picked, (err, ok) => {
                                filterErr = err || null;
                                accepted = Boolean(ok);
                                resolve();
                            });
                        });
                        if (filterErr) return next(filterErr);
                        if (!accepted) {
                            req.file = undefined;
                            return next();
                        }
                    }
                    req.file = picked;
                    return next();
                } catch (err) {
                    return next(err);
                }
            };
        },
        any() {
            return (req, _res, next) => {
                const filesMap = req._multipartFiles || {};
                req.files = Object.values(filesMap);
                return next();
            };
        },
    };
}

multer.memoryStorage = memoryStorage;
multer.MulterError = MulterError;
