const test = require('node:test');
const assert = require('node:assert/strict');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_hide_fees_and_prices_secret_001';

const { Clinic, Dentist, User, Appointment, ClinicDoctor, Referral } = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');
const appointmentController = require('../src/controllers/appointmentController');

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
        }
    };
    return res;
}

const SAMPLE_CLINIC = {
    id: 'clinic-fee-1',
    user_id: 'clinic-user-1',
    clinic_name: 'Sunrise Multispeciality Clinic',
    clinic_address: 'Road No 10, Banjara Hills',
    location: 'Banjara Hills, Hyderabad',
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9000010001',
    services: ['Cardiology', 'Dentistry'],
    pricing: [
        { procedure: 'Root Canal', fee: '₹4,500' },
        { procedure: 'Dental Checkup', fee: '₹500' }
    ],
    verified: true,
    verification_status: 'APPROVED',
    status: 'ACTIVE'
};

const SAMPLE_DOCTOR = {
    id: 'doc-fee-1',
    user_id: 'doc-user-1',
    clinic_id: 'clinic-fee-1',
    name: 'Dr. Priya Nair',
    email: 'priya@gshealth.test',
    phone: '9888811111',
    speciality: 'Cardiology',
    qualifications: 'MD Cardiology',
    experience_years: 11,
    consultation_fee: '₹950',
    availability_status: 'Available',
    verification_status: 'APPROVED',
    online_consultation_enabled: true,
    in_person_consultation_enabled: true,
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    users: {
        id: 'doc-user-1',
        name: 'Dr. Priya Nair',
        email: 'priya@gshealth.test',
        phone: '9888811111',
        role: 'Dentist',
        status: 'ACTIVE'
    },
    clinics: { ...SAMPLE_CLINIC }
};

const SAMPLE_APPOINTMENT = {
    id: 'appt-fee-1',
    patient_id: 'patient-user-1',
    dentist_id: 'doc-fee-1',
    clinic_id: 'clinic-fee-1',
    date: '2026-12-10T00:00:00.000Z',
    time_slot: '10:30 AM',
    status: 'CONFIRMED',
    treatment: 'Online Cardiology Consultation',
    consultation_type: 'Online',
    consultation_fee: '₹950',
    patient: {
        id: 'patient-user-1',
        name: 'Rohan Kumar',
        phone: '9777712345',
        email: 'rohan@gshealth.test'
    },
    dentist: { ...SAMPLE_DOCTOR },
    clinic: { ...SAMPLE_CLINIC }
};

