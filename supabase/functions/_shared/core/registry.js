// =============================================================================
// GS HEALTH — Static ESM Module Registry for Lazy / Circular Require Resolution
// =============================================================================
const _registry = new Map();

export function registerLazyModule(key, exportsObj) {
    _registry.set(key, exportsObj);
    return exportsObj;
}

export function getLazyModule(key) {
    if (!_registry.has(key)) {
        throw new Error(`[EdgeRegistry] Lazy module not loaded: "${key}"`);
    }
    return _registry.get(key);
}

export function listRegisteredModules() {
    return [..._registry.keys()];
}
