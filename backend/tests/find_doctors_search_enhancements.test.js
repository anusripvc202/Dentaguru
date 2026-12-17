const http = require('http');

jest.mock('../src/config/supabase', () => {
    const mockChain = {
        select: jest.fn().mockReturnThis(),
        eq: jest.fn().mockReturnThis(),
        in: jest.fn().mockReturnThis(),
        ilike: jest.fn().mockReturnThis(),
        order: jest.fn().mockReturnThis(),
        limit: jest.fn().mockReturnThis(),
        maybeSingle: jest.fn().mockResolvedValue({ data: null, error: null }),
        single: jest.fn().mockResolvedValue({ data: null, error: null }),
        then: (resolve) => resolve({ data: [], error: null }),
    };
    return {
        supabase: {
            auth: { getUser: jest.fn().mockResolvedValue({ data: { user: null }, error: { message: 'mock' } }) },
            from: jest.fn(() => mockChain),
        },
        supabaseAdmin: { from: jest.fn(() => mockChain) },
    };
});

const app = require('../src/app');
const { User, Clinic, Dentist } = require('../src/models/Schemas');

describe('Find Doctors Search Enhancements — Doctor Mobile, Clinic Mobile & Pincode', () => {
    let server;
    let baseUrl;

    const mockClinics = [
        {
            id: 'clinic-devis-1',
            user_id: 'user-clinic-devis',
            clinic_name: 'Devis Clinic',
            phone: '',
            location: 'Kompally, Hyderabad',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '',
            verified: true,
            verification_status: 'APPROVED',
            users: { id: 'user-clinic-devis', name: 'Devis Clinic', phone: '8985732915', role: 'Clinic', status: 'ACTIVE' },
        },
        {
            id: 'clinic-anus-2',
            user_id: 'user-clinic-anus',
            clinic_name: 'Anus Dental Care',
            phone: '',
            location: 'Doolapally, Medchal, Telangana, 500014, India',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '',
            verified: true,
            verification_status: 'APPROVED',
            users: { id: 'user-clinic-anus', name: 'Anus Dental Care', phone: '8976214567', role: 'Clinic', status: 'ACTIVE' },
        },
    ];

    const mockDoctors = [
        {
            id: 'doc-nikhil-1',
            user_id: 'user-doc-nikhil',
            name: 'Dr. Nikhil',
            speciality: 'Endodontist',
            specialty: 'Endodontist',
            clinic_id: 'clinic-devis-1',
            clinic_name: 'Devis Clinic',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500100',
            verification_status: 'APPROVED',
            availability_status: 'Available',
            users: { id: 'user-doc-nikhil', name: 'Dr. Nikhil', phone: '8897018102', role: 'Dentist', status: 'ACTIVE' },
            clinics: { id: 'clinic-devis-1', clinic_name: 'Devis Clinic', location: 'Kompally, Hyderabad', phone: '' },
        },
        {
            id: 'doc-arun-2',
            user_id: 'user-doc-arun',
            name: 'Dr. Arun',
            speciality: 'Orthodontist',
            specialty: 'Orthodontist',
            clinic_id: null,
            clinic_name: 'Arun Smile Studio',
            city: 'Guntur',
            state: 'Andhra Pradesh',
            pincode: '522601',
            verification_status: 'APPROVED',
            availability_status: 'Available',
            users: { id: 'user-doc-arun', name: 'Dr. Arun', phone: '6304641308', role: 'Dentist', status: 'ACTIVE' },
        },
    ];

    const getJson = async (path) => {
        const res = await fetch(`${baseUrl}${path}`);
        return { status: res.status, body: await res.json() };
    };

    beforeAll((done) => {
        server = http.createServer(app);
        server.listen(0, '127.0.0.1', () => {
            baseUrl = `http://127.0.0.1:${server.address().port}`;
            done();
        });
    });

    afterAll((done) => {
        if (server) server.close(done);
        else done();
    });

    beforeEach(() => {
        jest.spyOn(Clinic, 'find').mockResolvedValue(mockClinics);
        jest.spyOn(Dentist, 'find').mockResolvedValue(mockDoctors);
        jest.spyOn(User, 'find').mockResolvedValue([
            mockDoctors[0].users,
            mockDoctors[1].users,
            mockClinics[0].users,
            mockClinics[1].users,
        ]);
    });

    afterEach(() => {
        jest.restoreAllMocks();
    });

    test('1. Full & partial doctor mobile number search matches registered doctor', async () => {
        const full = await getJson('/api/v1/dentists?search=8897018102');
        expect(full.status).toBe(200);
        expect(full.body.dentists.map(d => d.name)).toEqual(['Dr. Nikhil']);

        const partial = await getJson('/api/v1/dentists?search=630464');
        expect(partial.status).toBe(200);
        expect(partial.body.dentists.map(d => d.name)).toEqual(['Dr. Arun']);

        const withCountry = await getJson('/api/v1/dentists?search=%2B91%208897018102');
        expect(withCountry.status).toBe(200);
        expect(withCountry.body.dentists.map(d => d.name)).toEqual(['Dr. Nikhil']);
    });

    test('2. Full & partial clinic mobile number search matches clinic without matching unrelated doctor', async () => {
        const full = await getJson('/api/v1/clinics?search=8985732915');
        expect(full.status).toBe(200);
        expect(full.body.clinics.map(c => c.clinicName)).toEqual(['Devis Clinic']);
        expect(full.body.clinics[0].phone).toBe('8985732915');
        expect(full.body.clinics[0].associatedDoctors.map(d => d.name)).toContain('Dr. Nikhil');

        const partial = await getJson('/api/v1/clinics?search=898573');
        expect(partial.status).toBe(200);
        expect(partial.body.clinics.map(c => c.clinicName)).toEqual(['Devis Clinic']);

        // Unrelated doctor must NOT match Devis Clinic's mobile number
        const docs = await getJson('/api/v1/dentists?search=8985732915');
        expect(docs.status).toBe(200);
        expect(docs.body.dentists.map(d => d.name)).not.toContain('Dr. Arun');
    });

    test('3. Full & partial pincode search returns both relevant doctors and clinics', async () => {
        const docsPin = await getJson('/api/v1/dentists?search=500100');
        expect(docsPin.status).toBe(200);
        expect(docsPin.body.dentists.map(d => d.name)).toEqual(['Dr. Nikhil']);

        const clinicsPinViaDoctor = await getJson('/api/v1/clinics?search=500100');
        expect(clinicsPinViaDoctor.status).toBe(200);
        expect(clinicsPinViaDoctor.body.clinics.map(c => c.clinicName)).toEqual(['Devis Clinic']);

        const clinicsPinViaLocation = await getJson('/api/v1/clinics?search=500014');
        expect(clinicsPinViaLocation.status).toBe(200);
        expect(clinicsPinViaLocation.body.clinics.map(c => c.clinicName)).toEqual(['Anus Dental Care']);

        const partialPin = await getJson('/api/v1/clinics?search=50001');
        expect(partialPin.status).toBe(200);
        expect(partialPin.body.clinics.map(c => c.clinicName)).toEqual(['Anus Dental Care']);
    });

    test('4. Name, specialty, city, address & no-match searches work accurately', async () => {
        expect((await getJson('/api/v1/dentists?search=Orthodontist')).body.dentists.map(d => d.name)).toEqual(['Dr. Arun']);
        expect((await getJson('/api/v1/clinics?search=Kompally')).body.clinics.map(c => c.clinicName)).toEqual(['Devis Clinic']);
        expect((await getJson('/api/v1/dentists?search=ZZZNONEXISTENT999')).body.dentists).toEqual([]);
        expect((await getJson('/api/v1/clinics?search=ZZZNONEXISTENT999')).body.clinics).toEqual([]);
    });
});