test('Non-admin clinic, doctor, and referral search APIs omit consultation fees and procedure pricing while preserving DB and Admin views', async () => {
    const originals = {
        clinicFind: Clinic.find,
        clinicFindById: Clinic.findById,
        clinicFindOne: Clinic.findOne,
        dentistFind: Dentist.find,
        dentistFindById: Dentist.findById,
        userFind: User.find,
        clinicDocIds: ClinicDoctor.getDoctorIdsForClinic
    };

    Clinic.find = async () => [{ ...SAMPLE_CLINIC, pricing: [...SAMPLE_CLINIC.pricing] }];
    Clinic.findById = async () => ({ ...SAMPLE_CLINIC, pricing: [...SAMPLE_CLINIC.pricing] });
    Clinic.findOne = async () => ({ ...SAMPLE_CLINIC, pricing: [...SAMPLE_CLINIC.pricing] });
    Dentist.find = async () => [{ ...SAMPLE_DOCTOR, clinics: { ...SAMPLE_CLINIC } }];
    Dentist.findById = async () => ({ ...SAMPLE_DOCTOR, clinics: { ...SAMPLE_CLINIC } });
    const mockUsers = [
        { id: 'clinic-user-1', name: 'Sunrise Multispeciality Clinic', role: 'CLINIC', status: 'ACTIVE' },
        { id: 'doc-user-1', name: 'Dr. Priya Nair', role: 'Dentist', status: 'ACTIVE', phone: '9888811111' },
        { id: 'patient-user-1', name: 'Rohan Kumar', role: 'Patient', status: 'ACTIVE', phone: '9777712345' }
    ];
    User.find = async (query = {}) => {
        if (query && query.role) {
            return mockUsers.filter((u) => String(u.role).toLowerCase() === String(query.role).toLowerCase());
        }
        return mockUsers;
    };
    ClinicDoctor.getDoctorIdsForClinic = async () => ['doc-fee-1'];

    try {
        // 1. Patient / Public / Doctor / Clinic callers MUST NOT receive fees or pricing
        for (const role of [null, 'Patient', 'Dentist', 'Clinic']) {
            const reqUser = role ? { id: 'viewer-1', role } : undefined;

            // GET /clinics
            const clinicsRes = createMockRes();
            await clinicController.getClinics({ query: {}, user: reqUser }, clinicsRes);
            assert.equal(clinicsRes.statusCode, 200);
            assert.equal(clinicsRes.body.clinics.length, 1);
            assert.equal(clinicsRes.body.clinics[0].pricing, undefined, `pricing must be hidden for role=${role}`);
            assert.equal(clinicsRes.body.clinics[0].consultationFee, undefined);
            assert.ok(!JSON.stringify(clinicsRes.body).includes('₹4,500'));

            // GET /doctors
            const docsRes = createMockRes();
            await clinicController.getAllDentists({ query: {}, user: reqUser }, docsRes);
            assert.equal(docsRes.statusCode, 200);
            assert.equal(docsRes.body.dentists.length, 1);
            assert.equal(docsRes.body.dentists[0].consultationFee, undefined, `consultationFee must be hidden for role=${role}`);
            assert.equal(docsRes.body.dentists[0].consultation_fee, undefined);
            assert.equal(docsRes.body.dentists[0].clinics.pricing, undefined);
            assert.ok(!JSON.stringify(docsRes.body).includes('₹950'));

            // GET /doctors/:id
            const docByIdRes = createMockRes();
            await clinicController.getDoctorById({ params: { id: 'doc-fee-1' }, user: reqUser }, docByIdRes);
            assert.equal(docByIdRes.statusCode, 200);
            assert.equal(docByIdRes.body.doctor.consultationFee, undefined);
            assert.equal(docByIdRes.body.doctor.consultation_fee, undefined);
            assert.equal(docByIdRes.body.doctor.clinics.pricing, undefined);

            // GET /clinics/:clinicId/doctors
            const clinicDocsRes = createMockRes();
            await clinicController.getClinicDentists({ params: { clinicId: 'clinic-fee-1' }, query: {}, user: reqUser }, clinicDocsRes);
            assert.equal(clinicDocsRes.statusCode, 200);
            assert.equal(clinicDocsRes.body.clinic.pricing, undefined);
            assert.equal(clinicDocsRes.body.dentists[0].consultationFee, undefined);
            assert.equal(clinicDocsRes.body.dentists[0].consultation_fee, undefined);
        }

        // 2. Referral search MUST NOT expose consultationFee or ₹500 fallback
        const refSearchRes = createMockRes();
        await clinicController.searchDoctorsAndClinicsForReferral(
            { query: { q: 'Priya' }, user: { id: 'patient-user-1', role: 'Patient' } },
            refSearchRes
        );
        assert.equal(refSearchRes.statusCode, 200);
        assert.ok(refSearchRes.body.doctors.length >= 1);
        assert.equal(refSearchRes.body.doctors[0].consultationFee, undefined);
        assert.ok(!JSON.stringify(refSearchRes.body).includes('₹500'));
        assert.ok(!JSON.stringify(refSearchRes.body).includes('₹950'));

        // 3. Admin callers STILL receive consultationFee and pricing (billing/admin intact)
        const adminClinicsRes = createMockRes();
        await clinicController.getClinics({ query: {}, user: { id: 'admin-1', role: 'Admin' } }, adminClinicsRes);
        assert.equal(adminClinicsRes.statusCode, 200);
        assert.equal(adminClinicsRes.body.clinics[0].pricing.length, 2);

        const adminDocsRes = createMockRes();
        await clinicController.getAllDentists({ query: {}, user: { id: 'admin-1', role: 'SuperAdmin' } }, adminDocsRes);
        assert.equal(adminDocsRes.statusCode, 200);
        assert.equal(adminDocsRes.body.dentists[0].consultationFee, '₹950');
        assert.equal(adminDocsRes.body.dentists[0].consultation_fee, '₹950');

        // 4. Original DB records untouched
        assert.equal(SAMPLE_CLINIC.pricing.length, 2);
        assert.equal(SAMPLE_DOCTOR.consultation_fee, '₹950');
    } finally {
        Clinic.find = originals.clinicFind;
        Clinic.findById = originals.clinicFindById;
        Clinic.findOne = originals.clinicFindOne;
        Dentist.find = originals.dentistFind;
        Dentist.findById = originals.dentistFindById;
        User.find = originals.userFind;
        ClinicDoctor.getDoctorIdsForClinic = originals.clinicDocIds;
    }
});

