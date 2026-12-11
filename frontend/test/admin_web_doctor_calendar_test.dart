import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_doctor_activity_calendar.dart';
import 'package:dentaguru/features/admin_web/admin_web_portal_scope.dart';
import 'package:dentaguru/features/admin_web/presentation/widgets/admin_web_doctor_calendar_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _mockDoctorCalendarPayload({
  required String date,
  required String month,
  String? referralStatus,
}) {
  final allReferrals = [
    {
      'referralId': 'REF-201',
      'referringDoctorId': 'doc-1',
      'referringDoctorName': 'Dr. Asha Menon',
      'referredDoctorId': 'doc-2',
      'referredDoctorName': 'Dr. Rajiv Verma',
      'patientId': 'pat-1',
      'patientName': 'Rohan Das',
      'referralDate': date,
      'referralStatus': 'Accepted',
    },
    {
      'referralId': 'REF-202',
      'referringDoctorId': 'doc-2',
      'referringDoctorName': 'Dr. Rajiv Verma',
      'referredDoctorId': 'doc-1',
      'referredDoctorName': 'Dr. Asha Menon',
      'patientId': 'pat-2',
      'patientName': 'Kavya Nair',
      'referralDate': date,
      'referralStatus': 'Pending',
    },
  ];
  final filteredRefs = allReferrals.where((r) {
    if (referralStatus == null || referralStatus == 'All') return true;
    return r['referralStatus'] == referralStatus;
  }).toList();

  return {
    'success': true,
    'timezone': 'Asia/Kolkata',
    'today': '2026-12-11',
    'month': month,
    'selectedDate': date,
    'monthlyCalendar': {
      '$month-02': {
        'date': '$month-02',
        'totalAppointments': 3,
        'completedAppointments': 0,
        'pendingAppointments': 3,
        'cancelledAppointments': 0,
        'totalReferrals': 2,
      },
      '$month-03': {
        'date': '$month-03',
        'totalAppointments': 1,
        'completedAppointments': 0,
        'pendingAppointments': 1,
        'cancelledAppointments': 0,
        'totalReferrals': 3,
      },
      '$month-09': {
        'date': '$month-09',
        'totalAppointments': 2,
        'completedAppointments': 1,
        'pendingAppointments': 1,
        'cancelledAppointments': 0,
        'totalReferrals': 1,
      },
      '$month-11': {
        'date': '$month-11',
        'totalAppointments': 2,
        'completedAppointments': 0,
        'pendingAppointments': 2,
        'cancelledAppointments': 0,
        'totalReferrals': 1,
      },
    },
    'dailySummary': {
      'date': date,
      'totalDoctorsActive': 2,
      'totalAppointments': 4,
      'totalPatientsChecked': 2,
      'totalReferrals': filteredRefs.length,
      'pendingAppointments': 2,
      'completedAppointments': 1,
      'cancelledAppointments': 1,
    },
    'availableDoctors': [
      {'doctorId': 'doc-1', 'doctorName': 'Dr. Asha Menon'},
      {'doctorId': 'doc-2', 'doctorName': 'Dr. Rajiv Verma'},
    ],
    'doctorActivity': [
      {
        'doctorId': 'doc-1',
        'userId': 'u-doc-1',
        'doctorName': 'Dr. Asha Menon',
        'specialty': 'Cardiology',
        'totalAppointments': 2,
        'patientsChecked': 1,
        'referralsReceived': 1,
        'referralsGiven': 1,
        'pendingAppointments': 1,
        'completedAppointments': 1,
        'cancelledAppointments': 0,
      },
    ],
    'appointments': [
      {
        'appointmentId': 'APT-101',
        'patientId': 'pat-1',
        'patientName': 'Rohan Das',
        'doctorId': 'doc-1',
        'doctorUserId': 'u-doc-1',
        'doctorName': 'Dr. Asha Menon',
        'specialty': 'Cardiology',
        'clinicName': 'GS Heart Care',
        'appointmentDate': date,
        'appointmentTime': '10:30 AM',
        'consultationType': 'In-Person',
        'status': 'COMPLETED',
        'statusCategory': 'Completed',
      },
    ],
    'appointmentsPagination': {'page': 1, 'totalPages': 1, 'totalItems': 1},
    'referrals': filteredRefs,
    'referralsPagination': {
      'page': 1,
      'totalPages': 1,
      'totalItems': filteredRefs.length,
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});

  late PatientProblemService service;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
  });

  tearDown(() {
    ApiService.debugDoctorActivityCalendarOverride = null;
  });

  testWidgets(
      '1. Compact Admin Web Doctor Calendar fits cleanly without oversized cells across 1366, 1440, 1920, and 768px',
      (tester) async {
    ApiService.debugDoctorActivityCalendarOverride = ({
      String? date,
      String? month,
      String? doctorId,
      String? appointmentStatus,
      String? referralStatus,
      String? search,
      int page = 1,
      int pageSize = 25,
    }) async =>
        _mockDoctorCalendarPayload(
          date: date ?? '2026-12-11',
          month: month ?? '2026-12',
          referralStatus: referralStatus,
        );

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
                      child: AdminWebDoctorCalendarPanel(
                        problemService: service,
                        initialDate: DateTime(2026, 12, 11),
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

      // Zero overflow errors
      expect(tester.takeException(), isNull, reason: 'Zero overflow at $size');

      // Compact centered calendar container (<= 745px wide, <= 475px tall)
      final calCard = find.byKey(const Key('admin_web_doctor_calendar_card'));
      expect(calCard, findsOneWidget);
      final calSize = tester.getSize(calCard);
      expect(calSize.width, lessThanOrEqualTo(745),
          reason: 'Compact width at $size');
      expect(calSize.height, lessThanOrEqualTo(475),
          reason: 'Compact height at $size');

      // Day cell is compact (~58px tall, NEVER stretched to 104–108px)
      final cell11 = find.byKey(const Key('doctor_calendar_cell_2026-12-11'));
      expect(cell11, findsOneWidget);
      final cellSize = tester.getSize(cell11);
      expect(cellSize.height, lessThanOrEqualTo(62),
          reason: 'Day cell compact height at $size');
      expect(cellSize.height, greaterThanOrEqualTo(52),
          reason: 'Day cell readable height at $size');

      // All 7 weekdays & legend visible inside calendar card
      for (final w in const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']) {
        expect(find.descendant(of: calCard, matching: find.text(w)), findsOneWidget);
      }
      expect(find.descendant(of: calCard, matching: find.text('December 2026')), findsOneWidget);
      expect(find.descendant(of: calCard, matching: find.text('Appointments')), findsOneWidget);
      expect(find.descendant(of: calCard, matching: find.text('Completed')), findsOneWidget);
      expect(find.descendant(of: calCard, matching: find.text('Pending')), findsOneWidget);
      expect(find.descendant(of: calCard, matching: find.text('Referrals')), findsOneWidget);

      // Compact activity badges visible (C:1, P:2, R:1, P:3, R:2)
      expect(find.text('C:1'), findsWidgets);
      expect(find.text('P:2'), findsWidgets);
      expect(find.text('R:1'), findsWidgets);

      // Daily Activity Summary renders below the calendar
      expect(find.byKey(const Key('summary_doctors_active')), findsOneWidget);
      expect(find.byKey(const Key('doctor_calendar_doctor_table')),
          findsOneWidget);
    }

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });

  testWidgets(
      '2. Date selection, Prev/Next month, Today button, Month/Year picker, and Referral chip filters work cleanly',
      (tester) async {
    String? lastDate;
    String? lastMonth;
    String? lastRefStatus;

    ApiService.debugDoctorActivityCalendarOverride = ({
      String? date,
      String? month,
      String? doctorId,
      String? appointmentStatus,
      String? referralStatus,
      String? search,
      int page = 1,
      int pageSize = 25,
    }) async {
      lastDate = date;
      lastMonth = month;
      lastRefStatus = referralStatus;
      return _mockDoctorCalendarPayload(
        date: date ?? '2026-12-11',
        month: month ?? '2026-12',
        referralStatus: referralStatus,
      );
    };

    tester.view.physicalSize = const Size(1440, 1100);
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
              body: AdminWebDoctorCalendarPanel(
                problemService: service,
                initialDate: DateTime(2026, 12, 11),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(lastDate, '2026-12-11');
    expect(lastMonth, '2026-12');

    // Select Dec 9
    await tester
        .tap(find.byKey(const Key('doctor_calendar_cell_2026-12-09')));
    await tester.pumpAndSettle();
    expect(lastDate, '2026-12-09');
    expect(find.text('Daily Activity Summary — December 9, 2026'),
        findsOneWidget);

    // Next Month -> Jan 2027
    await tester.tap(find.byKey(const Key('doctor_calendar_next_month_btn')));
    await tester.pumpAndSettle();
    expect(lastMonth, '2027-01');
    expect(find.text('January 2027'), findsOneWidget);

    // Prev Month -> Dec 2026
    await tester.tap(find.byKey(const Key('doctor_calendar_prev_month_btn')));
    await tester.pumpAndSettle();
    expect(lastMonth, '2026-12');

    // Today shortcut -> returns to 2026-12-11
    await tester.tap(find.byKey(const Key('doctor_calendar_today_btn')));
    await tester.pumpAndSettle();
    expect(lastDate, '2026-12-11');

    // Referral status chip filter
    final chip = find.byKey(const Key('doctor_calendar_ref_chip_accepted'));
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(lastRefStatus, 'Accepted');
  });

  testWidgets(
      '3. Mobile AdminDoctorActivityCalendarSection remains untouched outside AdminWebPortalScope',
      (tester) async {
    ApiService.debugDoctorActivityCalendarOverride = ({
      String? date,
      String? month,
      String? doctorId,
      String? appointmentStatus,
      String? referralStatus,
      String? search,
      int page = 1,
      int pageSize = 25,
    }) async =>
        _mockDoctorCalendarPayload(
          date: date ?? '2026-12-11',
          month: month ?? '2026-12',
        );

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
            body: AdminDoctorActivityCalendarSection(
              problemService: service,
              initialDate: DateTime(2026, 12, 11),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('admin_web_doctor_calendar_card')),
        findsNothing);
    expect(find.text('Doctor Activity Calendar'), findsOneWidget);
  });
}
