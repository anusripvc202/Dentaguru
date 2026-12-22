const https = require('https');
const { URL } = require('url');

/**
 * India-Wide Clinic Location Search & Geocoding Controller
 *
 * Uses Google Places Autocomplete, Google Place Details, and Google Geocoding APIs
 * restricted strictly to India (`components=country:in`) with ZERO city/state bias
 * (never restricted to Hyderabad or Telangana).
 *
 * API keys are read ONLY from server environment variables (`GOOGLE_PLACES_API_KEY`
 * or `GOOGLE_MAPS_API_KEY`) and are never exposed to clients.
 *
 * When a Google Maps API key is not configured in local/staging environments (or if
 * Google returns a billing/quota denial), falls back cleanly to India-restricted
 * OpenStreetMap Nominatim (`countrycodes=in`) so India-wide location search keeps
 * working seamlessly across all Indian states, UTs, cities, towns, villages & pincodes.
 */

const GOOGLE_AUTOCOMPLETE_ENDPOINT = 'https://maps.googleapis.com/maps/api/place/autocomplete/json';
const GOOGLE_PLACE_DETAILS_ENDPOINT = 'https://maps.googleapis.com/maps/api/place/details/json';
const GOOGLE_GEOCODE_ENDPOINT = 'https://maps.googleapis.com/maps/api/geocode/json';
const NOMINATIM_SEARCH_ENDPOINT = 'https://nominatim.openstreetmap.org/search';
const NOMINATIM_LOOKUP_ENDPOINT = 'https://nominatim.openstreetmap.org/lookup';
const NOMINATIM_REVERSE_ENDPOINT = 'https://nominatim.openstreetmap.org/reverse';
const PHOTON_SEARCH_ENDPOINT = 'https://photon.komoot.io/api';
const PHOTON_REVERSE_ENDPOINT = 'https://photon.komoot.io/reverse';

// Lightweight per-IP rate limiter for public location proxy (60 req/min per IP; bypassed in unit tests)
const LOCATION_RATE_LIMIT_WINDOW_MS = 60_000;
const LOCATION_RATE_LIMIT_MAX = 60;
const _locationRateBuckets = new Map();

function enforceLocationRateLimit(req, res) {
    if (String(process.env.NODE_ENV || '').trim().toLowerCase() === 'test') return true;
    const rawIp = String(req.headers?.['x-forwarded-for'] || req.ip || 'unknown').split(',')[0].trim();
    const now = Date.now();
    let bucket = _locationRateBuckets.get(rawIp);
    if (!bucket || now >= bucket.resetAt) {
        bucket = { count: 0, resetAt: now + LOCATION_RATE_LIMIT_WINDOW_MS };
        _locationRateBuckets.set(rawIp, bucket);
        if (_locationRateBuckets.size > 5000) {
            for (const [k, v] of _locationRateBuckets.entries()) {
                if (now >= v.resetAt) _locationRateBuckets.delete(k);
            }
        }
    }
    bucket.count += 1;
    if (bucket.count > LOCATION_RATE_LIMIT_MAX) {
        res.status(429).json({
            success: false,
            countryRestriction: 'IN',
            message: 'Too many location requests. Please wait a moment before searching again.',
            predictions: [],
        });
        return false;
    }
    return true;
}

function parsePhotonFeature(feature) {
    if (!feature || typeof feature !== 'object') return null;
    const props = feature.properties || {};
    const coords = Array.isArray(feature.geometry?.coordinates) ? feature.geometry.coordinates : [];
    const lng = Number(coords[0]);
    const lat = Number(coords[1]);
    if (!isWithinIndiaBounds(lat, lng)) return null;
    const cc = String(props.countrycode || '').trim().toUpperCase();
    if (cc && cc !== 'IN') return null;

    const city = String(props.city || props.town || props.village || props.locality || '').trim();
    const district = String(props.county || props.district || props.state_district || city || '').trim();
    const state = String(props.state || '').trim();
    const pincode = normalizePincode(props.postcode || '');
    const country = String(props.country || 'India').trim() || 'India';
    const street = [props.housenumber, props.street].filter(Boolean).join(' ').trim();
    const primaryName = String(props.name || street || city || district || state || 'India Location').trim();
    const secondaryParts = [street && street !== primaryName ? street : '', city && city !== primaryName ? city : '', district && district !== city && district !== primaryName ? district : '', state, pincode]
        .map((v) => String(v || '').trim())
        .filter(Boolean);
    const formattedAddress = [primaryName, ...secondaryParts, country].filter(Boolean).join(', ');
    const osmPrefix = String(props.osm_type || 'N').trim().charAt(0).toUpperCase() || 'N';
    const osmId = props.osm_id !== undefined && props.osm_id !== null ? String(props.osm_id).trim() : '';
    const placeId = osmId ? `osm:${osmPrefix}${osmId}` : `photon:${lat.toFixed(5)},${lng.toFixed(5)}`;

    return {
        placeId,
        name: primaryName,
        description: formattedAddress,
        mainText: primaryName,
        secondaryText: secondaryParts.join(', ') || country,
        formattedAddress,
        city,
        district,
        state,
        pincode,
        country,
        latitude: Number(lat.toFixed(6)),
        longitude: Number(lng.toFixed(6)),
        source: 'photon_india',
    };
}

