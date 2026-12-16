import 'dart:typed_data';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_data_export_panel.dart';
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
    await service.clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchAdminDataExportPreviewOverride = null;
    ApiService.debugDownloadAdminDataExportOverride = null;
    await service.clearAllData();
  });

  testWidgets('Phase 5 Export Panel exposes assignment_audit category & category-aware status filter reset', (tester) async {
    final previewRequests = <Map<String, String?>>[];
    final savedFiles = <String>[];

    ApiService.debugFetchAdminDataExportPreviewOverride = ({
      required category,
      fromDate,
      toDate,
      status,
      doctorId,
      clinicId,
    }) async {
      previewRequests.add({'category': category, 'status': status});
      return {
        'success': true,
        'totalRecords': category == 'assignment_audit' ? 7 : 3,
        'description': 'Export dataset for $category',
        'columns': const [
          {'key': 'id', 'label': 'ID'},
        ],
        'filterOptions': const {'doctors': [], 'clinics': []},
      };
    };

    ApiService.debugDownloadAdminDataExportOverride = ({
      required category,
      required format,
      fromDate,
      toDate,
      status,
      doctorId,
      clinicId,
    }) async {
      return {
        'success': true,
        'bytes': Uint8List.fromList('id\n1\n'.codeUnits),
        'fileName': 'gs_health_${category}_test.$format',
        'mimeType': 'text/csv',
        'recordCount': 7,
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
                savedFiles.add(fileName);
                return true;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Select a Patient-specific status first
    await tester.tap(find.byKey(const Key('admin_export_status_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('In Treatment').last);
    await tester.pumpAndSettle();
    expect(previewRequests.last['status'], 'In Treatment');

    // Switch to Assignments & Audit -> status must reset to 'All' and show audit statuses
    await tester.ensureVisible(find.byKey(const Key('admin_export_cat_assignment_audit')));
    await tester.tap(find.byKey(const Key('admin_export_cat_assignment_audit')));
    await tester.pumpAndSettle();
    expect(previewRequests.last['category'], 'assignment_audit');
    expect(previewRequests.last['status'], 'All');
    expect(find.text('7 matching records'), findsOneWidget);

    await tester.tap(find.byKey(const Key('admin_export_status_dropdown')));
    await tester.pumpAndSettle();
    expect(find.text('REASSIGNED'), findsWidgets);
    await tester.tap(find.text('REASSIGNED').last);
    await tester.pumpAndSettle();
    expect(previewRequests.last['status'], 'REASSIGNED');

    // Download CSV for assignment_audit
    await tester.ensureVisible(find.byKey(const Key('admin_export_download_csv_btn')));
    await tester.tap(find.byKey(const Key('admin_export_download_csv_btn')));
    await tester.pumpAndSettle();
    expect(savedFiles, ['gs_health_assignment_audit_test.csv']);
  });
}
