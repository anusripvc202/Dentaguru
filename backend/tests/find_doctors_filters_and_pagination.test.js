const assert = require('assert');
const { Dentist, User, DoctorAvailability, Appointment } = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');

function createMockRes() {
    let statusCode = 200;
    let body = null;
    return {
        status(code) {
            statusCode = code;
            return this;
        },
        json(payload) {
            body = payload;
            return this;
        },
        getStatus: () => statusCode,
        getBody: () => body,
    };
}

function makeDoctor({
    id,
    userId,
    name,
    specialty,
    qualification,
    clinicName,
    clinicAddress,
    city,
    district,
    state,
    pincode,
    languages,
    latitude,
    longitude,
    consultationFee = '800',
    verificationStatus = 'VERIFIED',
    certificateUrl = 'https://example.com/cert.pdf',
    certificateReviewedBy = 'admin-001',
    availabilityStatus = 'Available',
    onlineStatus = 'Online',
    onlineEnabled = true,
    inPersonEnabled = true,
    isDeleted = false,
    accountStatus = 'ACTIVE',
    slots = ['09:00 AM', '10:00 AM', '04:00 PM'],
}) {
    return {
        id,
        user_id: userId,
        clinic_id: `clinic-${id}`,
        name,
        speciality: specialty,
        qualifications: qualification,
        experience_years: 10,
        consultation_fee: consultationFee,
        clinic_name: clinicName,
        clinic_address: clinicAddress,
        city,
        district: district || city,
        state,
        pincode,
        languages,
        latitude,
        longitude,
        availability_status: availabilityStatus,
        online_status: onlineStatus,
        online_consultation_enabled: onlineEnabled,
        in_person_consultation_enabled: inPersonEnabled,
        verification_status: verificationStatus,
        certificate_url: certificateUrl,
        certificate_reviewed_by: certificateReviewedBy,
        is_deleted: isDeleted,
        account_status: accountStatus,
        slots,
        users: {
            id: userId,
            name,
            email: `${id}@gshealth.test`,
            phone: '9876543210',
            role: 'dentist',
            city,
            state,
            pincode,
            is_deleted: isDeleted,
            account_status: accountStatus,
        },
        clinics: {
            id: `clinic-${id}`,
            clinic_name: clinicName,
            address: clinicAddress,
            location: clinicAddress,
            city,
            district: district || city,
            state,
            pincode,
            latitude,
            longitude,
        },
    };
}

