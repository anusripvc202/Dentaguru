import 'dart:async';

import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/widgets/rx_patient_selector_sheet.dart';
import 'package:dentaguru/features/dentist/presentation/widgets/specialty_prescription_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PatientProfile _patient({
  required String id,
  required String name,
  required String phone,
  String age = '29',
  String gender = 'Female',
  String city = 'Hyderabad',
}) {
  return PatientProfile(
    id: id,
    name: name,
    phone: phone,
    age: age,
    gender: gender,
    city: city,
    bloodGroup: 'O+',
    emergencyContact: '',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final anu = _patient(
    id: '11111111-1111-4111-8111-111111111111',
    name: 'Anu',
    phone: '9876543210',
    age: '28',
    gender: 'Female',
    city: 'Hyderabad',
  );
  final ravi = _patient(
    id: '22222222-2222-4222-8222-222222222222',
    name: 'Ravi',
    phone: '9876540002',
    age: '35',
    gender: 'Male',
    city: 'Warangal',
  );
  final priya = _patient(
    id: '33333333-3333-4333-8333-333333333333',
    name: 'Priya',
    phone: '9988776655',
    age: '31',
    gender: 'Female',
    city: 'Secunderabad',
  );
  final unregReferral = _patient(
    id: 'ref_pat_999',
    name: 'Unregistered Visitor',
    phone: '9000011111',
    age: '40',
    gender: 'Male',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    await PatientProblemService().clearAllData();
  });

  group('Doctor Multi-Patient E-Prescription Flow', () {
    testWidgets(
      '1. Single patient selector displays name, phone, ID and returns selected PatientProfile',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        PatientProfile? picked;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    key: const Key('open_picker'),
                    onPressed: () async {
                      picked = await RxPatientSelectorSheet.show(
                        ctx,
                        initialPatients: [anu],
                        syncOnOpen: false,
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_picker')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('rx_patient_selector_sheet')), findsOneWidget);
        expect(find.text('Anu'), findsOneWidget);
        expect(find.text('+91 9876543210'), findsOneWidget);
        expect(find.text('ID: 11111111'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(Key('rx_patient_option_${anu.id}')));
        await tester.pumpAndSettle();

        expect(picked?.id, equals(anu.id));
        expect(picked?.name, equals('Anu'));
      },
    );

    testWidgets(
      '2. Multiple patients: search by name/mobile, deduplicate preferring real ID, empty state, and block synthetic referral IDs',
      (tester) async {
        final duplicateSyntheticAnu = _patient(
          id: 'ref_pat_anu_dup',
          name: 'Anu',
          phone: '9876543210',
        );

        PatientProfile? picked;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    key: const Key('open_picker'),
                    onPressed: () async {
                      picked = await RxPatientSelectorSheet.show(
                        ctx,
                        initialPatients: [duplicateSyntheticAnu, anu, ravi, priya, unregReferral],
                        syncOnOpen: false,
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_picker')));
        await tester.pumpAndSettle();

        // Real UUID Anu wins over synthetic duplicate
        expect(find.byKey(Key('rx_patient_option_${anu.id}')), findsOneWidget);
        expect(find.byKey(const Key('rx_patient_option_ref_pat_anu_dup')), findsNothing);
        expect(find.text('Unregistered referral patient (account required for E-Rx)'), findsOneWidget);

        // Tapping unregistered synthetic patient does not select it
        await tester.ensureVisible(find.byKey(const Key('rx_patient_option_ref_pat_999')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('rx_patient_option_ref_pat_999')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('rx_patient_selector_sheet')), findsOneWidget);
        expect(picked, isNull);

        // Search by name
        await tester.enterText(find.byKey(const Key('rx_patient_search_input')), 'ravi');
        await tester.pumpAndSettle();
        expect(find.text('Ravi'), findsOneWidget);
        expect(find.text('Anu'), findsNothing);
        expect(find.text('Priya'), findsNothing);

        // Search by mobile number
        await tester.enterText(find.byKey(const Key('rx_patient_search_input')), '998877');
        await tester.pumpAndSettle();
        expect(find.text('Priya'), findsOneWidget);
        expect(find.text('Ravi'), findsNothing);

        // Search with no match shows clean empty state
        await tester.enterText(find.byKey(const Key('rx_patient_search_input')), 'zzzzzz');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('rx_patient_selector_empty')), findsOneWidget);
        expect(find.text('No matching patients found'), findsOneWidget);

        // Clear search and select Priya
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('rx_patient_option_${priya.id}')));
        await tester.pumpAndSettle();

        expect(picked?.id, equals(priya.id));
        expect(picked?.name, equals('Priya'));
      },
    );

    testWidgets(
      '3. Empty patient list shows clean empty state with no dummy fallback records',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    key: const Key('open_picker'),
                    onPressed: () {
                      RxPatientSelectorSheet.show(
                        ctx,
                        initialPatients: const [],
                        syncOnOpen: false,
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_picker')));
        await tester.pumpAndSettle();

        expect(find.text('No associated patients found'), findsOneWidget);
      },
    );

    testWidgets(
      '4. Issues independent prescriptions to Anu, Ravi, and Priya; guards duplicate taps and backend errors',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final submittedPayloads = <Map<String, dynamic>>[];
        final issuedRecords = <Map<String, dynamic>>[];
        int callCount = 0;

        Future<void> Function(
          PatientProfile p, {
          bool failServer,
          Completer<Map<String, dynamic>>? gate,
        })? openModal;

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) {
                    openModal = (p, {failServer = false, gate}) async {
                      unawaited(SpecialtyPrescriptionModal.show(
                        ctx,
                        patientId: p.id,
                        patientName: p.name,
                        patientPhone: p.phone,
                        doctorId: 'doc-a-uuid',
                        doctorName: 'Dr. Neuro Test',
                        doctorSpecialty: 'Neurology',
                        clinicName: 'GS Care',
                        allowSwitchPatient: true,
                        createRecordOverride: (payload) async {
                          callCount++;
                          submittedPayloads.add(Map<String, dynamic>.from(payload));
                          if (gate != null) {
                            return gate.future;
                          }
                          if (failServer) {
                            return {'success': false, 'message': 'Server rejected prescription.'};
                          }
                          return {
                            'success': true,
                            'record': {
                              'id': 'rx-${p.name.toLowerCase()}',
                              'patientId': payload['patientId'],
                              'patientName': payload['patientName'],
                              'dentistId': 'doc-a-uuid',
                              'diagnosis': payload['diagnosis'],
                              'items': payload['items'],
                              'type': 'prescription',
                            },
                          };
                        },
                        onIssued: (rec) => issuedRecords.add(rec),
                      ));
                    };
                    return const Center(child: Text('Doctor RX Host'));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> issueFor(
          WidgetTester tester,
          PatientProfile p,
          String diagnosis,
          String medicine, {
          bool failServer = false,
          Completer<Map<String, dynamic>>? gate,
        }) async {
          await openModal!(p, failServer: failServer, gate: gate);
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('rx_selected_patient_name')), findsOneWidget);
          expect(find.text(p.name), findsOneWidget);

          await tester.enterText(find.byKey(const Key('rx_diagnosis_input')), diagnosis);
          await tester.enterText(find.byKey(const Key('rx_med_name_input')), medicine);
          await tester.ensureVisible(find.byKey(const Key('rx_submit_button')));
          await tester.tap(find.byKey(const Key('rx_submit_button')));
          await tester.pump();
        }

        // Backend failure must NOT show success or invoke onIssued
        await issueFor(tester, anu, 'Migraine', 'Sumatriptan 50mg', failServer: true);
        await tester.pumpAndSettle();
        expect(find.text('Server rejected prescription.'), findsOneWidget);
        expect(issuedRecords, isEmpty);
        expect(PatientProblemService().medicalRecords, isEmpty);
        // Close failed modal before opening the next one
        await tester.ensureVisible(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();

        // Double-tap protection while request is in-flight
        final gate = Completer<Map<String, dynamic>>();
        callCount = 0;
        submittedPayloads.clear();
        await issueFor(tester, anu, 'Migraine', 'Sumatriptan 50mg', gate: gate);
        // Tap submit a second time while still saving
        await tester.tap(find.byKey(const Key('rx_submit_button')), warnIfMissed: false);
        await tester.pump();
        expect(callCount, equals(1));
        gate.complete({
          'success': true,
          'record': {
            'id': 'rx-anu-1',
            'patientId': anu.id,
            'patientName': anu.name,
            'dentistId': 'doc-a-uuid',
            'diagnosis': 'Migraine',
            'items': const [{'name': 'Sumatriptan 50mg'}],
            'type': 'prescription',
          },
        });
        await tester.pumpAndSettle();

        // Issue Rx 2 for Ravi and Rx 3 for Priya
        await issueFor(tester, ravi, 'Tension Headache', 'Paracetamol 500mg');
        await tester.pumpAndSettle();
        await issueFor(tester, priya, 'Vertigo', 'Betahistine 16mg');
        await tester.pumpAndSettle();

        expect(submittedPayloads.length, equals(3));
        expect(submittedPayloads[0]['patientId'], equals(anu.id));
        expect(submittedPayloads[1]['patientId'], equals(ravi.id));
        expect(submittedPayloads[2]['patientId'], equals(priya.id));

        expect(issuedRecords.length, equals(3));
        expect(issuedRecords[0]['patientId'], equals(anu.id));
        expect(issuedRecords[1]['patientId'], equals(ravi.id));
        expect(issuedRecords[2]['patientId'], equals(priya.id));
        expect(issuedRecords[0]['diagnosis'], equals('Migraine'));
        expect(issuedRecords[1]['diagnosis'], equals('Tension Headache'));
        expect(issuedRecords[2]['diagnosis'], equals('Vertigo'));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '5. Rejects empty or synthetic patientId and never falls back to patientName',
      (tester) async {
        bool apiCalled = false;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: SpecialtyPrescriptionModal(
                  patientId: 'ref_pat_only',
                  patientName: 'Anu',
                  doctorId: 'doc-a-uuid',
                  doctorName: 'Dr. Test',
                  doctorSpecialty: 'General Medicine',
                  createRecordOverride: (_) async {
                    apiCalled = true;
                    return {'success': true};
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('rx_diagnosis_input')), 'Viral Fever');
        await tester.enterText(find.byKey(const Key('rx_med_name_input')), 'Dolo 650');
        await tester.ensureVisible(find.byKey(const Key('rx_submit_button')));
        await tester.tap(find.byKey(const Key('rx_submit_button')));
        await tester.pumpAndSettle();

        expect(apiCalled, isFalse);
        expect(
          find.text('Please select a registered patient account before issuing an E-Prescription.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '6. Switching patient with unsaved edits prompts confirmation; Cancel keeps data, Switch & Clear resets form for new patient',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: SpecialtyPrescriptionModal(
                  patientId: anu.id,
                  patientName: anu.name,
                  patientPhone: anu.phone,
                  doctorId: 'doc-a-uuid',
                  doctorName: 'Dr. Test',
                  doctorSpecialty: 'Neurology',
                  allowSwitchPatient: true,
                  onSwitchPatient: (ctx, _) async => ravi,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(const Key('rx_diagnosis_input')), 'Migraine Draft');
        await tester.enterText(find.byKey(const Key('rx_med_name_input')), 'Naproxen 250mg');
        await tester.ensureVisible(find.byKey(const Key('rx_add_medication_btn')));
        await tester.tap(find.byKey(const Key('rx_add_medication_btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Naproxen 250mg'), findsOneWidget);

        // Attempt to switch patient -> confirmation dialog appears
        await tester.ensureVisible(find.byKey(const Key('rx_change_patient_button')));
        await tester.tap(find.byKey(const Key('rx_change_patient_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('rx_switch_patient_confirm_dialog')), findsOneWidget);

        // Cancel preserves Anu and all draft data
        await tester.tap(find.byKey(const Key('rx_switch_patient_cancel_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Anu'), findsOneWidget);
        expect(find.text('Migraine Draft'), findsOneWidget);
        expect(find.textContaining('Naproxen 250mg'), findsOneWidget);

        // Switch again and confirm -> clears draft and switches to Ravi
        await tester.tap(find.byKey(const Key('rx_change_patient_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('rx_switch_patient_confirm_btn')));
        await tester.pumpAndSettle();

        expect(find.text('Ravi'), findsOneWidget);
        expect(find.text('Anu'), findsNothing);
        expect(find.text('Migraine Draft'), findsNothing);
        expect(find.textContaining('Naproxen 250mg'), findsNothing);
      },
    );

    testWidgets(
      '7. Switching patient when form is clean switches immediately without confirmation dialog',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: SpecialtyPrescriptionModal(
                  patientId: anu.id,
                  patientName: anu.name,
                  patientPhone: anu.phone,
                  doctorId: 'doc-a-uuid',
                  doctorName: 'Dr. Test',
                  doctorSpecialty: 'Neurology',
                  allowSwitchPatient: true,
                  onSwitchPatient: (ctx, _) async => priya,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('rx_change_patient_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('rx_switch_patient_confirm_dialog')), findsNothing);
        expect(find.text('Priya'), findsOneWidget);
        expect(find.text('Anu'), findsNothing);
      },
    );
  });
}