// India geographic bounding box (approximate, including islands & UTs)
const INDIA_BOUNDS = {
    minLat: 6.5,
    maxLat: 37.5,
    minLng: 68.0,
    maxLng: 97.6,
};

let customHttpGetJson = null;

function setHttpGetJsonForTesting(fn) {
    customHttpGetJson = typeof fn === 'function' ? fn : null;
}

function getGoogleMapsApiKey() {
    return String(
        process.env.GOOGLE_PLACES_API_KEY ||
        process.env.GOOGLE_MAPS_API_KEY ||
        ''
    ).trim();
}

function httpGetJson(urlString, headers = {}, timeoutMs = 12000) {
    if (customHttpGetJson) {
        return customHttpGetJson(urlString, headers, timeoutMs);
    }
    return new Promise((resolve, reject) => {
        let parsed;
        try {
            parsed = new URL(urlString);
        } catch (err) {
            return reject(err);
        }
        const req = https.get(
            {
                hostname: parsed.hostname,
                port: parsed.port || 443,
                path: `${parsed.pathname}${parsed.search}`,
                headers: {
                    Accept: 'application/json',
                    'User-Agent': 'GSHealthBackend/1.0 (in.gshealth.app)',
                    ...headers,
                },
                timeout: timeoutMs,
            },
            (res) => {
                let raw = '';
                res.setEncoding('utf8');
                res.on('data', (chunk) => {
                    raw += chunk;
                });
                res.on('end', () => {
                    if (res.statusCode < 200 || res.statusCode >= 300) {
                        return reject(new Error(`HTTP ${res.statusCode} from ${parsed.hostname}`));
                    }
                    try {
                        resolve(JSON.parse(raw));
                    } catch (parseErr) {
                        reject(parseErr);
                    }
                });
            }
        );
        req.on('timeout', () => {
            req.destroy(new Error(`Request timeout (${timeoutMs}ms) to ${parsed.hostname}`));
        });
        req.on('error', reject);
    });
}

function normalizePincode(raw) {
    const digits = String(raw || '').replace(/[^0-9]/g, '');
    return digits.length === 6 ? digits : '';
}

function isWithinIndiaBounds(lat, lng) {
    return (
        Number.isFinite(lat) &&
        Number.isFinite(lng) &&
        lat >= INDIA_BOUNDS.minLat &&
        lat <= INDIA_BOUNDS.maxLat &&
        lng >= INDIA_BOUNDS.minLng &&
        lng <= INDIA_BOUNDS.maxLng
    );
}

/**
 * Builds the Google Places Autocomplete URL with strict India country restriction (`IN`)
 * and NO city/state/Hyderabad bias.
 */
function buildGoogleAutocompleteUrl({ input, apiKey, sessionToken }) {
    const url = new URL(GOOGLE_AUTOCOMPLETE_ENDPOINT);
    url.searchParams.set('input', String(input || '').trim());
    url.searchParams.set('components', 'country:in');
    url.searchParams.set('language', 'en');
    if (sessionToken && String(sessionToken).trim()) {
        url.searchParams.set('sessiontoken', String(sessionToken).trim());
    }
    url.searchParams.set('key', apiKey);
    return url.toString();
}

/**
 * Builds the Google Place Details URL requesting complete address, geometry,
 * address_components, name, and place_id.
 */
