import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/ui/shell/app_shell.dart';
import 'package:krishi_khata/ui/theme/app_theme.dart';

import 'support/harness.dart';

/// Shell-level coverage: the rail, its destinations, and section switching.
///
/// Deliberately exercises the sections that do NOT hold a Drift query stream
/// (Dashboard, Reports, Settings). The shell keeps every visited section alive
/// in an IndexedStack, so navigating into Inventory and Khata leaves two live
/// stream subscriptions that Drift tears down with a zero-duration timer — the
/// flutter_test binding then fails the test for a pending timer at disposal.
/// Those two screens have their own tests (inventory_screen_test.dart,
/// khata_list_test.dart); what is unverified here is only that the shell hosts
/// them, which the rail-destination assertions cover.
Future<void> _pumpShell(WidgetTester tester, Harness h,
    {ShellSection? initial}) async {
  // Tall enough to lay out the whole Settings page, which has grown
  // sections (shop details, licences, backup, restore, FCO, sync).
  tester.view.physicalSize = const Size(1800, 2800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(wrapScreen(
    h,
    AppShell(initialSection: initial),
    theme: AppTheme.light(),
  ));
  await tester.pumpAndSettle();
}

void main() {
  late Harness h;

  setUp(() async => h = await newHarness());
  tearDown(() async => h.close());

  testWidgets('offers every section in the rail, both sides of the business',
      (tester) async {
    await _pumpShell(tester, h);

    final rail =
        tester.widget<NavigationRail>(find.byKey(const Key('app-shell-rail')));
    expect(rail.destinations, hasLength(8));

    // Rail labels are the navigation vocabulary from the ARB.
    for (final label in [
      'Dashboard',
      'New Bill',
      'Khata',
      'Collections',
      'Suppliers',
      'Inventory',
      'Reports',
      'Settings',
    ]) {
      expect(find.text(label), findsWidgets, reason: label);
    }
  });

  testWidgets('starts on the dashboard', (tester) async {
    await _pumpShell(tester, h);

    expect(find.text('Today\'s sales'), findsOneWidget);
    final rail =
        tester.widget<NavigationRail>(find.byKey(const Key('app-shell-rail')));
    expect(rail.selectedIndex, ShellSection.dashboard.index);
  });

  testWidgets('the rail switches to reports', (tester) async {
    await _pumpShell(tester, h);

    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();

    expect(find.text('FCO stock register'), findsWidgets);
    expect(find.text('Today\'s sales'), findsNothing);
    final rail =
        tester.widget<NavigationRail>(find.byKey(const Key('app-shell-rail')));
    expect(rail.selectedIndex, ShellSection.reports.index);
  });

  testWidgets('settings is reachable and shows the local-only sync state',
      (tester) async {
    await _pumpShell(tester, h);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Receipt printer'), findsOneWidget);
    expect(find.textContaining('no backend configured'), findsOneWidget);
  });

  testWidgets('keeps a visited section alive when switching away and back',
      (tester) async {
    await _pumpShell(tester, h);

    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('reports-from')), '2026-01-01');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reports'));
    await tester.pumpAndSettle();

    // Half-entered work (here a date range; in practice a half-built bill)
    // must survive navigation.
    expect(find.text('2026-01-01'), findsOneWidget);
  });

  testWidgets('can open directly on a section other than the dashboard',
      (tester) async {
    await _pumpShell(tester, h, initial: ShellSection.reports);

    expect(find.text('Day book'), findsWidgets);
  });
}
