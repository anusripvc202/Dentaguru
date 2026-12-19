import 'package:dentaguru/core/widgets/app_back_navigation_handler.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockRoleDashboard extends StatefulWidget {
  final String title;
  final List<String> tabs;
  final VoidCallback? onExitConfirmed;
  final bool hasDrawer;

  const _MockRoleDashboard({
    required this.title,
    required this.tabs,
    this.onExitConfirmed,
    this.hasDrawer = false,
  });

  @override
  State<_MockRoleDashboard> createState() => _MockRoleDashboardState();
}

class _MockRoleDashboardState extends State<_MockRoleDashboard> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    return RootBackNavigationScope(
      scaffoldKey: widget.hasDrawer ? _scaffoldKey : null,
      onBackPressed: () {
        if (_tabIndex != 0) {
          setState(() => _tabIndex = 0);
          return true;
        }
        return false;
      },
      onExitConfirmed: widget.onExitConfirmed,
      child: Scaffold(
        key: widget.hasDrawer ? _scaffoldKey : null,
        appBar: AppBar(title: Text('${widget.title} - ${widget.tabs[_tabIndex]}')),
        drawer: widget.hasDrawer
            ? const Drawer(child: Center(child: Text('Admin Drawer Menu')))
            : null,
        body: Column(
          children: [
            Text('ActiveTabIndex:$_tabIndex'),
            ElevatedButton(
              key: const Key('push_detail_btn'),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Detail Screen')),
                      body: const Text('Detail Body'),
                    ),
                  ),
                );
              },
              child: const Text('Open Detail'),
            ),
            ElevatedButton(
              key: const Key('open_dialog_btn'),
              onPressed: () {
                showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    key: const Key('sample_form_dialog'),
                    title: const Text('Sample Dialog'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                );
              },
              child: const Text('Open Dialog'),
            ),
          ],
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _tabIndex,
          onTap: (i) => setState(() => _tabIndex = i),
          items: [
            for (final t in widget.tabs)
              BottomNavigationBarItem(
                icon: const Icon(Icons.circle),
                label: t,
              ),
          ],
        ),
      ),
    );
  }
}

void main() {
  testWidgets('1. Non-home bottom tab returns to tab 0 on Android back without closing app', (tester) async {
    int exitCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: _MockRoleDashboard(
          title: 'Patient',
          tabs: const ['Home', 'Find', 'Profile'],
          onExitConfirmed: () => exitCount++,
        ),
      ),
    );

    // Switch to Profile tab (index 2)
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('ActiveTabIndex:2'), findsOneWidget);

    // Android back -> returns to Home tab (index 0)
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('ActiveTabIndex:0'), findsOneWidget);
    expect(find.byKey(const Key('exit_app_confirmation_dialog')), findsNothing);
    expect(exitCount, 0);
  });

  testWidgets('2. Pushed detail/form screen pops back preserving dashboard tab state', (tester) async {
    int exitCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: _MockRoleDashboard(
          title: 'Clinic',
          tabs: const ['Overview', 'Patients', 'Doctors'],
          onExitConfirmed: () => exitCount++,
        ),
      ),
    );

    await tester.tap(find.text('Patients'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('push_detail_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Detail Body'), findsOneWidget);

    // Android back pops Detail Screen and preserves Patients tab (index 1)
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Detail Body'), findsNothing);
    expect(find.text('ActiveTabIndex:1'), findsOneWidget);
    expect(exitCount, 0);
  });

  testWidgets('3. Open dialog closes first before changing tab or exiting', (tester) async {
    int exitCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: _MockRoleDashboard(
          title: 'Doctor',
          tabs: const ['Today', 'Appointments', 'Profile'],
          onExitConfirmed: () => exitCount++,
        ),
      ),
    );

    await tester.tap(find.text('Appointments'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open_dialog_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sample_form_dialog')), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sample_form_dialog')), findsNothing);
    expect(find.text('ActiveTabIndex:1'), findsOneWidget);
    expect(exitCount, 0);
  });

  testWidgets('4. Open Admin Drawer closes first before switching tabs or showing exit dialog', (tester) async {
    int exitCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: _MockRoleDashboard(
          title: 'Admin',
          tabs: const ['Overview', 'Doctors', 'Patients'],
          hasDrawer: true,
          onExitConfirmed: () => exitCount++,
        ),
      ),
    );

    final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
    scaffoldState.openDrawer();
    await tester.pumpAndSettle();
    expect(find.text('Admin Drawer Menu'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(scaffoldState.isDrawerOpen, isFalse);
    expect(find.byKey(const Key('exit_app_confirmation_dialog')), findsNothing);
    expect(exitCount, 0);
  });

  testWidgets('5. Root dashboard tab 0 shows exit confirmation dialog; Cancel stays, Exit confirms', (tester) async {
    int exitCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: _MockRoleDashboard(
          title: 'Sub-Admin',
          tabs: const ['Overview', 'Requests'],
          onExitConfirmed: () => exitCount++,
        ),
      ),
    );

    // Back at root tab 0 -> confirmation dialog shown
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exit_app_confirmation_dialog')), findsOneWidget);
    expect(find.text('Exit GS HEALTH?'), findsOneWidget);

    // Cancel keeps app open
    await tester.tap(find.byKey(const Key('exit_app_cancel_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exit_app_confirmation_dialog')), findsNothing);
    expect(exitCount, 0);

    // Press back again and confirm Exit
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exit_app_confirm_button')));
    await tester.pumpAndSettle();
    expect(exitCount, 1);
  });
}