function buildGooglePlaceDetailsUrl({ placeId, apiKey, sessionToken }) {
    const url = new URL(GOOGLE_PLACE_DETAILS_ENDPOINT);
    url.searchParams.set('place_id', String(placeId || '').trim());
    url.searchParams.set('fields', 'place_id,name,formatted_address,geometry,address_components');
    url.searchParams.set('language', 'en');
    if (sessionToken && String(sessionToken).trim()) {
        url.searchParams.set('sessiontoken', String(sessionToken).trim());
    }
    url.searchParams.set('key', apiKey);
    return url.toString();
}

/**
 * Parses Google Maps `address_components` into structured Indian clinic address fields.
 */
function parseGoogleAddressComponents(components = [], fallback = {}) {
    const list = Array.isArray(components) ? components : [];
    const pick = (...types) => {
        for (const t of types) {
            const match = list.find((c) => Array.isArray(c?.types) && c.types.includes(t));
            if (match && String(match.long_name || '').trim()) {
                return String(match.long_name).trim();
            }
        }
        return '';
    };
    const pickShort = (...types) => {
        for (const t of types) {
            const match = list.find((c) => Array.isArray(c?.types) && c.types.includes(t));
            if (match && String(match.short_name || '').trim()) {
                return String(match.short_name).trim();
            }
        }
        return '';
    };

    const city =
        pick('locality', 'postal_town', 'administrative_area_level_3', 'sublocality_level_1', 'sublocality') ||
        String(fallback.city || '').trim();
    const district =
        pick('administrative_area_level_2', 'administrative_area_level_3') ||
        city ||
        String(fallback.district || '').trim();
    const state =
        pick('administrative_area_level_1') ||
        String(fallback.state || '').trim();
    const pincode = normalizePincode(pick('postal_code') || fallback.pincode || '');
    const country = pick('country') || String(fallback.country || 'India').trim() || 'India';
    const countryCode = pickShort('country').toUpperCase() || 'IN';

    return {
        city,
        district,
        state,
        pincode,
        country,
        countryCode,
    };
}

/**
 * Normalizes a Nominatim India result into our unified structured place format.
 */
function parseNominatimPlace(item) {
    if (!item || typeof item !== 'object') return null;
    const lat = Number(item.lat);
    const lng = Number(item.lon ?? item.lng);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;

    const addr = item.address && typeof item.address === 'object' ? item.address : {};
    const countryCode = String(addr.country_code || '').trim().toUpperCase();
    if (countryCode && countryCode !== 'IN') return null;

    const displayName = String(item.display_name || item.name || '').trim();
    const primaryName =
        String(item.name || '').trim() ||
        (displayName ? displayName.split(',')[0].trim() : 'Selected Clinic Location');

    const city = String(
        addr.city ||
        addr.town ||
        addr.village ||
        addr.municipality ||
        addr.hamlet ||
        addr.suburb ||
        addr.city_district ||
        ''
    ).trim();

    const rawDistrict = String(
        addr.state_district ||
        addr.county ||
        addr.district ||
        city ||
        ''
    ).trim();
    const district = rawDistrict.replace(/\s+district$/i, '').trim() || rawDistrict;
    const state = String(addr.state || addr.region || '').trim();
    const pincode = normalizePincode(addr.postcode || '');
    const country = String(addr.country || 'India').trim() || 'India';

    const osmTypePrefix = String(item.osm_type || 'node').trim().charAt(0).toUpperCase() || 'N';
    const osmId = item.osm_id !== undefined && item.osm_id !== null ? String(item.osm_id).trim() : '';
    const placeId = osmId ? `osm:${osmTypePrefix}${osmId}` : `osm:${item.place_id || `${lat.toFixed(5)},${lng.toFixed(5)}`}`;

    const secondaryParts = [city, district !== city ? district : '', state, pincode]
        .map((v) => String(v || '').trim())
        .filter(Boolean);

    return {
        placeId,
        name: primaryName,
        description: displayName || [primaryName, ...secondaryParts, country].filter(Boolean).join(', '),
        mainText: primaryName,
        secondaryText: secondaryParts.join(', ') || country,
        formattedAddress: displayName || [primaryName, ...secondaryParts, country].filter(Boolean).join(', '),
        city,
        district,
        state,
        pincode,
        country,
        latitude: Number(lat.toFixed(6)),
        longitude: Number(lng.toFixed(6)),
        source: 'nominatim_india',
    };
}