const APPROVED_DOCTORS = [
    makeDoctor({
        id: 'doc-hyd-cardio-1',
        userId: 'usr-1',
        name: 'Dr. Arjun Reddy',
        specialty: 'Cardiology',
        qualification: 'MD, DM Cardiology',
        clinicName: 'Apollo Heart Care',
        clinicAddress: 'Road No 12, Banjara Hills',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500034',
        languages: ['English', 'Telugu', 'Hindi'],
        latitude: 17.4126,
        longitude: 78.4482,
        slots: ['09:00 AM', '10:00 AM', '02:00 PM'],
    }),
    makeDoctor({
        id: 'doc-hyd-cardio-2',
        userId: 'usr-2',
        name: 'Dr. Kavitha Rao',
        specialty: 'Cardiology',
        qualification: 'MBBS, MD Cardiology',
        clinicName: 'KIMS Cardiac Center',
        clinicAddress: 'Minister Road, Begumpet',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500003',
        languages: ['English', 'Telugu'],
        latitude: 17.4375,
        longitude: 78.4680,
        slots: ['11:00 AM', '04:00 PM'],
    }),
    makeDoctor({
        id: 'doc-hyd-neuro-1',
        userId: 'usr-3',
        name: 'Dr. Sri',
        specialty: 'Neurology',
        qualification: 'DM Neurology',
        clinicName: 'GS Neuro Institute',
        clinicAddress: 'Jubilee Hills Checkpost',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500033',
        languages: ['English', 'Telugu', 'Hindi'],
        latitude: 17.4319,
        longitude: 78.4092,
        slots: ['10:00 AM', '05:00 PM'],
    }),
    makeDoctor({
        id: 'doc-blr-dent-1',
        userId: 'usr-4',
        name: 'Dr. Meera Nair',
        specialty: 'Dentistry',
        qualification: 'BDS, MDS Orthodontics',
        clinicName: 'Indiranagar Smile Studio',
        clinicAddress: '100 Feet Road, Indiranagar',
        city: 'Bengaluru',
        state: 'Karnataka',
        pincode: '560038',
        languages: ['English', 'Kannada', 'Hindi'],
        latitude: 12.9784,
        longitude: 77.6408,
        slots: ['09:00 AM', '10:30 AM', '04:00 PM'],
    }),
    makeDoctor({
        id: 'doc-mum-derm-1',
        userId: 'usr-5',
        name: 'Dr. Rohan Deshmukh',
        specialty: 'Dermatology',
        qualification: 'MD Dermatology',
        clinicName: 'Bandra Skin & Laser Clinic',
        clinicAddress: 'Linking Road, Bandra West',
        city: 'Mumbai',
        state: 'Maharashtra',
        pincode: '400050',
        languages: ['English', 'Hindi', 'Marathi'],
        latitude: 19.0607,
        longitude: 72.8362,
        onlineEnabled: true,
        inPersonEnabled: false,
        slots: ['10:00 AM', '02:00 PM'],
    }),
    makeDoctor({
        id: 'doc-chn-cardio-1',
        userId: 'usr-6',
        name: 'Dr. Lakshmi Subramanian',
        specialty: 'Cardiology',
        qualification: 'MD, DM Cardiology',
        clinicName: 'Adyar Heart Foundation',
        clinicAddress: 'LB Road, Adyar',
        city: 'Chennai',
        state: 'Tamil Nadu',
        pincode: '600020',
        languages: ['English', 'Tamil'],
        latitude: 13.0067,
        longitude: 80.2573,
        slots: ['09:00 AM', '11:00 AM'],
    }),
    makeDoctor({
        id: 'doc-del-peds-1',
        userId: 'usr-7',
        name: 'Dr. Vivek Sharma',
        specialty: 'Pediatrics',
        qualification: 'MD Pediatrics',
        clinicName: 'Saket Child Wellness',
        clinicAddress: 'Press Enclave Marg, Saket',
        city: 'New Delhi',
        state: 'Delhi',
        pincode: '110017',
        languages: ['English', 'Hindi'],
        latitude: 28.5245,
        longitude: 77.2066,
        slots: ['10:00 AM', '04:00 PM'],
    }),
    makeDoctor({
        id: 'doc-vja-ortho-1',
        userId: 'usr-8',
        name: 'Dr. Praveen Kumar',
        specialty: 'Orthopedics',
        qualification: 'MS Orthopedics',
        clinicName: 'Benz Circle Spine & Bone',
        clinicAddress: 'MG Road, Benz Circle',
        city: 'Vijayawada',
        state: 'Andhra Pradesh',
        pincode: '520010',
        languages: ['Telugu', 'English'],
        latitude: 16.5062,
        longitude: 80.6480,
        slots: ['09:00 AM', '05:00 PM'],
    }),
];

