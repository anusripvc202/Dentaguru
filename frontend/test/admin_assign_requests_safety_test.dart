import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_admin_overview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugHttpClient = null;
    ApiService.debugFetchAdminProblemRequestsOverride = null;
  });

  tearDown(() {
    ApiService.debugHttpClient = null;
    ApiService.debugFetchAdminProblemRequestsOverride = null;
    PatientProblemService().setAdminMode(false);
  });

  DoctorModel sampleDoctor({
    String id = 'doc-uuid-1',
    String name = 'Dr. Asha',
    String status = 'Available',
    String verificationStatus = 'APPROVED',
  }) {
    return DoctorModel(
      id: id,
      name: name,
      specialty: 'Cardiology',
      qualification: 'MD',
      experienceYears: 8,
      rating: 4.8,
      reviewCount: 25,
      clinicName: 'GS Health Heart Care',
      phone: '+91 9876543210',
      email: 'asha@gshealth.in',
      status: status,
      nextAvailableSlots: const ['10:00 AM'],
      consultationFee: '₹500',
      verificationStatus: verificationStatus,
    );
  }

  PatientConsultationRequest sampleRequest({
    required String id,
    String patientId = 'pat-uuid-1',
    String patientName = 'Ravi Kumar',
    String category = 'Cardiology Consultation',
    String status = 'Pending Admin Review',
    String? assignedDoctorId,
    String? assignedDoctorName,
  }) {
    return PatientConsultationRequest(
      id: id,
      patientId: patientId,
      patientName: patientName,
      patientPhone: '9000011111',
      problemCategory: category,
      problemDescription: 'Chest discomfort',
      symptoms: 'Shortness of breath',
      preferredLocation: 'Hyderabad',
      severity: 'Moderate',
      submittedAt: DateTime(2026, 12, 15, 10, 0),
      status: status,
      assignedDoctorId: assignedDoctorId,
      assignedDoctorName: assignedDoctorName,
    );
  }

  test('1. assignDoctorToRequest never mutates local state or reports success when backend rejects (409/500)', () async {
    final service = PatientProblemService();
    ApiService.debugFetchAdminProblemRequestsOverride = ({String? status}) async => [
          {
            'id': 'req-locked-1',
            'patient_id': 'pat-uuid-1',
            'patientName': 'Ravi Kumar',
            'patientPhone': '9000011111',
            'problem_category': 'Cardiology Consultation',
            'problem_description': 'Chest discomfort',
            'status': 'PENDING_ADMIN_REVIEW',
          },
        ];
    service.setAdminMode(true);
    await service.syncProblemRequestsFromApi();
    final beforeStatus = service.requests.firstWhere((r) => r.id == 'req-locked-1').status;

    String? capturedPath;
    ApiService.debugHttpClient = MockClient((request) async {
      capturedPath = request.url.path;
      return http.Response(
        jsonEncode({
          'success': false,
          'code': 'CONCURRENT_ASSIGNMENT_CONFLICT',
          'message': 'This request was already assigned by another administrator.',
        }),
        409,
      );
    });

    final res = await service.assignDoctorToRequest(
      requestId: 'req-locked-1',
      doctor: sampleDoctor(),
      adminNotes: 'Assigning cardiologist',
    );

    expect(capturedPath, contains('/problem-requests/req-locked-1/suggest-dentist'));
    expect(res['success'], isFalse);
    expect(res['statusCode'], 409);
    expect(res['code'], 'CONCURRENT_ASSIGNMENT_CONFLICT');
    // Local request must NOT have been optimistically overwritten to Doctor Assigned
    final localReq = service.requests.firstWhere((r) => r.id == 'req-locked-1');
    expect(localReq.status, beforeStatus);
    expect(localReq.status, isNot('Doctor Assigned'));
    expect((localReq.assignedDoctorId ?? '').trim(), isEmpty);
    expect((localReq.assignedDoctorName ?? '').trim(), isEmpty);
  });

  test('2. assignDoctorToRequest confirms success ONLY after backend 200 and forwards confirmUnavailable', () async {
    final service = PatientProblemService();
    var serverAssigned = false;
    ApiService.debugFetchAdminProblemRequestsOverride = ({String? status}) async => [
          {
            'id': 'req-ok-1',
            'patient_id': 'pat-uuid-1',
            'patientName': 'Ravi Kumar',
            'patientPhone': '9000011111',
            'problem_category': 'Cardiology Consultation',
            'problem_description': 'Chest discomfort',
            'status': serverAssigned ? 'DENTIST_ASSIGNED' : 'PENDING_ADMIN_REVIEW',
            if (serverAssigned) 'suggested_dentist_id': 'doc-uuid-1',
            if (serverAssigned) 'assigned_doctor_name': 'Dr. Asha',
          },
        ];
    service.setAdminMode(true);
    await service.syncProblemRequestsFromApi();

    Map<String, dynamic>? sentBody;
    ApiService.debugHttpClient = MockClient((request) async {
      sentBody = jsonDecode(request.body) as Map<String, dynamic>;
      serverAssigned = true;
      return http.Response(
        jsonEncode({
          'success': true,
          'message': 'Doctor details successfully suggested to patient.',
          'request': {
            'id': 'req-ok-1',
            'status': 'DENTIST_ASSIGNED',
            'suggested_dentist_id': 'doc-uuid-1',
          },
        }),
        200,
      );
    });

    final res = await service.assignDoctorToRequest(
      requestId: 'req-ok-1',
      doctor: sampleDoctor(status: 'Unavailable'),
      adminNotes: 'Urgent assignment',
      confirmUnavailable: true,
    );

    expect(res['success'], isTrue);
    expect(sentBody?['confirmUnavailable'], isTrue);
    expect(sentBody?['dentistId'], 'doc-uuid-1');
    final localReq = service.requests.firstWhere((r) => r.id == 'req-ok-1');
    expect(localReq.status, 'Doctor Assigned');
    expect(localReq.assignedDoctorId, 'doc-uuid-1');
    expect(localReq.assignedDoctorName, 'Dr. Asha');
  });

  test('3. waitingConsultationRequests deduplicates strictly by UUID and includes coordinator escalations awaiting doctor', () {
    final r1 = sampleRequest(
      id: 'uuid-1',
      patientId: 'pat-1',
      category: 'General Dentistry',
      status: 'Pending Admin Review',
    );
    // Second distinct request from SAME patient & SAME category must NOT be dropped!
    final r2 = sampleRequest(
      id: 'uuid-2',
      patientId: 'pat-1',
      category: 'General Dentistry',
      status: 'Submitted',
    );
    // Exact duplicate UUID should be deduplicated
    final r2Dup = sampleRequest(
      id: 'uuid-2',
      patientId: 'pat-1',
      category: 'General Dentistry',
      status: 'Submitted',
    );
    // Coordinator escalation statuses with no doctor assigned MUST be included
    final r3CoordAssigned = sampleRequest(
      id: 'uuid-3',
      patientId: 'pat-2',
      category: 'Cardiology',
      status: 'Assigned',
    );
    final r4CoordContacting = sampleRequest(
      id: 'uuid-4',
      patientId: 'pat-3',
      category: 'Dermatology',
      status: 'Contacting Patient',
    );
    // Already assigned to a doctor -> must NOT be counted as awaiting
    final r5AlreadyAssigned = sampleRequest(
      id: 'uuid-5',
      patientId: 'pat-4',
      category: 'Cardiology',
      status: 'Doctor Assigned',
      assignedDoctorId: 'doc-uuid-1',
      assignedDoctorName: 'Dr. Asha',
    );

    final waiting = waitingConsultationRequests([
      r1,
      r2,
      r2Dup,
      r3CoordAssigned,
      r4CoordContacting,
      r5AlreadyAssigned,
    ]);

    expect(waiting.map((r) => r.id).toList(), ['uuid-1', 'uuid-2', 'uuid-3', 'uuid-4']);
  });
}
