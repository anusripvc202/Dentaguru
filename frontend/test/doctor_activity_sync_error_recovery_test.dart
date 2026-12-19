import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;

  final testDoctor = DoctorModel(
    id: 'doc-sync-1',
    userId: 'doc-u-sync-1',
    name: 'Dr. Sync Test',
    specialty: 'General Dentistry',
    qualification: 'BDS',
    experienceYears: 7,
    rating: 4.8,
    reviewCount: 10,
    clinicName: 'Raghu Hospital',
    phone: '9849944530',
    email: 'syncdoc@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    service = PatientProblemService();
    service.setDentistMode(true);
    service.currentDoctor = testDoctor;
    ApiService.debugFetchDentistAssignedRequestsOverride = null;
  });

  tearDown(() {
    ApiService.debugFetchDentistAssignedRequestsOverride = null;
  });

  test('1. Network failure shows cached activity error without wiping cached records, and retry success clears error immediately', () async {
    // First seed one fresh request
    ApiService.debugFetchDentistAssignedRequestsOverride = ({
      String? dentistId,
      String? dentistName,
    }) async =>
        {
          'success': true,
          'statusCode': 200,
          'requests': [
            {
              'id': 'req-100',
              'patient_id': 'pat-1',
              'patientName': 'Raju',
              'patientPhone': '9885522006',
              'problem_category': 'In-Person - Acne',
              'problem_description': 'Consultation record',
              'status': 'DENTIST_ASSIGNED',
              'suggested_dentist_id': 'doc-sync-1',
            },
          ],
        };

    await service.syncDentistAssignedRequestsFromApi('doc-sync-1');
    expect(service.doctorActivitySyncError, isNull);
    expect(service.dentistAssignedRequests.length, 1);

    // Simulate temporary network error
    ApiService.debugFetchDentistAssignedRequestsOverride = ({
      String? dentistId,
      String? dentistName,
    }) async =>
        {
          'success': false,
          'message': 'Network unreachable',
        };

    await service.syncDentistAssignedRequestsFromApi('doc-sync-1');
    expect(service.doctorActivitySyncError, equals('Unable to reach server. Showing cached activity.'));
    // Cached request must be preserved
    expect(service.dentistAssignedRequests.length, 1);

    // Simulate Retry succeeding with fresh data
    ApiService.debugFetchDentistAssignedRequestsOverride = ({
      String? dentistId,
      String? dentistName,
    }) async =>
        {
          'success': true,
          'statusCode': 200,
          'requests': [
            {
              'id': 'req-100',
              'patient_id': 'pat-1',
              'patientName': 'Raju',
              'patientPhone': '9885522006',
              'problem_category': 'In-Person - Acne',
              'problem_description': 'Fresh server update',
              'status': 'DENTIST_ASSIGNED',
              'suggested_dentist_id': 'doc-sync-1',
            },
          ],
        };

    await service.syncDentistAssignedRequestsFromApi('doc-sync-1');
    expect(service.doctorActivitySyncError, isNull);
    expect(service.dentistAssignedRequests.length, 1);
    expect(service.dentistAssignedRequests.first.problemDescription, equals('Fresh server update'));
  });

  test('2. HTTP 401 and 403 surface accurate errors instead of falsely blaming server reachability', () async {
    ApiService.debugFetchDentistAssignedRequestsOverride = ({
      String? dentistId,
      String? dentistName,
    }) async =>
        {
          'success': false,
          'statusCode': 401,
          'message': 'Invalid or expired token',
        };

    await service.syncDentistAssignedRequestsFromApi('doc-sync-1');
    expect(service.doctorActivitySyncError, contains('Session expired'));

    ApiService.debugFetchDentistAssignedRequestsOverride = ({
      String? dentistId,
      String? dentistName,
    }) async =>
        {
          'success': false,
          'statusCode': 403,
          'message': 'Access denied',
        };

    await service.syncDentistAssignedRequestsFromApi('doc-sync-1');
    expect(service.doctorActivitySyncError, contains('Unable to load assigned activity'));

    ApiService.debugFetchDentistAssignedRequestsOverride = ({
      String? dentistId,
      String? dentistName,
    }) async =>
        {
          'success': false,
          'statusCode': 503,
          'message': 'Service unavailable',
        };

    await service.syncDentistAssignedRequestsFromApi('doc-sync-1');
    expect(service.doctorActivitySyncError, contains('Server error'));
  });
}