const INELIGIBLE_AND_DUPLICATE_DOCTORS = [
    // Exact duplicate of doc-hyd-cardio-1 to verify deduplication
    makeDoctor({
        id: 'doc-hyd-cardio-1',
        userId: 'usr-1',
        name: 'Dr. Arjun Reddy',
        specialty: 'Cardiology',
        qualification: 'MD, DM Cardiology',
        clinicName: 'Apollo Heart Care',
        clinicAddress: 'Road No 12, Banjara Hills',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500034',
        languages: ['English', 'Telugu', 'Hindi'],
        latitude: 17.4126,
        longitude: 78.4482,
    }),
    // Unapproved pending doctor (MUST NOT appear publicly)
    makeDoctor({
        id: 'doc-pending-1',
        userId: 'usr-9',
        name: 'Dr. Pending One',
        specialty: 'Cardiology',
        qualification: 'MD',
        clinicName: 'Pending Clinic',
        clinicAddress: 'Some Road',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500034',
        languages: ['English'],
        latitude: 17.4,
        longitude: 78.4,
        verificationStatus: 'PENDING_VERIFICATION',
        certificateReviewedBy: null,
    }),
    // Unapproved rejected doctor (MUST NOT appear publicly)
    makeDoctor({
        id: 'doc-rejected-1',
        userId: 'usr-10',
        name: 'Dr. Rejected Two',
        specialty: 'Neurology',
        qualification: 'DM',
        clinicName: 'Rejected Clinic',
        clinicAddress: 'Other Road',
        city: 'Mumbai',
        state: 'Maharashtra',
        pincode: '400050',
        languages: ['Hindi'],
        latitude: 19.0,
        longitude: 72.8,
        verificationStatus: 'REJECTED',
    }),
    // Deleted approved doctor (MUST NOT appear publicly)
    makeDoctor({
        id: 'doc-deleted-1',
        userId: 'usr-11',
        name: 'Dr. Deleted Account',
        specialty: 'Dentistry',
        qualification: 'BDS',
        clinicName: 'Closed Clinic',
        clinicAddress: 'Closed Street',
        city: 'Bengaluru',
        state: 'Karnataka',
        pincode: '560038',
        languages: ['English'],
        latitude: 12.97,
        longitude: 77.64,
        isDeleted: true,
        accountStatus: 'DELETED',
    }),
];

