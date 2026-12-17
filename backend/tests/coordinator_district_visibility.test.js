const http = require('http');
const jwt = require('jsonwebtoken');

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
            auth: {
                getUser: jest.fn().mockResolvedValue({ data: { user: null }, error: { message: 'mock' } }),
            },
            from: jest.fn(() => mockChain),
        },
        supabaseAdmin: {
            from: jest.fn(() => mockChain),
        },
    };
});

const app = require('../src/app');
const { getJwtSecret } = require('../src/config/secrets');
const {
    User,
    Clinic,
    Dentist,
    Appointment,
    Referral,
    PatientProblemRequest,
    PatientAssignmentHistory,
    District,
    SubAdminDistrict,
    SubAdminPermission,
} = require('../src/models/Schemas');

describe('Coordinator District-Based Data Visibility & Security', () => {
    const KHAMMAM_ID = '77cfebf5-35d6-452f-a9e1-fc17e8b74786';
    const HYDERABAD_ID = '18a8480a-b8a6-4ab1-9936-a8da92a30820';

    const coordKhammam = {
        id: 'coord-khammam-1',
        name: 'Ravi Khammam',
        email: 'ravi.khammam@gshealth.in',
        role: 'Sub-Admin',
        status: 'ACTIVE',
        permissions: [
            'PATIENT_VIEW', 'DENTIST_VIEW', 'CLINIC_VIEW', 'APPOINTMENT_VIEW',
            'REFERRAL_VIEW', 'PROBLEM_VIEW', 'ASSIGNMENT_VIEW', 'REPORT_VIEW'
        ],
    };

    const coordHyderabad = {
        id: 'coord-hyd-1',
        name: 'Meera Hyderabad',
        email: 'meera.hyd@gshealth.in',
        role: 'Sub-Admin',
        status: 'ACTIVE',
        permissions: [
            'PATIENT_VIEW', 'DENTIST_VIEW', 'CLINIC_VIEW', 'APPOINTMENT_VIEW',
            'REFERRAL_VIEW', 'PROBLEM_VIEW', 'ASSIGNMENT_VIEW', 'REPORT_VIEW'
        ],
    };

    const mainAdmin = {
        id: 'admin-main-1',
        name: 'Primary Admin',
        email: 'admin@gshealth.in',
        role: 'Admin',
        status: 'ACTIVE',
        permissions: [],
    };

    const mockPatients = [
        {
            id: 'pat-khm-1',
            name: 'Anil Khammam',
            email: 'anil@example.com',
            phone: '9000001001',
            role: 'Patient',
            district_id: null,
            district: '',
            city: 'Khammam',
            state: 'Khammam',
            pincode: '507001',
        },
        {
            id: 'pat-khm-2',
            name: 'Nanditha Khammam',
            email: 'nanditha@example.com',
            phone: '9000001002',
            role: 'Patient',
            district_id: KHAMMAM_ID,
            district: 'Khammam',
            city: 'khammam',
            state: 'Telangana',
            pincode: '507002',
        },
        {
            id: 'pat-hyd-1',
            name: 'Vikram Hyderabad',
            email: 'vikram@example.com',
            phone: '9000002001',
            role: 'Patient',
            district_id: HYDERABAD_ID,
            district: 'Hyderabad',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500032',
        },
    ];

    const mockClinics = [
        {
            id: 'clinic-khm-1',
            clinic_name: 'Rajus Clinic',
            location: 'Khammam',
            city: '',
            state: 'Telangana',
            pincode: '507001',
            verified: true,
            verification_status: 'VERIFIED',
        },
        {
            id: 'clinic-hyd-1',
            clinic_name: 'Hyderabad Dental Studio',
            location: 'Banjara Hills, Hyderabad',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500034',
            verified: true,
            verification_status: 'VERIFIED',
        },
    ];

    const mockDoctors = [
        {
            id: 'doc-khm-1',
            user_id: 'u-doc-khm-1',
            name: 'Dr. Raju',
            speciality: 'General Dentistry',
            clinic_id: 'clinic-khm-1',
            clinic_name: 'Rajus Clinic',
            city: 'Khammam',
            state: 'Telangana',
            pincode: '507001',
            verification_status: 'APPROVED',
            availability_status: 'Available',
            users: { id: 'u-doc-khm-1', name: 'Dr. Raju', phone: '8985732917', role: 'Dentist', status: 'ACTIVE' },
        },
        {
            id: 'doc-hyd-1',
            user_id: 'u-doc-hyd-1',
            name: 'Dr. Kavya Hyd',
            speciality: 'Orthodontist',
            clinic_id: 'clinic-hyd-1',
            clinic_name: 'Hyderabad Dental Studio',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500034',
            verification_status: 'VERIFIED',
            availability_status: 'Available',
            users: { id: 'u-doc-hyd-1', name: 'Dr. Kavya Hyd', phone: '9888882222', role: 'Dentist', status: 'ACTIVE' },
        },
    ];

    const signToken = (u) => jwt.sign(
        { id: u.id, email: u.email, name: u.name, role: u.role, permissions: u.permissions },
        getJwtSecret(),
        { expiresIn: '10m' }
    );

    let server;
    let baseUrl;

    const getJson = async (path, token) => {
        const res = await fetch(`${baseUrl}${path}`, {
            headers: { Authorization: `Bearer ${token}` },
        });
        const body = await res.json();
        return { status: res.status, body };
    };

    beforeAll((done) => {
        server = http.createServer(app);
        server.listen(0, '127.0.0.1', () => {
            const addr = server.address();
            baseUrl = `http://127.0.0.1:${addr.port}`;
            done();
        });
    });

    afterAll((done) => {
        if (server) server.close(done);
        else done();
    });

    beforeEach(async () => {
        District._resetCacheForTest();
        await District.create({ id: KHAMMAM_ID, name: 'Khammam', state: 'Telangana', is_active: true });
        await District.create({ id: HYDERABAD_ID, name: 'Hyderabad', state: 'Telangana', is_active: true });

        jest.spyOn(District, 'ensureHydrated').mockResolvedValue([]);
        jest.spyOn(User, 'findById').mockImplementation(async (id) => {
            if (id === coordKhammam.id) return coordKhammam;
            if (id === coordHyderabad.id) return coordHyderabad;
            if (id === mainAdmin.id) return mainAdmin;
            return mockPatients.find(p => p.id === id) || null;
        });
        jest.spyOn(User, 'find').mockImplementation(async (q = {}) => {
            if (q && q.role === 'Patient') return mockPatients;
            return [];
        });
        jest.spyOn(SubAdminPermission, 'getPermissionsForUser').mockImplementation(async (uid) => {
            if (uid === coordKhammam.id) return coordKhammam.permissions;
            if (uid === coordHyderabad.id) return coordHyderabad.permissions;
            return [];
        });
        jest.spyOn(SubAdminDistrict, 'getDistrictsForSubAdmin').mockImplementation(async (uid) => {
            if (uid === coordKhammam.id) return [{ id: KHAMMAM_ID, name: 'Khammam', state: 'Telangana' }];
            if (uid === coordHyderabad.id) return [{ id: HYDERABAD_ID, name: 'Hyderabad', state: 'Telangana' }];
            return [];
        });
        jest.spyOn(Clinic, 'find').mockResolvedValue(mockClinics);
        jest.spyOn(Dentist, 'find').mockResolvedValue(mockDoctors);
        jest.spyOn(Appointment, 'find').mockResolvedValue([
            { id: 'appt-khm-1', patient_id: 'pat-khm-1', dentist_id: 'doc-khm-1', clinic_id: 'clinic-khm-1', status: 'COMPLETED' },
            { id: 'appt-hyd-1', patient_id: 'pat-hyd-1', dentist_id: 'doc-hyd-1', clinic_id: 'clinic-hyd-1', status: 'CONFIRMED' },
        ]);
        jest.spyOn(Referral, 'find').mockResolvedValue([
            { id: 'ref-khm-1', referred_patient_id: 'pat-khm-2', patient_district_id: KHAMMAM_ID, status: 'Pending' },
            { id: 'ref-hyd-1', referred_patient_id: 'pat-hyd-1', patient_district_id: HYDERABAD_ID, status: 'Pending' },
        ]);
        jest.spyOn(PatientProblemRequest, 'find').mockResolvedValue([
            { id: 'req-khm-1', patient_id: 'pat-khm-2', district_id: KHAMMAM_ID, status: 'SUBMITTED' },
            { id: 'req-hyd-1', patient_id: 'pat-hyd-1', district_id: HYDERABAD_ID, status: 'SUBMITTED' },
        ]);
        jest.spyOn(PatientAssignmentHistory, 'getHistory').mockResolvedValue([
            { id: 'hist-khm-1', patient_id: 'pat-khm-2', district_id: KHAMMAM_ID, status: 'ASSIGNED' },
            { id: 'hist-hyd-1', patient_id: 'pat-hyd-1', district_id: HYDERABAD_ID, status: 'ASSIGNED' },
        ]);
    });

    afterEach(() => {
        jest.restoreAllMocks();
    });

    test('Coordinator A (Khammam) sees strictly Khammam patients, doctors, clinics, and metrics', async () => {
        const token = signToken(coordKhammam);

        const dashRes = await getJson('/api/v1/coordinator/dashboard', token);
        expect(dashRes.status).toBe(200);
        expect(dashRes.body.metrics.totalPatients).toBe(2);
        expect(dashRes.body.metrics.totalDoctors).toBe(1);
        expect(dashRes.body.metrics.totalClinics).toBe(1);
        expect(dashRes.body.metrics.totalAppointments).toBe(1);
        expect(dashRes.body.metrics.totalReferrals).toBe(1);
        expect(dashRes.body.metrics.pendingRequests).toBe(1);
        expect(dashRes.body.metrics.completedConsultations).toBe(1);

        const patRes = await getJson('/api/v1/patients', token);
        expect(patRes.status).toBe(200);
        const patNames = (patRes.body.patients || []).map(p => p.name);
        expect(patNames).toEqual(expect.arrayContaining(['Anil Khammam', 'Nanditha Khammam']));
        expect(patNames).not.toContain('Vikram Hyderabad');

        const docRes = await getJson('/api/v1/admin/dentists', token);
        expect(docRes.status).toBe(200);
        const docNames = (docRes.body.dentists || []).map(d => d.name);
        expect(docNames).toEqual(['Dr. Raju']);

        const clinicRes = await getJson('/api/v1/clinics', token);
        expect(clinicRes.status).toBe(200);
        const clinicNames = (clinicRes.body.clinics || []).map(c => c.clinicName);
        expect(clinicNames).toEqual(['Rajus Clinic']);
    });

    test('Coordinator B (Hyderabad) sees strictly Hyderabad records and zero Khammam records', async () => {
        const token = signToken(coordHyderabad);

        const dashRes = await getJson('/api/v1/coordinator/dashboard', token);
        expect(dashRes.status).toBe(200);
        expect(dashRes.body.metrics.totalPatients).toBe(1);
        expect(dashRes.body.metrics.totalDoctors).toBe(1);
        expect(dashRes.body.metrics.totalClinics).toBe(1);

        const clinicRes = await getJson('/api/v1/clinics', token);
        expect(clinicRes.status).toBe(200);
        expect((clinicRes.body.clinics || []).map(c => c.clinicName)).toEqual(['Hyderabad Dental Studio']);
    });

    test('Coordinator cannot bypass district restriction by changing districtId or district query parameters', async () => {
        const token = signToken(coordKhammam);

        for (const ep of [
            `/api/v1/coordinator/dashboard?districtId=${HYDERABAD_ID}`,
            '/api/v1/coordinator/dashboard?district=Hyderabad',
            `/api/v1/patients?districtId=${HYDERABAD_ID}`,
            `/api/v1/admin/dentists?districtId=${HYDERABAD_ID}`,
            `/api/v1/clinics?districtId=${HYDERABAD_ID}`,
        ]) {
            const res = await getJson(ep, token);
            expect(res.status).toBe(403);
            expect(res.body.code).toBe('DISTRICT_ACCESS_DENIED');
        }
    });

    test('Main Admin retains global visibility across all districts', async () => {
        const token = signToken(mainAdmin);

        const dashRes = await getJson('/api/v1/coordinator/dashboard', token);
        expect(dashRes.status).toBe(200);
        expect(dashRes.body.scope).toBe('admin_global');
        expect(dashRes.body.metrics.totalPatients).toBe(3);
        expect(dashRes.body.metrics.totalDoctors).toBe(2);
        expect(dashRes.body.metrics.totalClinics).toBe(2);
    });
});
