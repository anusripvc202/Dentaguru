const assert = require('assert');
const locationController = require('../src/controllers/locationController');
const { _internal } = locationController;

function createMockRes() {
    const res = {
        statusCode: 200,
        body: null,
        status(code) {
            this.statusCode = code;
            return this;
        },
        json(payload) {
            this.body = payload;
            return this;
        },
    };
    return res;
}

const INDIA_TEST_PLACES = [
    {
        query: 'Apollo Hospitals Jubilee Hills Hyderabad',
        placeId: 'ChIJ_hyd_apollo_01',
        name: 'Apollo Hospitals Jubilee Hills',
        formattedAddress: 'Road No. 72, Film Nagar, Jubilee Hills, Hyderabad, Telangana 500033, India',
        city: 'Hyderabad',
        district: 'Hyderabad',
        state: 'Telangana',
        pincode: '500033',
        country: 'India',
        lat: 17.415622,
        lng: 78.412661,
    },
    {
        query: 'Manipal Hospital Old Airport Road Bangalore',
        placeId: 'ChIJ_blr_manipal_02',
        name: 'Manipal Hospital Old Airport Road',
        formattedAddress: '98, HAL Old Airport Rd, Kodihalli, Bengaluru, Karnataka 560017, India',
        city: 'Bengaluru',
        district: 'Bengaluru Urban',
        state: 'Karnataka',
        pincode: '560017',
        country: 'India',
        lat: 12.958548,
        lng: 77.648893,
    },
    {
        query: 'Lilavati Hospital Bandra West Mumbai 400050',
        placeId: 'ChIJ_bom_lilavati_03',
        name: 'Lilavati Hospital and Research Centre',
        formattedAddress: 'A-791, Bandra Reclamation, Bandra West, Mumbai, Maharashtra 400050, India',
        city: 'Mumbai',
        district: 'Mumbai Suburban',
        state: 'Maharashtra',
        pincode: '400050',
        country: 'India',
        lat: 19.051001,
        lng: 72.829275,
    },
    {
        query: 'MIOT International Manapakkam Chennai',
        placeId: 'ChIJ_maa_miot_04',
        name: 'MIOT International Hospital',
        formattedAddress: '4/112, Mount Poonamallee Rd, Manapakkam, Chennai, Tamil Nadu 600089, India',
        city: 'Chennai',
        district: 'Chennai',
        state: 'Tamil Nadu',
        pincode: '600089',
        country: 'India',
        lat: 13.021244,
        lng: 80.185662,
    },
    {
        query: 'AIIMS Ansari Nagar New Delhi 110029',
        placeId: 'ChIJ_del_aiims_05',
        name: 'AIIMS New Delhi',
        formattedAddress: 'Sri Aurobindo Marg, Ansari Nagar, New Delhi, Delhi 110029, India',
        city: 'New Delhi',
        district: 'New Delhi',
        state: 'Delhi',
        pincode: '110029',
        country: 'India',
        lat: 28.567177,
        lng: 77.210045,
    },
    {
        query: 'Ramesh Hospitals Benz Circle Vijayawada',
        placeId: 'ChIJ_vja_ramesh_06',
        name: 'Ramesh Hospitals',
        formattedAddress: 'Ring Rd, Near ITI Bus Stop, Benz Circle, Vijayawada, Andhra Pradesh 520008, India',
        city: 'Vijayawada',
        district: 'NTR',
        state: 'Andhra Pradesh',
        pincode: '520008',
        country: 'India',
        lat: 16.501571,
        lng: 80.654012,
    },
    {
        query: 'CARE Hospitals Ram Nagar Visakhapatnam 530002',
        placeId: 'ChIJ_vtz_care_07',
        name: 'CARE Hospitals Visakhapatnam',
        formattedAddress: '10-50-11/5, AS Raja Complex, Waltair Main Rd, Ram Nagar, Visakhapatnam, Andhra Pradesh 530002, India',
        city: 'Visakhapatnam',
        district: 'Visakhapatnam',
        state: 'Andhra Pradesh',
        pincode: '530002',
        country: 'India',
        lat: 17.718619,
        lng: 83.310821,
    },
    {
        query: 'Araku Valley Community Health Centre 531149',
        placeId: 'ChIJ_town_araku_08',
        name: 'Araku Valley Community Health Centre',
        formattedAddress: 'Main Road, Araku Valley, Alluri Sitharama Raju, Andhra Pradesh 531149, India',
        city: 'Araku Valley',
        district: 'Alluri Sitharama Raju',
        state: 'Andhra Pradesh',
        pincode: '531149',
        country: 'India',
        lat: 18.327348,
        lng: 82.877522,
    },
];