async function runTests() {
    const origDentistFind = Dentist.find;
    const origUserFind = User.find;
    const origAvailFindOne = DoctorAvailability.findOne;
    const origGetSchedule = DoctorAvailability.getSchedule;
    const origGetBlockedSlots = DoctorAvailability.getBlockedSlotsForDate;
    const origApptFind = Appointment.find;

    try {
        Dentist.find = async () => [...APPROVED_DOCTORS, ...INELIGIBLE_AND_DUPLICATE_DOCTORS];
        User.find = async () => [];
        DoctorAvailability.findOne = async ({ dentist_id, date }) => {
            if (date === '2026-12-15') {
                if (dentist_id === 'doc-hyd-cardio-1') {
                    return { dentist_id, date, is_blocked: true, available_slots: [] };
                }
                if (dentist_id === 'doc-hyd-cardio-2') {
                    return { dentist_id, date, is_blocked: false, available_slots: ['11:00 AM', '04:00 PM'] };
                }
                if (dentist_id === 'doc-blr-dent-1') {
                    return { dentist_id, date, is_blocked: false, available_slots: ['10:30 AM', '04:00 PM'] };
                }
            }
            return null;
        };
        DoctorAvailability.getSchedule = async () => null;
        DoctorAvailability.getBlockedSlotsForDate = async () => [];
        Appointment.find = async () => [];

        const callApi = async (query = {}, user = { id: 'pat-1', role: 'patient' }) => {
            const req = { query, user };
            const res = createMockRes();
            await clinicController.getAllDentists(req, res);
            assert.strictEqual(res.getStatus(), 200, `Expected 200 for query ${JSON.stringify(query)}`);
            return res.getBody();
        };

        // 1. Default listing returns ALL 8 eligible approved doctors (excludes pending, rejected, deleted, duplicates)
        const allRes = await callApi({});
        assert.strictEqual(allRes.count, 8, `Expected 8 eligible doctors by default, got ${allRes.count}`);
        assert.strictEqual(allRes.total, 8);
        assert.strictEqual(allRes.totalEligibleDoctors, 8);
        assert.strictEqual(allRes.hasMore, false);
        const ids = allRes.dentists.map(d => d.id);
        assert.strictEqual(new Set(ids).size, 8, 'Doctors must not be duplicated');
        assert(!ids.includes('doc-pending-1'), 'Pending doctor must be excluded');
        assert(!ids.includes('doc-rejected-1'), 'Rejected doctor must be excluded');
        assert(!ids.includes('doc-deleted-1'), 'Deleted doctor must be excluded');
        // No consultation fees exposed to patient
        for (const doc of allRes.dentists) {
            assert.strictEqual(doc.consultationFee, undefined, 'Consultation fee must not be returned to patients');
            assert.strictEqual(doc.consultation_fee, undefined, 'consultation_fee must not be returned to patients');
        }
        console.log('PASS 1: Default listing returns all 8 eligible doctors without duplicates, unapproved, deleted, or fees');

        // 2. Search across Name, Speciality, City, Clinic Name, Address, Pincode
        const searchByName = await callApi({ search: 'Meera' });
        assert.deepStrictEqual(searchByName.dentists.map(d => d.id), ['doc-blr-dent-1']);

        const searchByAddress = await callApi({ search: 'Banjara Hills' });
        assert.deepStrictEqual(searchByAddress.dentists.map(d => d.id), ['doc-hyd-cardio-1']);

        const searchByClinic = await callApi({ search: 'Bandra Skin' });
        assert.deepStrictEqual(searchByClinic.dentists.map(d => d.id), ['doc-mum-derm-1']);

        const searchByPincode = await callApi({ search: '520010' });
        assert.deepStrictEqual(searchByPincode.dentists.map(d => d.id), ['doc-vja-ortho-1']);

        const searchBySpec = await callApi({ search: 'Neurology' });
        assert.deepStrictEqual(searchBySpec.dentists.map(d => d.id), ['doc-hyd-neuro-1']);
        console.log('PASS 2: Search matches doctor name, speciality, city, clinic name, address, and pincode');

        // 3. Speciality filters
        const cardioRes = await callApi({ specialty: 'Cardiology' });
        assert.strictEqual(cardioRes.count, 3, 'Expected 3 cardiologists (2 Hyd + 1 Chennai)');
        const dentRes = await callApi({ specialty: 'Dentistry' });
        assert.deepStrictEqual(dentRes.dentists.map(d => d.id), ['doc-blr-dent-1']);
        const dermRes = await callApi({ specialty: 'Dermatology' });
        assert.deepStrictEqual(dermRes.dentists.map(d => d.id), ['doc-mum-derm-1']);
        console.log('PASS 3: Speciality filters return all matching doctors');

        // 4. City & Pincode filters across India (not restricted to Hyderabad)
        const blrRes = await callApi({ city: 'Bengaluru' });
        assert.deepStrictEqual(blrRes.dentists.map(d => d.id), ['doc-blr-dent-1']);
        const delRes = await callApi({ city: 'New Delhi' });
        assert.deepStrictEqual(delRes.dentists.map(d => d.id), ['doc-del-peds-1']);
        const pinRes = await callApi({ pincode: '600020' });
        assert.deepStrictEqual(pinRes.dentists.map(d => d.id), ['doc-chn-cardio-1']);
        console.log('PASS 4: India-wide City and Pincode filters work across cities');

        // 5. Language filters
        const teluguRes = await callApi({ languages: 'Telugu' });
        assert.strictEqual(teluguRes.count, 4, 'Expected 4 Telugu-speaking doctors (3 Hyd + 1 Vijayawada)');
        const tamilRes = await callApi({ language: 'Tamil' });
        assert.deepStrictEqual(tamilRes.dentists.map(d => d.id), ['doc-chn-cardio-1']);
        console.log('PASS 5: Language filters return all matching doctors');

        // 6. Date & Time Slot filters
        const dateSlotRes = await callApi({ date: '2026-12-15', timeSlot: '04:00 PM' });
        const dateSlotIds = dateSlotRes.dentists.map(d => d.id);
        assert(!dateSlotIds.includes('doc-hyd-cardio-1'), 'Blocked doctor on 2026-12-15 must be excluded');
        assert(dateSlotIds.includes('doc-hyd-cardio-2'), 'Available doctor with 04:00 PM slot must be included');
        assert(dateSlotIds.includes('doc-blr-dent-1'), 'Available doctor with 04:00 PM slot must be included');
        console.log('PASS 6: Available Date and Time Slot filters exclude blocked/non-matching doctors');

        // 7. Combined AND logic: City = Hyderabad + Speciality = Cardiology
        const combinedRes = await callApi({ city: 'Hyderabad', specialty: 'Cardiology' });
        assert.strictEqual(combinedRes.count, 2, 'Expected 2 Cardiologists in Hyderabad');
        assert.deepStrictEqual(
            combinedRes.dentists.map(d => d.id).sort(),
            ['doc-hyd-cardio-1', 'doc-hyd-cardio-2']
        );
        // Further narrow by language + pincode
        const tripleRes = await callApi({ city: 'Hyderabad', specialty: 'Cardiology', pincode: '500034', languages: 'Hindi' });
        assert.deepStrictEqual(tripleRes.dentists.map(d => d.id), ['doc-hyd-cardio-1']);
        console.log('PASS 7: Multiple combined filters work together using strict AND logic');

        // 8. Location-based nearby sorting using patient coordinates (India-wide)
        const nearBlrRes = await callApi({ patientLat: '12.9716', patientLng: '77.5946' });
        assert.strictEqual(nearBlrRes.count, 8);
        assert.strictEqual(nearBlrRes.dentists[0].id, 'doc-blr-dent-1', 'Nearest doctor to Bengaluru coords must be Bengaluru doctor');
        assert(typeof nearBlrRes.dentists[0].distanceKm === 'number' && nearBlrRes.dentists[0].distanceKm < 15);

        const nearMumRes = await callApi({ patientLat: '19.0760', patientLng: '72.8777' });
        assert.strictEqual(nearMumRes.dentists[0].id, 'doc-mum-derm-1', 'Nearest doctor to Mumbai coords must be Mumbai doctor');
        console.log('PASS 8: Coordinate-based nearby sorting ranks doctors accurately across India');

        // 9. Pagination without losing results or duplicating
        const p1 = await callApi({ page: '1', limit: '3' });
        const p2 = await callApi({ page: '2', limit: '3' });
        const p3 = await callApi({ page: '3', limit: '3' });
        assert.strictEqual(p1.count, 3);
        assert.strictEqual(p1.total, 8);
        assert.strictEqual(p1.hasMore, true);
        assert.strictEqual(p2.count, 3);
        assert.strictEqual(p2.hasMore, true);
        assert.strictEqual(p3.count, 2);
        assert.strictEqual(p3.hasMore, false);
        const combinedPagedIds = [
            ...p1.dentists.map(d => d.id),
            ...p2.dentists.map(d => d.id),
            ...p3.dentists.map(d => d.id),
        ];
        assert.strictEqual(combinedPagedIds.length, 8);
        assert.strictEqual(new Set(combinedPagedIds).size, 8, 'Paginated results must contain all 8 unique doctors');
        console.log('PASS 9: Pagination loads all 8 doctors across 3 pages cleanly with zero duplicates');

        console.log('\nALL 9 BACKEND FIND DOCTORS TESTS PASSED!');
    } finally {
        Dentist.find = origDentistFind;
        User.find = origUserFind;
        DoctorAvailability.findOne = origAvailFindOne;
        DoctorAvailability.getSchedule = origGetSchedule;
        DoctorAvailability.getBlockedSlotsForDate = origGetBlockedSlots;
        Appointment.find = origApptFind;
    }
}

runTests().catch((err) => {
    console.error('TEST FAILED:', err);
    process.exit(1);
});