/**
 * GET /api/v1/locations/autocomplete?input=<query>&sessionToken=<token>
 * Returns India-wide location predictions without auto-selecting any result.
 */
exports.autocompleteLocations = async (req, res) => {
    if (!enforceLocationRateLimit(req, res)) return;
    const input = String(req.query.input || req.query.q || req.query.query || '').trim();
    const sessionToken = String(req.query.sessionToken || req.query.sessiontoken || '').trim();

    if (input.length < 2) {
        return res.json({
            success: true,
            countryRestriction: 'IN',
            provider: getGoogleMapsApiKey() ? 'google_places' : 'nominatim_india',
            predictions: [],
        });
    }

    const apiKey = getGoogleMapsApiKey();
    if (apiKey) {
        try {
            const url = buildGoogleAutocompleteUrl({ input, apiKey, sessionToken });
            const data = await httpGetJson(url);
            const status = String(data?.status || '').toUpperCase();
            if (status === 'OK' || status === 'ZERO_RESULTS') {
                const rawPredictions = Array.isArray(data?.predictions) ? data.predictions : [];
                const predictions = rawPredictions.map((p) => ({
                    placeId: String(p.place_id || '').trim(),
                    description: String(p.description || '').trim(),
                    mainText: String(p.structured_formatting?.main_text || p.description || '').trim(),
                    secondaryText: String(p.structured_formatting?.secondary_text || '').trim(),
                    types: Array.isArray(p.types) ? p.types : [],
                    source: 'google_places',
                })).filter((p) => p.placeId && p.description);

                return res.json({
                    success: true,
                    countryRestriction: 'IN',
                    provider: 'google_places',
                    predictions,
                });
            }
            console.warn(`⚠️ Google Places Autocomplete status=${status}; falling back to India Nominatim search.`);
        } catch (err) {
            console.warn(`⚠️ Google Places Autocomplete error (${err.message}); falling back to India Nominatim search.`);
        }
    }

    // Tier 2: India-restricted OpenStreetMap Nominatim
    try {
        const url = new URL(NOMINATIM_SEARCH_ENDPOINT);
        url.searchParams.set('format', 'json');
        url.searchParams.set('addressdetails', '1');
        url.searchParams.set('countrycodes', 'in');
        url.searchParams.set('limit', '8');
        url.searchParams.set('q', input);

        const raw = await httpGetJson(url.toString(), {
            'Accept-Language': 'en-IN,en;q=0.9',
            'User-Agent': 'GSHealthApp/2.0 (https://gshealth.in; support@gshealth.in)',
            Referer: 'https://gshealth.in/',
        });
        const items = Array.isArray(raw) ? raw : [];
        const predictions = items
            .map(parseNominatimPlace)
            .filter(Boolean);

        return res.json({
            success: true,
            countryRestriction: 'IN',
            provider: 'nominatim_india',
            predictions,
        });
    } catch (err) {
        console.warn(`⚠️ India Nominatim autocomplete error (${err.message}); falling back to Photon India search.`);
    }

    // Tier 3: Komoot Photon (OSM-backed, Edge-egress friendly, strict India bbox + countrycode=IN)
    try {
        const photonUrl = new URL(PHOTON_SEARCH_ENDPOINT);
        photonUrl.searchParams.set('q', input);
        photonUrl.searchParams.set('limit', '8');
        photonUrl.searchParams.set('lang', 'en');
        photonUrl.searchParams.set('bbox', `${INDIA_BOUNDS.minLng},${INDIA_BOUNDS.minLat},${INDIA_BOUNDS.maxLng},${INDIA_BOUNDS.maxLat}`);

        const raw = await httpGetJson(photonUrl.toString(), {
            'Accept-Language': 'en-IN,en;q=0.9',
            'User-Agent': 'GSHealthApp/2.0 (https://gshealth.in; support@gshealth.in)',
        });
        const features = Array.isArray(raw?.features) ? raw.features : [];
        const predictions = features
            .map(parsePhotonFeature)
            .filter(Boolean);

        return res.json({
            success: true,
            countryRestriction: 'IN',
            provider: 'photon_india',
            predictions,
        });
    } catch (err) {
        console.error('India location autocomplete error (all providers failed):', err.message);
        return res.status(502).json({
            success: false,
            countryRestriction: 'IN',
            message: 'Location search is temporarily unavailable. You can tap the map or enter the address manually.',
            predictions: [],
        });
    }
};