async function runTests() {
    let passed = 0;
    const prevKey = process.env.GOOGLE_MAPS_API_KEY;
    const prevPlacesKey = process.env.GOOGLE_PLACES_API_KEY;

    try {
        // TEST 1: Google Places Autocomplete URL enforces strict India restriction (`components=country:in`) with ZERO Hyderabad/Telangana bias
        const acUrl = new URL(_internal.buildGoogleAutocompleteUrl({
            input: 'Lilavati Hospital Mumbai',
            apiKey: 'test-server-key-only',
            sessionToken: 'sess-123',
        }));
        assert.strictEqual(acUrl.searchParams.get('components'), 'country:in', 'Must restrict strictly to India (country:in)');
        assert.strictEqual(acUrl.searchParams.get('location'), null, 'Must NOT bias to Hyderabad/any single city');
        assert.strictEqual(acUrl.searchParams.get('radius'), null, 'Must NOT set city radius restriction');
        assert.strictEqual(acUrl.searchParams.get('strictbounds'), null, 'Must NOT set city strictbounds');
        assert.strictEqual(acUrl.searchParams.get('sessiontoken'), 'sess-123');
        passed++;

        // TEST 2: Google Places Autocomplete & Place Details across ALL 8 required Indian locations (metros + smaller town/village)
        process.env.GOOGLE_PLACES_API_KEY = 'test-google-places-key';
        const capturedUrls = [];

        _internal.setHttpGetJsonForTesting(async (urlString) => {
            capturedUrls.push(urlString);
            const u = new URL(urlString);
            if (u.pathname.includes('/autocomplete/')) {
                assert.strictEqual(u.searchParams.get('components'), 'country:in');
                const input = u.searchParams.get('input');
                const match = INDIA_TEST_PLACES.find((p) => p.query === input);
                assert.ok(match, `Expected mock place for query: ${input}`);
                return {
                    status: 'OK',
                    predictions: [
                        {
                            place_id: match.placeId,
                            description: `${match.name}, ${match.city}, ${match.state}`,
                            structured_formatting: {
                                main_text: match.name,
                                secondary_text: `${match.city}, ${match.district}, ${match.state} ${match.pincode}, India`,
                            },
                            types: ['hospital', 'health', 'point_of_interest'],
                        },
                    ],
                };
            }
            if (u.pathname.includes('/details/')) {
                const pid = u.searchParams.get('place_id');
                const match = INDIA_TEST_PLACES.find((p) => p.placeId === pid);
                assert.ok(match, `Expected mock place details for place_id: ${pid}`);
                return {
                    status: 'OK',
                    result: {
                        place_id: match.placeId,
                        name: match.name,
                        formatted_address: match.formattedAddress,
                        geometry: { location: { lat: match.lat, lng: match.lng } },
                        address_components: [
                            { long_name: match.city, short_name: match.city, types: ['locality', 'political'] },
                            { long_name: match.district, short_name: match.district, types: ['administrative_area_level_2', 'political'] },
                            { long_name: match.state, short_name: match.state, types: ['administrative_area_level_1', 'political'] },
                            { long_name: match.pincode, short_name: match.pincode, types: ['postal_code'] },
                            { long_name: 'India', short_name: 'IN', types: ['country', 'political'] },
                        ],
                    },
                };
            }
            throw new Error(`Unexpected URL: ${urlString}`);
        });

        for (const expected of INDIA_TEST_PLACES) {
            const acRes = createMockRes();
            await locationController.autocompleteLocations(
                { query: { input: expected.query, sessionToken: 'tok-india' } },
                acRes
            );
            assert.strictEqual(acRes.statusCode, 200);
            assert.strictEqual(acRes.body.success, true);
            assert.strictEqual(acRes.body.countryRestriction, 'IN');
            assert.strictEqual(acRes.body.provider, 'google_places');
            assert.strictEqual(acRes.body.predictions.length, 1);
            assert.strictEqual(acRes.body.predictions[0].placeId, expected.placeId);
            // Verify API key is NEVER leaked in response payload
            assert.ok(!JSON.stringify(acRes.body).includes('test-google-places-key'), 'API key must NEVER leak to client');

            const detRes = createMockRes();
            await locationController.getPlaceDetails(
                { query: { placeId: expected.placeId, sessionToken: 'tok-india' } },
                detRes
            );
            assert.strictEqual(detRes.statusCode, 200);
            assert.strictEqual(detRes.body.success, true);
            const p = detRes.body.place;
            assert.strictEqual(p.placeId, expected.placeId);
            assert.strictEqual(p.name, expected.name);
            assert.strictEqual(p.formattedAddress, expected.formattedAddress);
            assert.strictEqual(p.city, expected.city);
            assert.strictEqual(p.district, expected.district);
            assert.strictEqual(p.state, expected.state);
            assert.strictEqual(p.pincode, expected.pincode);
            assert.strictEqual(p.country, 'India');
            assert.strictEqual(p.latitude, expected.lat);
            assert.strictEqual(p.longitude, expected.lng);
            assert.ok(_internal.isWithinIndiaBounds(p.latitude, p.longitude), `${expected.city} must be within India bounds`);
            assert.ok(!JSON.stringify(detRes.body).includes('test-google-places-key'), 'API key must NEVER leak in details');
        }
        passed++;

        // TEST 3: Non-India place rejected by Place Details validation
        _internal.setHttpGetJsonForTesting(async () => ({
            status: 'OK',
            result: {
                place_id: 'ChIJ_us_nyc',
                name: 'Mount Sinai Hospital',
                formatted_address: '1468 Madison Ave, New York, NY 10029, USA',
                geometry: { location: { lat: 40.7900, lng: -73.9526 } },
                address_components: [
                    { long_name: 'New York', short_name: 'NY', types: ['locality'] },
                    { long_name: 'United States', short_name: 'US', types: ['country'] },
                ],
            },
        }));
        const usRes = createMockRes();
        await locationController.getPlaceDetails({ query: { placeId: 'ChIJ_us_nyc' } }, usRes);
        assert.strictEqual(usRes.statusCode, 400);
        assert.strictEqual(usRes.body.success, false);
        passed++;

        // TEST 4: Graceful fallback to India-restricted Nominatim (`countrycodes=in`) when Google key is absent
        delete process.env.GOOGLE_PLACES_API_KEY;
        delete process.env.GOOGLE_MAPS_API_KEY;
        let lastFallbackUrl = '';
        _internal.setHttpGetJsonForTesting(async (urlString) => {
            lastFallbackUrl = urlString;
            return [
                {
                    osm_type: 'node',
                    osm_id: 987654,
                    lat: '16.544893',
                    lon: '81.521241',
                    name: 'Bhimavaram',
                    display_name: 'Bhimavaram, West Godavari, Andhra Pradesh, 534201, India',
                    address: {
                        town: 'Bhimavaram',
                        state_district: 'West Godavari District',
                        state: 'Andhra Pradesh',
                        postcode: '534201',
                        country: 'India',
                        country_code: 'in',
                    },
                },
            ];
        });
        const fbRes = createMockRes();
        await locationController.autocompleteLocations({ query: { input: 'Bhimavaram 534201' } }, fbRes);
        assert.strictEqual(fbRes.statusCode, 200);
        assert.strictEqual(fbRes.body.provider, 'nominatim_india');
        assert.ok(lastFallbackUrl.includes('countrycodes=in'), 'Fallback must enforce countrycodes=in');
        assert.ok(!lastFallbackUrl.includes('viewbox='), 'Fallback must NOT restrict to a city bounding box');
        assert.strictEqual(fbRes.body.predictions.length, 1);
        const town = fbRes.body.predictions[0];
        assert.strictEqual(town.city, 'Bhimavaram');
        assert.strictEqual(town.district, 'West Godavari');
        assert.strictEqual(town.state, 'Andhra Pradesh');
        assert.strictEqual(town.pincode, '534201');
        assert.strictEqual(town.country, 'India');
        assert.strictEqual(town.latitude, 16.544893);
        assert.strictEqual(town.longitude, 81.521241);
        passed++;

        // TEST 5: Reverse geocode extracts full Indian address + Google Place ID when user drags marker
        process.env.GOOGLE_MAPS_API_KEY = 'test-google-places-key';
        _internal.setHttpGetJsonForTesting(async () => ({
            status: 'OK',
            results: [
                {
                    place_id: 'ChIJ_vtz_adjusted_pin',
                    formatted_address: 'Beach Road, Pandurangapuram, Visakhapatnam, Andhra Pradesh 530003, India',
                    address_components: [
                        { long_name: 'Visakhapatnam', short_name: 'Visakhapatnam', types: ['locality'] },
                        { long_name: 'Visakhapatnam', short_name: 'Visakhapatnam', types: ['administrative_area_level_2'] },
                        { long_name: 'Andhra Pradesh', short_name: 'AP', types: ['administrative_area_level_1'] },
                        { long_name: '530003', short_name: '530003', types: ['postal_code'] },
                        { long_name: 'India', short_name: 'IN', types: ['country'] },
                    ],
                },
            ],
        }));
        const revRes = createMockRes();
        await locationController.reverseGeocodeLocation({ query: { lat: '17.7142', lng: '83.3236' } }, revRes);
        assert.strictEqual(revRes.statusCode, 200);
        assert.strictEqual(revRes.body.place.placeId, 'ChIJ_vtz_adjusted_pin');
        assert.strictEqual(revRes.body.place.city, 'Visakhapatnam');
        assert.strictEqual(revRes.body.place.state, 'Andhra Pradesh');
        assert.strictEqual(revRes.body.place.pincode, '530003');
        assert.strictEqual(revRes.body.place.country, 'India');
        passed++;

        console.log(`✅ All ${passed}/${passed} India-wide clinic location backend tests passed (8/8 Indian locations verified)!`);
    } finally {
        _internal.setHttpGetJsonForTesting(null);
        if (prevKey === undefined) delete process.env.GOOGLE_MAPS_API_KEY;
        else process.env.GOOGLE_MAPS_API_KEY = prevKey;
        if (prevPlacesKey === undefined) delete process.env.GOOGLE_PLACES_API_KEY;
        else process.env.GOOGLE_PLACES_API_KEY = prevPlacesKey;
    }
}

runTests().catch((err) => {
    console.error('❌ India clinic location backend test failed:', err);
    process.exit(1);
});
