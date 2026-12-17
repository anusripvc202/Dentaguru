const http = require('http');
const {
    matchesDoctorSearchQuery,
    matchesClinicSearchQuery,
    matchesPatientSearchQuery,
} = require('../src/utils/doctorSearchHelper');

describe('Universal Search Helpers (Doctor, Clinic, Patient)', () => {
    const sampleDoctor = {
        id: 'doc-101',
        name: 'Dr. Nikhil Sharma',
        specialty: 'Cardiologist',
        qualification: 'MD Cardiology',
        clinicName: 'Devis Clinic',
        clinicAddress: 'Banjara Hills Road 12',
        location: 'Hyderabad',
        city: 'Hyd',
        district: 'Hyderabad',
        state: 'Telangana',
        pincode: '500100',
        phone: '+91 8985732915',
        clinicPhone: '8985732915',
        personalPhone: '8897018102',
        canViewPersonalPhone: false,
    };

    const sampleClinic = {
        id: 'clinic-202',
        clinicName: 'Raghu Hospital',
        clinicAddress: 'Station Road, Hanumakonda',
        location: 'Hanumakonda, Warangal',
        city: 'Hanumakonda',
        district: 'Warangal',
        state: 'Telangana',
        pincode: '506001',
        phone: '9849944530',
        associatedDoctors: [
            { name: 'Dr. Raghu', specialty: 'Orthopedic', pincode: '506001', city: 'Hanumakonda' },
        ],
    };

    const samplePatient = {
        id: 'PAT-9001',
        name: 'Suresh Kumar',
        phone: '9063663180',
        email: 'suresh@example.com',
        city: 'Khammam',
        district: 'Khammam',
        state: 'Telangana',
        pincode: '507001',
        address: 'Wyra Road, Khammam',
    };

    test('matchesDoctorSearchQuery matches name, specialty, clinic, district, pincode, and normalized phone numbers', () => {
        expect(matchesDoctorSearchQuery(sampleDoctor, 'Nikhil')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, 'Cardio')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, 'Devis Clinic')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, 'Hyderabad')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, '500100')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, '5001')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, '8985732915')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, '+91 89857 32915')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, '08985732915')).toBe(true);
        expect(matchesDoctorSearchQuery(sampleDoctor, '89857')).toBe(true);

        // Privacy invariant: personalPhone is NOT matched when canViewPersonalPhone is false
        // unless passed via server-side extraPhoneNumbers
        expect(matchesDoctorSearchQuery(sampleDoctor, '8897018102')).toBe(false);
        expect(
            matchesDoctorSearchQuery(sampleDoctor, '+91 88970 18102', {
                extraPhoneNumbers: ['8897018102'],
                extraPhoneMinDigits: 3,
            })
        ).toBe(true);

        // Unrelated query does not match
        expect(matchesDoctorSearchQuery(sampleDoctor, '506001')).toBe(false);
        expect(matchesDoctorSearchQuery(sampleDoctor, 'Dermatologist')).toBe(false);
    });

    test('matchesClinicSearchQuery matches name, clinic mobile (+91/partial), pincode, city, district, address, and doctor specialty', () => {
        expect(matchesClinicSearchQuery(sampleClinic, 'Raghu')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, '9849944530')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, '+91 98499-44530')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, '98499')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, '506001')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, '506')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, 'Hanumakonda')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, 'Warangal')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, 'Orthopedic')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, 'Raghu 506001')).toBe(true);
        expect(matchesClinicSearchQuery(sampleClinic, '500100')).toBe(false);
    });

    test('matchesPatientSearchQuery matches name, ID, normalized mobile (+91/0/partial), pincode, city, district, and address', () => {
        expect(matchesPatientSearchQuery(samplePatient, 'Suresh')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, 'PAT-9001')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, '9063663180')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, '+91 90636 63180')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, '09063663180')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, '90636')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, '507001')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, '507')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, 'Khammam')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, 'Wyra Road')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, 'Suresh 507001')).toBe(true);
        expect(matchesPatientSearchQuery(samplePatient, '9999999999')).toBe(false);
    });
});

describe('Universal Search API RBAC & Privacy Enforcement', () => {
    let server;
    let baseUrl;

    beforeAll(async () => {
        process.env.NODE_ENV = 'test';
        const app = require('../src/app');
        server = http.createServer(app);
        await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
        const { port } = server.address();
        baseUrl = `http://127.0.0.1:${port}/api/v1`;
    });

    afterAll(async () => {
        if (server) {
            await new Promise((resolve) => server.close(resolve));
        }
    });

    test('Clinic patient search and clinic referral destination search enforce authentication (401)', async () => {
        const resPatients = await fetch(`${baseUrl}/clinic/patients?search=Suresh`);
        expect(resPatients.status).toBe(401);

        const resDest = await fetch(`${baseUrl}/clinic/referrals/destinations?q=506001`);
        expect(resDest.status).toBe(401);
    });

    test('Doctor specialist search and doctor patient list enforce authentication (401)', async () => {
        const resSpec = await fetch(`${baseUrl}/doctor/specialists/search?q=506001`);
        expect(resSpec.status).toBe(401);

        const resDocPatients = await fetch(`${baseUrl}/doctor/patients?search=9063`);
        expect(resDocPatients.status).toBe(401);
    });

    test('Public clinics search returns matching Staging clinics for pincode 506001 without leaking OTPs or passwords', async () => {
        const res = await fetch(`${baseUrl}/clinics?search=506001`);
        expect(res.status).toBe(200);
        const body = await res.json();
        expect(body.success).toBe(true);
        const clinics = Array.isArray(body.clinics) ? body.clinics : [];
        expect(clinics.length).toBeGreaterThanOrEqual(1);
        for (const c of clinics) {
            expect(c.password).toBeUndefined();
            expect(c.otp).toBeUndefined();
            expect(c.otp_code).toBeUndefined();
        }
    });
});