test('Appointment listing API hides fee fields from Patient, Doctor, and Clinic while preserving scheduling and Admin views', async () => {
    const originals = {
        apptFind: Appointment.find,
        refFind: Referral.find,
        dentistFind: Dentist.find,
        clinicFindById: Clinic.findById,
        clinicFindOne: Clinic.findOne
    };

    Appointment.find = async () => [{ ...SAMPLE_APPOINTMENT }];
    Referral.find = async () => [];
    Dentist.find = async () => [{ ...SAMPLE_DOCTOR }];
    Clinic.findById = async () => ({ ...SAMPLE_CLINIC });
    Clinic.findOne = async () => ({ ...SAMPLE_CLINIC });

    try {
        // Patient view
        const patientRes = createMockRes();
        await appointmentController.getAppointments(
            { query: {}, user: { id: 'patient-user-1', role: 'Patient' } },
            patientRes
        );
        assert.equal(patientRes.statusCode, 200);
        assert.equal(patientRes.body.appointments.length, 1);
        const patAppt = patientRes.body.appointments[0];
        assert.equal(patAppt.consultationFee, undefined);
        assert.equal(patAppt.consultation_fee, undefined);
        assert.equal(patAppt.selectedDoctor.consultationFee, undefined);
        assert.equal(patAppt.dentist.consultation_fee, undefined);
        assert.equal(patAppt.clinic.pricing, undefined);
        assert.ok(!JSON.stringify(patAppt).includes('₹950'));
        assert.ok(!JSON.stringify(patAppt).includes('₹4,500'));
        // Scheduling fields remain completely intact
        assert.equal(patAppt.time_slot, '10:30 AM');
        assert.equal(patAppt.consultation_type, 'Online');
        assert.equal(patAppt.selectedDoctor.name, 'Dr. Priya Nair');

        // Doctor view
        const doctorRes = createMockRes();
        await appointmentController.getAppointments(
            { query: {}, user: { id: 'doc-user-1', role: 'Dentist' } },
            doctorRes
        );
        assert.equal(doctorRes.statusCode, 200);
        assert.equal(doctorRes.body.appointments[0].consultationFee, undefined);
        assert.equal(doctorRes.body.appointments[0].selectedDoctor.consultationFee, undefined);

        // Admin view preserves fee details
        const adminRes = createMockRes();
        await appointmentController.getAppointments(
            { query: {}, user: { id: 'admin-1', role: 'Admin' } },
            adminRes
        );
        assert.equal(adminRes.statusCode, 200);
        assert.equal(adminRes.body.appointments[0].consultationFee, '₹950');
        assert.equal(adminRes.body.appointments[0].selectedDoctor.consultationFee, '₹950');
    } finally {
        Appointment.find = originals.apptFind;
        Referral.find = originals.refFind;
        Dentist.find = originals.dentistFind;
        Clinic.findById = originals.clinicFindById;
        Clinic.findOne = originals.clinicFindOne;
    }
});
