import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_activity_calendar_panel.dart';
import 'package:dentaguru/features/admin_web/admin_web_portal_scope.dart';
import 'package:dentaguru/features/admin_web/presentation/widgets/admin_web_activity_calendar_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});

  late PatientProblemService service;

  Map<String, dynamic> buildMockDayDetail(String date, {bool populated = true}) {
    if (!populated) {
      return {
        'success': true,
        'date': date,
        'summary': {
          'date': date,
          'totalActivities': 0,
          'referralsTotal': 0,
          'patientsRegistered': 0,
          'doctorsActiveCount': 0,
          'appointmentsTotal': 0,
          'completedVisitsCount': 0,
          'otherActivitiesCount': 0,
        },
        'referrals': const [],
        'patients': {'registeredCount': 0, 'visitedCount': 0, 'items': const []},
        'doctors': const [],
        'appointmentsAndVisits': {
          'totals': {
            'scheduled': 0,
            'completed': 0,
            'pending': 0,
            'cancelled': 0,
            'completedVisits': 0,
          },
          'items': const [],
        },
        'otherActivities': const [],
      };
    }

    return {
      'success': true,
      'date': date,
      'summary': {
        'date': date,
        'totalActivities': 6,
        'referralsTotal': 2,
        'patientsRegistered': 1,
        'doctorsActiveCount': 2,
        'appointmentsTotal': 2,
        'completedVisitsCount': 1,
        'otherActivitiesCount': 1,
      },
      'referrals': [
        {
          'id': 'ref-11-a',
          'referralCode': 'REF-11A',
          'patientId': 'pat-1',
          'patientName': 'Anu Reddy',
          'patientPhone': '+91 9876543210',
          'referredByName': 'Ravi Kumar',
          'referredByRole': 'Patient',
          'assignedDoctorName': 'Dr. Priya Rao',
          'clinicName': 'Apex Dental & Care',
          'status': 'Pending',
          'createdDateTime': '$date 11:00 AM',
        },
      ],
      'patients': {
        'registeredCount': 1,
        'visitedCount': 1,
        'items': [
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
            'latestVisitStatus': 'Completed Visit',
          },
        ],
      },
      'doctors': [
        {
          'doctorId': 'doc-1',
          'userId': 'usr-doc-1',
          'name': 'Dr. Priya Rao',
          'specialty': 'Cardiology',
          'qualification': 'MBBS, MD',
          'clinicName': 'Apex Dental & Care',
          'clinicPhone': '+91 9111100001',
          'referralsReceivedCount': 2,
          'appointmentsCount': 2,
          'completedVisitsCount': 1,
        },
      ],
      'appointmentsAndVisits': {
        'totals': {
          'scheduled': 2,
          'completed': 1,
          'pending': 1,
          'cancelled': 0,
          'completedVisits': 1,
        },
        'items': [
          {
            'id': 'appt-11-1',
            'patientId': 'pat-1',
            'patientName': 'Anu Reddy',
            'doctorName': 'Dr. Priya Rao',
            'clinicName': 'Apex Dental & Care',
            'date': date,
            'timeSlot': '10:00 AM',
            'consultationType': 'In-Person',
            'status': 'COMPLETED',
            'visitStatus': 'Completed Visit',
            'isCompletedVisit': true,
          },
        ],
      },
      'otherActivities': [
        {
          'id': 'ev-11-1',
          'category': 'Registration',
          'title': 'Patient Registered: Anu Reddy',
          'description': '+91 9876543210 • Hyderabad',
          'entityType': 'patient',
          'entityId': 'pat-1',
          'status': 'ACTIVE',
          'timeDisplay': '10:00 AM',
        },
      ],
    };
  }

  Map<String, dynamic> buildMockMonthPayload(String month, String selectedDate) {
    return {
      'success': true,
      'today': '2026-12-11',
      'month': month,
      'monthlyTotals': {
        'activeDays': 4,
        'referrals': 9,
        'appointments': 12,
        'completedVisits': 7,
        'registrations': 5,
      },
      'days': {
        '$month-04': {
          'hasActivity': true,
          'totalActivities': 3,
          'referralsCount': 2,
          'appointmentsCount': 1,
          'completedVisitsCount': 0,
          'patientRegistrationsCount': 0,
        },
        '$month-11': {
          'hasActivity': true,
          'totalActivities': 6,
          'referralsCount': 2,
          'appointmentsCount': 2,
          'completedVisitsCount': 1,
          'patientRegistrationsCount': 1,
        },
        '$month-15': {
          'hasActivity': true,
          'totalActivities': 2,
          'referralsCount': 0,
          'appointmentsCount': 1,
          'completedVisitsCount': 1,
          'patientRegistrationsCount': 0,
        },
      },
      'dayDetail': buildMockDayDetail(
        selectedDate,
        populated: selectedDate.endsWith('-11') || selectedDate.endsWith('-04'),
      ),
    };
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
  });

  tearDown(() {
    ApiService.debugFetchAdminActivityCalendarMonthOverride = null;
    ApiService.debugFetchAdminActivityCalendarDayOverride = null;
  });

  testWidgets(
      '1. Compact Admin Web Activity Calendar renders cleanly with bounded width/height across 1366, 1440, 1920, and 768px',
      (tester) async {
    ApiService.debugFetchAdminActivityCalendarMonthOverride = ({
      required String month,
      String? date,
      String? search,
      String? status,
      bool includeDay = true,
    }) async =>
        buildMockMonthPayload(month, date ?? '2026-12-11');

    ApiService.debugFetchAdminActivityCalendarDayOverride = ({
      required String date,
      String? search,
      String? status,
    }) async =>
        buildMockDayDetail(date, populated: date == '2026-12-11');

    final sizes = <Size>[
      const Size(1366, 768),
      const Size(1440, 900),
      const Size(1920, 1080),
      const Size(768, 1024),
    ];

    for (final size in sizes) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ProviderScope(
          child: AdminWebPortalScope(
            child: MaterialApp(
              home: Scaffold(
                backgroundColor: const Color(0xFFF4F7FB),
                body: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1380),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: AdminWebActivityCalendarPanel(
                        problemService: service,
                        initialDateYmd: '2026-12-11',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero layout overflow errors
      expect(tester.takeException(), isNull, reason: 'No overflow at $size');

      // Calendar card is compact and centered (maxWidth <= 685, height <= 470)
      final calCardFinder =
          find.byKey(const Key('admin_web_activity_calendar_card'));
      expect(calCardFinder, findsOneWidget);
      final calCardSize = tester.getSize(calCardFinder);
      expect(calCardSize.width, lessThanOrEqualTo(685),
          reason: 'Calendar width compact at $size');
      expect(calCardSize.height, lessThanOrEqualTo(470),
          reason: 'Calendar height compact at $size');

      // Day cell is compact fixed height (~48px, never stretched)
      final day11Finder =
          find.byKey(const Key('admin_activity_cal_day_2026-12-11'));
      expect(day11Finder, findsOneWidget);
      final day11Size = tester.getSize(day11Finder);
      expect(day11Size.height, lessThanOrEqualTo(52),
          reason: 'Day cell height compact at $size');
      expect(day11Size.height, greaterThanOrEqualTo(42),
          reason: 'Day cell height readable at $size');

      // Daily Quick Review appears BELOW the calendar
      final dailyFinder =
          find.byKey(const Key('admin_activity_cal_daily_panel'));
      expect(dailyFinder, findsOneWidget);
      final calBottom = tester.getBottomLeft(calCardFinder).dy;
      final dailyTop = tester.getTopLeft(dailyFinder).dy;
      expect(dailyTop, greaterThanOrEqualTo(calBottom),
          reason: 'Daily Quick Review renders below calendar at $size');

      // All 7 weekday headers visible
      for (final w in const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']) {
        expect(find.text(w), findsOneWidget);
      }
      // Monthly summary totals + Daily Quick Review DataTables rendered
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('Daily Quick Review — 11 December 2026'), findsOneWidget);
      expect(find.text('Anu Reddy'), findsWidgets);
    }

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });

  testWidgets(
      '2. Date selection, Previous/Next Month navigation, and Today shortcut preserve exact API behavior',
      (tester) async {
    final fetchedMonths = <String>[];
    final fetchedDays = <String>[];

    ApiService.debugFetchAdminActivityCalendarMonthOverride = ({
      required String month,
      String? date,
      String? search,
      String? status,
      bool includeDay = true,
    }) async {
      fetchedMonths.add(month);
      return buildMockMonthPayload(month, date ?? '$month-01');
    };

    ApiService.debugFetchAdminActivityCalendarDayOverride = ({
      required String date,
      String? search,
      String? status,
    }) async {
      fetchedDays.add(date);
      return buildMockDayDetail(date, populated: date.endsWith('-04'));
    };

    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        child: AdminWebPortalScope(
          child: MaterialApp(
            home: Scaffold(
              body: AdminWebActivityCalendarPanel(
                problemService: service,
                initialDateYmd: '2026-12-11',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fetchedMonths, contains('2026-12'));
    expect(find.text('Daily Quick Review — 11 December 2026'), findsOneWidget);

    // Select another date with activity (Dec 4)
    await tester.tap(find.byKey(const Key('admin_activity_cal_day_2026-12-04')));
    await tester.pumpAndSettle();
    expect(fetchedDays, contains('2026-12-04'));
    expect(find.text('Daily Quick Review — 4 December 2026'), findsOneWidget);

    // Select an empty date (Dec 12)
    await tester.tap(find.byKey(const Key('admin_activity_cal_day_2026-12-12')));
    await tester.pumpAndSettle();
    expect(fetchedDays, contains('2026-12-12'));
    expect(find.byKey(const Key('admin_activity_cal_empty_state')),
        findsOneWidget);

    // Next Month -> January 2027
    await tester.tap(find.byKey(const Key('admin_activity_cal_next_month')));
    await tester.pumpAndSettle();
    expect(fetchedMonths, contains('2027-01'));
    expect(find.text('January 2027'), findsOneWidget);

    // Previous Month -> December 2026
    await tester.tap(find.byKey(const Key('admin_activity_cal_prev_month')));
    await tester.pumpAndSettle();
    expect(find.text('December 2026'), findsOneWidget);

    // Today shortcut -> returns to 2026-12-11
    await tester.tap(find.byKey(const Key('admin_activity_cal_today_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Daily Quick Review — 11 December 2026'), findsOneWidget);
  });

  testWidgets(
      '3. Mobile AdminActivityCalendarPanel remains completely independent outside AdminWebPortalScope',
      (tester) async {
    ApiService.debugFetchAdminActivityCalendarMonthOverride = ({
      required String month,
      String? date,
      String? search,
      String? status,
      bool includeDay = true,
    }) async =>
        buildMockMonthPayload(month, date ?? '2026-12-11');

    tester.view.physicalSize = const Size(390, 844);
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
              initialDateYmd: '2026-12-11',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('admin_web_activity_calendar_card')),
        findsNothing);
    expect(find.text('Activity Calendar — Daily Overview'), findsOneWidget);
  });
}
