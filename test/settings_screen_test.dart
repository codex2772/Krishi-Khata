import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/core/config/locale_controller.dart';
import 'package:krishi_khata/features/settings/ui/settings_screen.dart';

import 'support/harness.dart';

/// Settings is one tall column; give it a desktop-sized surface so the whole
/// form is laid out (the real target is a Windows laptop, not a phone).
Future<void> _pumpSettings(
  WidgetTester tester,
  Harness h, {
  LocaleController? locale,
}) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(wrapScreen(
    h,
    const SettingsScreen(),
    localeController: locale,
  ));
  await tester.pumpAndSettle();
}

void main() {
  late Harness h;

  setUp(() async => h = await newHarness());
  tearDown(() async => h.close());

  testWidgets('language toggle switches the UI and persists the choice',
      (tester) async {
    final locale = LocaleController(config: h.config);
    await _pumpSettings(tester, h, locale: locale);

    // Starts in English (the seeded default), so English labels are showing.
    expect(find.text('Receipt printer'), findsOneWidget);

    await tester.tap(find.text('हिन्दी'));
    await tester.pumpAndSettle();

    expect(locale.locale?.languageCode, 'hi',
        reason: 'the toggle must drive MaterialApp.locale');
    expect(await h.config.getString(ConfigKeys.language), 'hi',
        reason: 'the choice must survive a restart');
  });

  testWidgets('switching back to "follow system" clears the stored language',
      (tester) async {
    final locale =
        LocaleController(config: h.config, initial: const Locale('hi'));
    await _pumpSettings(tester, h, locale: locale);

    await tester.tap(find.text('Follow system'));
    await tester.pumpAndSettle();

    expect(locale.locale, isNull);
    expect(await h.config.getString(ConfigKeys.language), '');
  });

  testWidgets('billing + printer settings round-trip through the config table',
      (tester) async {
    await _pumpSettings(tester, h);

    await tester.enterText(
        find.byKey(const Key('settings-invoice-prefix')), 'BOS');
    await tester.enterText(
        find.byKey(const Key('settings-printer-name')), 'TVS RP 3160');
    await tester.enterText(
        find.byKey(const Key('settings-serial-port')), 'COM3');
    await tester.enterText(find.byKey(const Key('settings-baud-rate')), '9600');

    await tester.tap(find.byKey(const Key('settings-save')));
    await tester.pumpAndSettle();

    expect(await h.config.getString(ConfigKeys.invoicePrefix), 'BOS');
    expect(await h.config.getString(ConfigKeys.printerName), 'TVS RP 3160');
    expect(await h.config.getString(ConfigKeys.printerSerialPort), 'COM3');
    expect(await h.config.getString(ConfigKeys.printerBaudRate), '9600');
  });

  testWidgets('the GST scheme is editable and stored as a config value',
      (tester) async {
    await _pumpSettings(tester, h);

    await tester.tap(find.text('Regular (Tax Invoice)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-save')));
    await tester.pumpAndSettle();

    expect(await h.config.getString(ConfigKeys.gstScheme), 'regular');
  });

  testWidgets('a local-only build says so instead of offering sign-in',
      (tester) async {
    await _pumpSettings(tester, h);

    expect(find.textContaining('no backend configured'), findsOneWidget);
    expect(find.byKey(const Key('settings-sign-out')), findsNothing);
  });
}