/**
 * GET /api/v1/locations/place-details?placeId=<placeId>&sessionToken=<token>
 * Fetches complete address, city, district, state, pincode, country, lat/lng & Place ID.
 */
exports.getPlaceDetails = async (req, res) => {
    const placeId = String(req.query.placeId || req.query.place_id || '').trim();
    const sessionToken = String(req.query.sessionToken || req.query.sessiontoken || '').trim();

    if (!placeId) {
        return res.status(400).json({
            success: false,
            message: 'placeId query parameter is required.',
        });
    }

    const apiKey = getGoogleMapsApiKey();
    if (apiKey && !placeId.startsWith('osm:')) {
        try {
            const url = buildGooglePlaceDetailsUrl({ placeId, apiKey, sessionToken });
            const data = await httpGetJson(url);
            const status = String(data?.status || '').toUpperCase();
            if (status === 'OK' && data?.result) {
                const r = data.result;
                const lat = Number(r.geometry?.location?.lat);
                const lng = Number(r.geometry?.location?.lng);
                if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
                    return res.status(422).json({
                        success: false,
                        message: 'Selected place did not include valid map coordinates.',
                    });
                }
                const parsed = parseGoogleAddressComponents(r.address_components);
                if (parsed.countryCode && parsed.countryCode !== 'IN' && !isWithinIndiaBounds(lat, lng)) {
                    return res.status(400).json({
                        success: false,
                        message: 'Only locations within India are supported.',
                    });
                }

                return res.json({
                    success: true,
                    provider: 'google_places',
                    place: {
                        placeId: String(r.place_id || placeId).trim(),
                        name: String(r.name || '').trim() || String(r.formatted_address || '').split(',')[0].trim(),
                        formattedAddress: String(r.formatted_address || '').trim(),
                        city: parsed.city,
                        district: parsed.district,
                        state: parsed.state,
                        pincode: parsed.pincode,
                        country: parsed.country || 'India',
                        latitude: Number(lat.toFixed(6)),
                        longitude: Number(lng.toFixed(6)),
                        source: 'google_places',
                    },
                });
            }
            return res.status(404).json({
                success: false,
                message: `Unable to fetch place details (status: ${status || 'UNKNOWN'}).`,
            });
        } catch (err) {
            console.error('Google Place Details error:', err.message);
            return res.status(502).json({
                success: false,
                message: 'Unable to fetch place details right now. Please try again or enter the address manually.',
            });
        }
    }

    // OSM lookup for `osm:N12345` / `osm:W12345` / `osm:R12345`
    if (placeId.startsWith('osm:')) {
        const osmToken = placeId.slice(4).trim();
        if (/^[NWR]\d+$/i.test(osmToken)) {
            try {
                const url = new URL(NOMINATIM_LOOKUP_ENDPOINT);
                url.searchParams.set('format', 'json');
                url.searchParams.set('addressdetails', '1');
                url.searchParams.set('osm_ids', osmToken.toUpperCase());
                const raw = await httpGetJson(url.toString(), {
                    'Accept-Language': 'en-IN,en;q=0.9',
                });
                const first = Array.isArray(raw) ? parseNominatimPlace(raw[0]) : null;
                if (first) {
                    return res.json({
                        success: true,
                        provider: 'nominatim_india',
                        place: first,
                    });
                }
            } catch (err) {
                console.warn('Nominatim lookup error:', err.message);
            }
        }
    }

    return res.status(404).json({
        success: false,
        message: 'Place details not found for the supplied placeId.',
    });
};

/**
 * GET /api/v1/locations/reverse-geocode?lat=<lat>&lng=<lng>
 * Reverse-geocodes an adjusted map pin anywhere in India into full structured address + Place ID.
 */
