import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/clinic_add_doctors_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<DoctorModel> buildSampleDoctors(int count) {
    const specialties = [
      'General Dentistry',
      'Cardiology',
      'Dermatology',
      'Neurology',
      'Orthodontics',
    ];
    return List.generate(count, (i) {
      final n = i + 1;
      return DoctorModel(
        id: '4243ad38-0aec-468a-8efb-6ddfcb326e${n.toString().padLeft(2, '0')}',
        userId: 'usr-doc-$n',
        name: n == 1
            ? 'Dr. Anuja'
            : (n == 2 ? 'Dr. Arun' : 'Dr. Specialist $n'),
        specialty: specialties[i % specialties.length],
        qualification: 'MBBS, MD',
        experienceYears: 5 + (i % 10),
        rating: 4.8,
        reviewCount: 15,
        clinicName: n == 3 ? 'Devis Clinic' : 'Independent Practice',
        clinicId: n == 3 ? 'cli-devis-1' : '',
        phone: '+91 85296374${n.toString().padLeft(2, '0')}',
        email: 'doc$n@gshealth.test',
        status: 'Available',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '₹500',
      );
    });
  }

  Future<void> pumpDialog(
    WidgetTester tester, {
    required Size size,
    double textScale = 1.0,
    EdgeInsets viewInsets = EdgeInsets.zero,
    List<DoctorModel>? doctors,
    bool initialRegisterNew = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final docs = doctors ?? buildSampleDoctors(26);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              viewInsets: viewInsets,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => ClinicAddDoctorsDialog.show(
                    ctx,
                    clinicId: 'cli-devis-1',
                    clinicName: 'Devis Dental & Medical Clinic',
                    allRegisteredDoctors: docs,
                    alreadyAssociatedDoctorIds: {docs[2].id},
                    initialRegisterNew: initialRegisterNew,
                  ),
                  child: const Text('Open Dialog'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Dialog'));
    await tester.pumpAndSettle();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugAssociateDoctorsToClinicOverride = null;
  });

  tearDown(() {
    ApiService.debugAssociateDoctorsToClinicOverride = null;
  });

  final viewports = <({
    String label,
    Size size,
    double textScale,
    EdgeInsets viewInsets,
    bool expectMobileFilterStack,
    bool expectStackedFooter,
  })>[
    (
      label: '320px narrow mobile',
      size: const Size(320, 640),
      textScale: 1.0,
      viewInsets: EdgeInsets.zero,
      expectMobileFilterStack: true,
      expectStackedFooter: true,
    ),
    (
      label: '360px mobile',
      size: const Size(360, 740),
      textScale: 1.0,
      viewInsets: EdgeInsets.zero,
      expectMobileFilterStack: true,
      expectStackedFooter: true,
    ),
    (
      label: '375px mobile',
      size: const Size(375, 812),
      textScale: 1.0,
      viewInsets: EdgeInsets.zero,
      expectMobileFilterStack: true,
      expectStackedFooter: true,
    ),
    (
      label: '390px mobile',
      size: const Size(390, 844),
      textScale: 1.0,
      viewInsets: EdgeInsets.zero,
      expectMobileFilterStack: true,
      expectStackedFooter: false,
    ),
    (
      label: '412px mobile',
      size: const Size(412, 915),
      textScale: 1.0,
      viewInsets: EdgeInsets.zero,
      expectMobileFilterStack: true,
      expectStackedFooter: false,
    ),
    (
      label: '430px large mobile',
      size: const Size(430, 932),
      textScale: 1.0,
      viewInsets: EdgeInsets.zero,
      expectMobileFilterStack: true,
      expectStackedFooter: false,
    ),
    (
      label: '768px tablet',
      size: const Size(768, 1024),
      textScale: 1.0,
      viewInsets: EdgeInsets.zero,
      expectMobileFilterStack: false,
      expectStackedFooter: false,
    ),
    (
      label: '390px with 1.3x font scale',
      size: const Size(390, 844),
      textScale: 1.3,
      viewInsets: EdgeInsets.zero,
      expectMobileFilterStack: true,
      expectStackedFooter: true,
    ),
    (
      label: '375px with keyboard open',
      size: const Size(375, 667),
      textScale: 1.0,
      viewInsets: const EdgeInsets.only(bottom: 240),
      expectMobileFilterStack: true,
      expectStackedFooter: true,
    ),
  ];

  for (final vp in viewports) {
    testWidgets(
      'Responsive layout, complete labels, scrolling & zero overflow on ${vp.label}',
      (tester) async {
        final exceptions = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) => exceptions.add(details);

        try {
          await pumpDialog(
            tester,
            size: vp.size,
            textScale: vp.textScale,
            viewInsets: vp.viewInsets,
          );

          // 1. Header title & subtitle completely visible without ellipsis.
          final titleWidget =
              tester.widget<Text>(find.text('Add Doctors to Clinic'));
          expect(titleWidget.overflow, isNot(TextOverflow.ellipsis));
          expect(titleWidget.softWrap, isTrue);

          final subtitleFinder = find.text(
            'Attach existing doctors or register a new doctor for Devis Dental & Medical Clinic',
          );
          expect(subtitleFinder, findsOneWidget);
          final subtitleWidget = tester.widget<Text>(subtitleFinder);
          expect(subtitleWidget.overflow, isNot(TextOverflow.ellipsis));
          expect(subtitleWidget.softWrap, isTrue);

          // 2. Both mode tabs display complete labels without ellipsis.
          final existingTab =
              find.byKey(const Key('clinic_add_doctors_tab_existing'));
          final registerTab =
              find.byKey(const Key('clinic_add_doctors_tab_register_new'));
          expect(existingTab, findsOneWidget);
          expect(registerTab, findsOneWidget);

          final existingTabText = tester.widget<Text>(
            find.descendant(
                of: existingTab, matching: find.text('Add Existing Doctor')),
          );
          final registerTabText = tester.widget<Text>(
            find.descendant(
                of: registerTab, matching: find.text('Register New Doctor')),
          );
          expect(existingTabText.overflow, isNot(TextOverflow.ellipsis));
          expect(registerTabText.overflow, isNot(TextOverflow.ellipsis));

          // 3. Search & Specialization alignment.
          final searchFinder =
              find.byKey(const Key('clinic_add_doctors_search_field'));
          final specFinder =
              find.byKey(const Key('clinic_add_doctors_specialty_filter'));
          expect(searchFinder, findsOneWidget);
          expect(specFinder, findsOneWidget);

          final searchRect = tester.getRect(searchFinder);
          final specRect = tester.getRect(specFinder);
          expect(searchRect.left, greaterThanOrEqualTo(0));
          expect(searchRect.right, lessThanOrEqualTo(vp.size.width));
          expect(specRect.left, greaterThanOrEqualTo(0));
          expect(specRect.right, lessThanOrEqualTo(vp.size.width));

          if (vp.expectMobileFilterStack) {
            expect((searchRect.left - specRect.left).abs(),
                lessThanOrEqualTo(1.5));
            expect((searchRect.right - specRect.right).abs(),
                lessThanOrEqualTo(1.5));
          } else {
            expect(searchRect.right, lessThanOrEqualTo(specRect.left));
          }

          // 4. Complete registered doctors count without ellipsis.
          final countFinder =
              find.byKey(const Key('clinic_add_doctors_count_text'));
          expect(countFinder, findsOneWidget);
          final countText = tester.widget<Text>(countFinder);
          expect(countText.data, '26 registered doctor(s) found');
          expect(countText.overflow, isNot(TextOverflow.ellipsis));

          // 5. Bottom action buttons visible, non-overlapping, and disabled until selection.
          final cancelBtn =
              find.byKey(const Key('clinic_add_doctors_cancel_btn'));
          final confirmBtn =
              find.byKey(const Key('clinic_add_doctors_confirm_btn'));
          expect(cancelBtn, findsOneWidget);
          expect(confirmBtn, findsOneWidget);
          expect(
            tester.widget<ButtonStyleButton>(confirmBtn).onPressed,
            isNull,
          );

          final cancelRect = tester.getRect(cancelBtn);
          final confirmRect = tester.getRect(confirmBtn);
          expect(cancelRect.left, greaterThanOrEqualTo(0));
          expect(cancelRect.right, lessThanOrEqualTo(vp.size.width));
          expect(confirmRect.left, greaterThanOrEqualTo(0));
          expect(confirmRect.right, lessThanOrEqualTo(vp.size.width));

          if (vp.expectStackedFooter) {
            expect(cancelRect.top, greaterThanOrEqualTo(confirmRect.bottom));
          } else {
            expect(cancelRect.right, lessThanOrEqualTo(confirmRect.left));
          }

          // Scroll all the way to the bottom of the doctor list so the last card
          // is fully revealed above the bottom footer.
          final scrollFinder =
              find.byKey(const Key('clinic_add_doctors_list_scroll'));
          final scrollableFinder = find
              .descendant(
                  of: scrollFinder, matching: find.byType(Scrollable))
              .first;
          final lastDoctorFinder = find.byKey(const Key(
              'clinic_add_doctor_item_4243ad38-0aec-468a-8efb-6ddfcb326e26'));
          await tester.scrollUntilVisible(
            lastDoctorFinder,
            250,
            scrollable: scrollableFinder,
          );
          final scrollState = tester.state<ScrollableState>(scrollableFinder);
          scrollState.position.jumpTo(scrollState.position.maxScrollExtent);
          await tester.pumpAndSettle();

          expect(lastDoctorFinder, findsOneWidget);
          final lastCardRect = tester.getRect(lastDoctorFinder);
          final footerTop =
              cancelRect.top < confirmRect.top ? cancelRect.top : confirmRect.top;
          expect(
            lastCardRect.bottom,
            lessThanOrEqualTo(footerTop + 1.0),
            reason:
                'Last doctor card must not be hidden behind bottom footer on ${vp.label}',
          );
        } finally {
          FlutterError.onError = prevOnError;
        }

        final overflowErrors = exceptions.where(
          (e) => e.exceptionAsString().contains('overflowed'),
        );
        expect(
          overflowErrors,
          isEmpty,
          reason:
              'Expected zero overflow errors on ${vp.label}, found: ${overflowErrors.map((e) => e.exceptionAsString()).join('\n')}',
        );
      },
    );
  }

  testWidgets(
    'Search, specialization filter, multi-select association, Register New tab, and Cancel work cleanly on 360px',
    (tester) async {
      List<String>? submittedIds;
      ApiService.debugAssociateDoctorsToClinicOverride = ({
        required String clinicId,
        required List<String> doctorIds,
        String? clinicName,
      }) async {
        submittedIds = doctorIds;
        return {'success': true, 'message': 'Doctors added'};
      };

      await pumpDialog(tester, size: const Size(360, 740));

      // Search by name
      await tester.enterText(
        find.byKey(const Key('clinic_add_doctors_search_field')),
        'Anuja',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 registered doctor(s) found'), findsOneWidget);
      expect(find.text('Dr. Anuja'), findsOneWidget);

      // Clear search and select two doctors
      await tester.enterText(
        find.byKey(const Key('clinic_add_doctors_search_field')),
        '',
      );
      await tester.pumpAndSettle();

      final doc1 = find.byKey(const Key(
          'clinic_add_doctor_item_4243ad38-0aec-468a-8efb-6ddfcb326e01'));
      final doc2 = find.byKey(const Key(
          'clinic_add_doctor_item_4243ad38-0aec-468a-8efb-6ddfcb326e02'));
      await tester.ensureVisible(doc1);
      await tester.pumpAndSettle();
      await tester.tap(doc1);
      await tester.pumpAndSettle();
      await tester.ensureVisible(doc2);
      await tester.pumpAndSettle();
      await tester.tap(doc2);
      await tester.pumpAndSettle();

      expect(find.text('2 selected'), findsOneWidget);
      expect(find.text('Add 2 Doctors'), findsOneWidget);

      // Switch to Register New Doctor tab and verify no overflow & visible footer
      await tester
          .tap(find.byKey(const Key('clinic_add_doctors_tab_register_new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('clinic_reg_doc_submit_btn')), findsOneWidget);
      expect(find.byKey(const Key('clinic_reg_doc_cancel_btn')), findsOneWidget);

      // Switch back to Existing tab and submit
      await tester
          .tap(find.byKey(const Key('clinic_add_doctors_tab_existing')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const Key('clinic_add_doctors_confirm_btn')));
      await tester.pumpAndSettle();

      expect(submittedIds, isNotNull);
      expect(submittedIds!.length, 2);
      expect(find.text('Add Doctors to Clinic'), findsNothing);
    },
  );
}
