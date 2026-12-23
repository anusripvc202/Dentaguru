import 'package:dentaguru/features/dentist/presentation/widgets/specialty_prescription_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  Future<void> pumpModal(
    WidgetTester tester, {
    required Size size,
    double devicePixelRatio = 1.0,
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size * devicePixelRatio;
    tester.view.devicePixelRatio = devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: const Scaffold(
            body: SpecialtyPrescriptionModal(
              patientId: 'pat-rx-1',
              patientName: 'Test Patient',
              patientPhone: '9876543210',
              doctorId: 'doc-rx-1',
              doctorName: 'Dr. Test Specialist',
              doctorSpecialty: 'Cardiology',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  for (final width in [320.0, 360.0, 375.0, 390.0, 412.0, 430.0, 768.0]) {
    testWidgets('Full "Approve & Issue E-Prescription" and "PDF" buttons fit cleanly at ${width.toInt()}px width', (tester) async {
      await pumpModal(tester, size: Size(width, 844), devicePixelRatio: width < 400 ? 2.0 : 1.0);

      final approveBtn = find.byKey(const Key('rx_submit_button'));
      final pdfBtn = find.byKey(const Key('rx_preview_pdf_btn'));

      await tester.ensureVisible(approveBtn);
      await tester.ensureVisible(pdfBtn);
      await tester.pump();

      expect(approveBtn, findsOneWidget);
      expect(pdfBtn, findsOneWidget);
      expect(find.text('Approve & Issue E-Prescription'), findsOneWidget);
      expect(find.text('PDF'), findsOneWidget);

      // Verify full text widget does NOT use ellipsis clipping
      final labelWidget = tester.widget<Text>(find.text('Approve & Issue E-Prescription'));
      expect(labelWidget.overflow, isNot(TextOverflow.ellipsis));

      // Verify stacked layout on narrow screens (<=390px) and horizontal row on wide mobile/tablet (>=412px)
      if (width <= 390.0) {
        expect(find.byKey(const Key('rx_action_buttons_stacked')), findsOneWidget);
      } else {
        expect(find.byKey(const Key('rx_action_buttons_row')), findsOneWidget);
      }

      // Ensure both buttons sit strictly inside the viewport horizontally
      final approveRect = tester.getRect(approveBtn);
      final pdfRect = tester.getRect(pdfBtn);
      expect(approveRect.left, greaterThanOrEqualTo(0));
      expect(approveRect.right, lessThanOrEqualTo(width));
      expect(pdfRect.left, greaterThanOrEqualTo(0));
      expect(pdfRect.right, lessThanOrEqualTo(width));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Stacks cleanly with 1.3x system font scale on 412px Android width without clipping', (tester) async {
    await pumpModal(tester, size: const Size(412, 915), devicePixelRatio: 2.0, textScale: 1.3);

    final approveBtn = find.byKey(const Key('rx_submit_button'));
    await tester.ensureVisible(approveBtn);
    await tester.pump();

    expect(find.byKey(const Key('rx_action_buttons_stacked')), findsOneWidget);
    expect(find.text('Approve & Issue E-Prescription'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
