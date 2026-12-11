import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_activity_calendar_panel.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_data_export_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});

  late PatientProblemService service;

  Map<String, dynamic> buildDec10DayDetail({String? search, String? status}) {
    final hasSearch = search != null && search.trim().isNotEmpty;
    final matchAnu = !hasSearch || 'anu reddy'.contains(search.trim().toLowerCase());
    return {
      'success': true,
      'date': '2026-12-10',
      'summary': {
        'date': '2026-12-10',
        'totalActivities': matchAnu ? 6 : 0,
        'referralsTotal': matchAnu ? 1 : 0,
        'patientsRegistered': matchAnu ? 1 : 0,
        'patientsWithActivity': matchAnu ? 2 : 0,
        'patientsVisited': matchAnu ? 1 : 0,
        'doctorsActiveCount': matchAnu ? 2 : 0,
        'doctorsReceivingReferrals': matchAnu ? 1 : 0,
        'appointmentsTotal': matchAnu ? 3 : 0,
        'appointmentsCompleted': matchAnu ? 1 : 0,
        'appointmentsPending': matchAnu ? 1 : 0,
        'appointmentsCancelled': matchAnu ? 1 : 0,
        'completedVisitsCount': matchAnu ? 1 : 0,
        'otherActivitiesCount': matchAnu ? 2 : 0,
      },
      'referrals': matchAnu
          ? [
              {
                'id': 'ref-10-a',
                'referralCode': 'REF-10A',
                'patientId': 'pat-1',
                'patientName': 'Anu Reddy',
                'patientPhone': '+91 9876543210',
                'referredByName': 'Ravi Kumar',
                'referredByRole': 'Patient',
                'assignedDoctorId': 'doc-1',
                'assignedDoctorName': 'Dr. Priya Rao',
                'clinicName': 'Apex Dental & Care',
                'status': 'Pending',
                'createdDateTime': '2026-12-10 11:00 AM',
              },
            ]
          : const [],
      'patients': {
        'registeredCount': matchAnu ? 1 : 0,
        'visitedCount': matchAnu ? 1 : 0,
        'items': matchAnu
            ? [
                {
                  'patientId': 'pat-1',
                  'name': 'Anu Reddy',
                  'phone': '+91 9876543210',
                  'city': 'Hyderabad',
                  'registeredOnDate': true,
                  'registeredTime': '10:00 AM',
                  'referralsCount': 1,
                  'appointmentsCount': 2,
                  'completedVisitsCount': 1,
                  'visitDoctors': ['Dr. Priya Rao'],
                  'latestVisitStatus': 'Completed Visit',
                },
              ]
            : const [],
      },
      'doctors': matchAnu
          ? [
              {
                'doctorId': 'doc-1',
                'userId': 'usr-doc-1',
                'name': 'Dr. Priya Rao',
                'specialty': 'Cardiology',
                'qualification': 'MBBS, MD',
                'clinicName': 'Apex Dental & Care',
                'clinicPhone': '+91 9111100001',
                'referralsReceivedCount': 1,
                'appointmentsCount': 2,
                'completedVisitsCount': 1,
                'assignedPatients': [
                  {'patientId': 'pat-1', 'name': 'Anu Reddy', 'source': 'Appointment', 'status': 'Completed Visit'},
                ],
              },
            ]
          : const [],
      'appointmentsAndVisits': {
        'totals': {
          'scheduled': matchAnu ? 3 : 0,
          'completed': matchAnu ? 1 : 0,
          'pending': matchAnu ? 1 : 0,
          'cancelled': matchAnu ? 1 : 0,
          'completedVisits': matchAnu ? 1 : 0,
        },
        'items': matchAnu
            ? [
                {
                  'id': 'appt-10-completed',
                  'patientId': 'pat-1',
                  'patientName': 'Anu Reddy',
                  'patientPhone': '+91 9876543210',
                  'doctorId': 'doc-1',
                  'doctorName': 'Dr. Priya Rao',
                  'clinicName': 'Apex Dental & Care',
                  'date': '2026-12-10',
                  'timeSlot': '10:00 AM',
                  'consultationType': 'In-Person',
                  'treatment': 'Cardiac Checkup',
                  'status': 'COMPLETED',
                  'statusCategory': 'Completed',
                  'visitStatus': 'Completed Visit',
                  'isCompletedVisit': true,
                },
                {
                  'id': 'appt-10-pending',
                  'patientId': 'pat-2',
                  'patientName': 'Ravi Kumar',
                  'doctorId': 'doc-2',
                  'doctorName': 'Dr. Vikram Sen',
                  'clinicName': 'Lotus Heart Hospital',
                  'date': '2026-12-10',
                  'timeSlot': '02:00 PM',
                  'consultationType': 'Online',
                  'status': 'CONFIRMED',
                  'statusCategory': 'Pending',
                  'visitStatus': 'Confirmed Appointment',
                  'isCompletedVisit': false,
                },
              ]
            : const [],
      },
      'otherActivities': matchAnu
          ? [
              {
                'id': 'pat-reg-pat-1',
                'eventType': 'PATIENT_REGISTERED',
                'category': 'Registration',
                'title': 'Patient Registered: Anu Reddy',
                'description': '+91 9876543210 • Hyderabad',
                'entityId': 'pat-1',
                'entityType': 'patient',
                'status': 'ACTIVE',
                'timeDisplay': '10:00 AM',
              },
            ]
          : const [],
    };
  }

  Map<String, dynamic> buildEmptyDayDetail(String date) => {
        'success': true,
        'date': date,
        'summary': {
          'date': date,
          'totalActivities': 0,
          'referralsTotal': 0,
          'patientsRegistered': 0,
          'patientsWithActivity': 0,
          'patientsVisited': 0,
          'doctorsActiveCount': 0,
          'appointmentsTotal': 0,
          'appointmentsCompleted': 0,
          'appointmentsPending': 0,
          'appointmentsCancelled': 0,
          'completedVisitsCount': 0,
          'otherActivitiesCount': 0,
        },
        'referrals': const [],
        'patients': {'registeredCount': 0, 'visitedCount': 0, 'items': const []},
        'doctors': const [],
        'appointmentsAndVisits': {
          'totals': {'scheduled': 0, 'completed': 0, 'pending': 0, 'cancelled': 0, 'completedVisits': 0},
          'items': const [],
        },
        'otherActivities': const [],
      };

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
  });

  tearDown(() {
    ApiService.debugFetchAdminActivityCalendarMonthOverride = null;
    ApiService.debugFetchAdminActivityCalendarDayOverride = null;
    ApiService.debugFetchAdminDataExportPreviewOverride = null;
    ApiService.debugDownloadAdminDataExportOverride = null;
  });

  group('Admin Activity Calendar — Daily Quick Review', () {
    testWidgets('1. Highlights active dates, switches dates inline without leaving calendar, shows empty state, opens details sheet, responsive 360px & 1280px', (tester) async {
      final fetchedMonths = <String>[];
      ApiService.debugFetchAdminActivityCalendarMonthOverride = ({
        required String month,
        String? date,
        String? search,
        String? status,
        bool includeDay = true,
      }) async {
        fetchedMonths.add(month);
        return {
          'success': true,
          'today': '2026-12-10',
          'month': month,
          'selectedDate': date ?? '2026-12-10',
          'monthlyTotals': {
            'activeDays': 2,
            'totalActivities': 8,
            'referrals': 2,
            'appointments': 3,
            'completedVisits': 1,
            'registrations': 2,
          },
          'days': {
            '2026-12-10': {
              'date': '2026-12-10',
              'hasActivity': true,
              'totalActivities': 6,
              'referralsCount': 1,
              'appointmentsCount': 3,
              'completedVisitsCount': 1,
              'patientRegistrationsCount': 1,
            },
            '2026-12-05': {
              'date': '2026-12-05',
              'hasActivity': true,
              'totalActivities': 2,
              'referralsCount': 1,
              'appointmentsCount': 0,
              'completedVisitsCount': 0,
              'patientRegistrationsCount': 1,
            },
          },
          'dayDetail': date == '2026-12-10' ? buildDec10DayDetail(search: search, status: status) : buildEmptyDayDetail(date ?? '2026-12-01'),
        };
      };

      ApiService.debugFetchAdminActivityCalendarDayOverride = ({
        required String date,
        String? search,
        String? status,
      }) async {
        if (date == '2026-12-10') return buildDec10DayDetail(search: search, status: status);
        return buildEmptyDayDetail(date);
      };

      for (final viewport in const [Size(1280, 900), Size(360, 800)]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: AdminActivityCalendarPanel(
                  problemService: service,
                  initialDateYmd: '2026-12-10',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Activity Calendar — Daily Overview'), findsOneWidget);
        expect(find.text('December 2026'), findsOneWidget);
        expect(find.text('A. Referral Overview'), findsOneWidget);
        expect(find.text('D. Appointment & Visit Overview'), findsOneWidget);
        expect(find.textContaining('REF-10A'), findsOneWidget);
        expect(find.text('Completed Visit'), findsWidgets);
        expect(find.text('Confirmed Appointment'), findsWidgets);

        // Select an empty date inline (calendar stays mounted!)
        await tester.ensureVisible(find.byKey(const Key('admin_activity_cal_day_2026-12-20')));
        await tester.tap(find.byKey(const Key('admin_activity_cal_day_2026-12-20')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('admin_activity_cal_empty_state')), findsOneWidget);
        expect(find.text('December 2026'), findsOneWidget);

        // Switch back to Dec 10 and tap an appointment to open details sheet
        await tester.ensureVisible(find.byKey(const Key('admin_activity_cal_day_2026-12-10')));
        await tester.tap(find.byKey(const Key('admin_activity_cal_day_2026-12-10')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('cal_appt_appt-10-completed')));
        await tester.tap(find.byKey(const Key('cal_appt_appt-10-completed')));
        await tester.pumpAndSettle();
        expect(find.text('Appointment & Visit Details'), findsOneWidget);
        Navigator.of(tester.element(find.text('Appointment & Visit Details'))).pop();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      }

      // Navigate Previous Month
      await tester.ensureVisible(find.byKey(const Key('admin_activity_cal_prev_month')));
      await tester.tap(find.byKey(const Key('admin_activity_cal_prev_month')));
      await tester.pumpAndSettle();
      expect(fetchedMonths.contains('2026-11'), isTrue);
    });
  });

  group('Admin Complete Data Export Panel', () {
    testWidgets('2. Supports category/filter selection, live record count, Excel/CSV/PDF downloads, duplicate-click lock & 403 error handling', (tester) async {
      final downloadedCalls = <Map<String, dynamic>>[];
      final savedFiles = <Map<String, dynamic>>[];
      Completer<Map<String, dynamic>>? pendingDownload;

      ApiService.debugFetchAdminDataExportPreviewOverride = ({
        required String category,
        String? fromDate,
        String? toDate,
        String? status,
        String? doctorId,
        String? clinicId,
      }) async {
        final count = category == 'appointments' ? 14 : (category == 'consultations_visits' ? 6 : 25);
        return {
          'success': true,
          'category': category,
          'categoryLabel': category,
          'description': 'Filtered dataset for $category',
          'totalRecords': count,
          'columns': [
            {'key': 'id', 'label': 'ID'},
            {'key': 'name', 'label': 'Name'},
          ],
          'filterOptions': {
            'doctors': [
              {'id': 'doc-1', 'name': 'Dr. Priya Rao'},
            ],
            'clinics': [
              {'id': 'cln-1', 'name': 'Apex Dental & Care'},
            ],
          },
        };
      };

      ApiService.debugDownloadAdminDataExportOverride = ({
        required String category,
        required String format,
        String? fromDate,
        String? toDate,
        String? status,
        String? doctorId,
        String? clinicId,
      }) async {
        downloadedCalls.add({'category': category, 'format': format});
        if (pendingDownload != null) {
          return pendingDownload.future;
        }
        if (format == 'pdf' && category == 'sub_admins') {
          return {'success': false, 'statusCode': 403, 'message': 'Access Denied: Only the Primary Main Admin is authorized.'};
        }
        return {
          'success': true,
          'bytes': Uint8List.fromList([80, 75, 3, 4, 1, 2, 3]),
          'fileName': 'gs_health_${category}_20261211.$format',
          'mimeType': format == 'xlsx'
              ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
              : (format == 'pdf' ? 'application/pdf' : 'text/csv; charset=utf-8'),
          'recordCount': category == 'appointments' ? 14 : 25,
        };
      };

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: AdminDataExportPanel(
                problemService: service,
                onSaveFileOverride: ({required bytes, required fileName, required mimeType}) async {
                  savedFiles.add({'fileName': fileName, 'mimeType': mimeType, 'length': bytes.length});
                  return true;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Data Export — Download Reports'), findsOneWidget);
      expect(find.text('25 matching records'), findsOneWidget);

      // Switch category to Appointments -> count updates to 14
      await tester.tap(find.byKey(const Key('admin_export_cat_appointments')));
      await tester.pumpAndSettle();
      expect(find.text('14 matching records'), findsOneWidget);

      // Duplicate download lock check while Excel download is in-flight
      pendingDownload = Completer<Map<String, dynamic>>();
      await tester.ensureVisible(find.byKey(const Key('admin_export_download_xlsx_btn')));
      await tester.tap(find.byKey(const Key('admin_export_download_xlsx_btn')));
      await tester.pump();
      // Second tap while busy must be ignored
      await tester.tap(find.byKey(const Key('admin_export_download_csv_btn')));
      await tester.pump();
      expect(downloadedCalls.length, 1);

      pendingDownload.complete({
        'success': true,
        'bytes': Uint8List.fromList([80, 75, 3, 4]),
        'fileName': 'gs_health_appointments_20261211.xlsx',
        'mimeType': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'recordCount': 14,
      });
      pendingDownload = null;
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('admin_export_success_alert')), findsOneWidget);
      expect(find.textContaining('14 exported records'), findsOneWidget);
      expect(savedFiles.last['fileName'], 'gs_health_appointments_20261211.xlsx');

      // CSV download (dismiss floating snackbar first so it does not cover the button)
      ScaffoldMessenger.of(tester.element(find.byType(AdminDataExportPanel))).hideCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('admin_export_download_csv_btn')));
      await tester.tap(find.byKey(const Key('admin_export_download_csv_btn')));
      await tester.pumpAndSettle();
      expect(savedFiles.last['fileName'], 'gs_health_appointments_20261211.csv');

      // PDF 403 error display check
      ScaffoldMessenger.of(tester.element(find.byType(AdminDataExportPanel))).hideCurrentSnackBar();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('admin_export_cat_sub_admins')));
      await tester.tap(find.byKey(const Key('admin_export_cat_sub_admins')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('admin_export_download_pdf_btn')));
      await tester.tap(find.byKey(const Key('admin_export_download_pdf_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin_export_error_alert')), findsOneWidget);
      expect(find.textContaining('Primary Main Admin'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Mobile 360px layout check with zero RenderFlex overflow
      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