exports.reverseGeocodeLocation = async (req, res) => {
    if (!enforceLocationRateLimit(req, res)) return;
    const lat = Number(req.query.lat ?? req.query.latitude);
    const lng = Number(req.query.lng ?? req.query.longitude);

    if (!Number.isFinite(lat) || !Number.isFinite(lng) || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
        return res.status(400).json({
            success: false,
            message: 'Valid lat and lng query parameters are required.',
        });
    }

    if (!isWithinIndiaBounds(lat, lng)) {
        return res.status(400).json({
            success: false,
            message: 'Selected location must be within India.',
        });
    }

    const apiKey = getGoogleMapsApiKey();
    if (apiKey) {
        try {
            const url = new URL(GOOGLE_GEOCODE_ENDPOINT);
            url.searchParams.set('latlng', `${lat.toFixed(6)},${lng.toFixed(6)}`);
            url.searchParams.set('language', 'en');
            url.searchParams.set('key', apiKey);
            const data = await httpGetJson(url.toString());
            const status = String(data?.status || '').toUpperCase();
            if (status === 'OK' && Array.isArray(data.results) && data.results.length > 0) {
                const first = data.results[0];
                const parsed = parseGoogleAddressComponents(first.address_components);
                return res.json({
                    success: true,
                    provider: 'google_places',
                    place: {
                        placeId: String(first.place_id || '').trim(),
                        name: String(first.formatted_address || '').split(',')[0].trim() || 'Adjusted Clinic Location',
                        formattedAddress: String(first.formatted_address || '').trim(),
                        city: parsed.city,
                        district: parsed.district,
                        state: parsed.state,
                        pincode: parsed.pincode,
                        country: parsed.country || 'India',
                        latitude: Number(lat.toFixed(6)),
                        longitude: Number(lng.toFixed(6)),
                        source: 'google_places',
                    },
                });
            }
        } catch (err) {
            console.warn(`⚠️ Google Reverse Geocode error (${err.message}); falling back to Nominatim.`);
        }
    }

    try {
        const url = new URL(NOMINATIM_REVERSE_ENDPOINT);
        url.searchParams.set('format', 'json');
        url.searchParams.set('addressdetails', '1');
        url.searchParams.set('zoom', '18');
        url.searchParams.set('lat', lat.toFixed(6));
        url.searchParams.set('lon', lng.toFixed(6));
        const raw = await httpGetJson(url.toString(), {
            'Accept-Language': 'en-IN,en;q=0.9',
            'User-Agent': 'GSHealthApp/2.0 (https://gshealth.in; support@gshealth.in)',
            Referer: 'https://gshealth.in/',
        });
        const parsed = parseNominatimPlace(raw);
        if (parsed) {
            return res.json({
                success: true,
                provider: 'nominatim_india',
                place: {
                    ...parsed,
                    latitude: Number(lat.toFixed(6)),
                    longitude: Number(lng.toFixed(6)),
                },
            });
        }
    } catch (err) {
        console.warn(`⚠️ Nominatim reverse geocode error (${err.message}); falling back to Photon.`);
    }

    try {
        const photonUrl = new URL(PHOTON_REVERSE_ENDPOINT);
        photonUrl.searchParams.set('lat', lat.toFixed(6));
        photonUrl.searchParams.set('lon', lng.toFixed(6));
        photonUrl.searchParams.set('lang', 'en');
        const raw = await httpGetJson(photonUrl.toString(), {
            'Accept-Language': 'en-IN,en;q=0.9',
            'User-Agent': 'GSHealthApp/2.0 (https://gshealth.in; support@gshealth.in)',
        });
        const features = Array.isArray(raw?.features) ? raw.features : [];
        const parsed = features.length > 0 ? parsePhotonFeature(features[0]) : null;
        if (parsed) {
            return res.json({
                success: true,
                provider: 'photon_india',
                place: {
                    ...parsed,
                    latitude: Number(lat.toFixed(6)),
                    longitude: Number(lng.toFixed(6)),
                },
            });
        }
    } catch (err) {
        console.warn('Photon reverse geocode error:', err.message);
    }

    return res.json({
        success: true,
        provider: 'coordinates_only',
        place: {
            placeId: '',
            name: 'Adjusted Clinic Location',
            formattedAddress: '',
            city: '',
            district: '',
            state: '',
            pincode: '',
            country: 'India',
            latitude: Number(lat.toFixed(6)),
            longitude: Number(lng.toFixed(6)),
            source: 'coordinates_only',
        },
    });
};

// Export pure helpers & test hooks
exports._internal = {
    INDIA_BOUNDS,
    buildGoogleAutocompleteUrl,
    buildGooglePlaceDetailsUrl,
    parseGoogleAddressComponents,
    parseNominatimPlace,
    isWithinIndiaBounds,
    setHttpGetJsonForTesting,
};
