import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/features/billing/output/escpos.dart';
import 'package:krishi_khata/features/billing/output/printing/print_receipt.dart';
import 'package:krishi_khata/features/billing/output/printing/unsupported_printer.dart';
import 'package:krishi_khata/l10n/app_localizations.dart';

import 'support/harness.dart';

/// Captures what the transport was asked to send, without touching hardware.
class RecordingPrinter implements ReceiptPrinter {
  RecordingPrinter([this.result = const PrintResult(PrintOutcome.printed)]);

  final PrintResult result;
  List<int>? bytes;
  String? printerName;
  String? serialPort;
  int? baudRate;

  @override
  Future<PrintResult> printRaw(
    List<int> bytes, {
    String? printerName,
    String? serialPort,
    int baudRate = 19200,
  }) async {
    this.bytes = bytes;
    this.printerName = printerName;
    this.serialPort = serialPort;
    this.baudRate = baudRate;
    return result;
  }
}

Future<AppLocalizations> _en() =>
    AppLocalizations.delegate.load(const Locale('en'));

void main() {
  group('printReceipt reads its target from settings, never from code', () {
    late Harness h;
    setUp(() async => h = await newHarness());
    tearDown(() async => h.close());

    test('passes the configured printer name / port / baud to the transport',
        () async {
      await h.config.setString(ConfigKeys.printerName, 'TVS RP 3160');
      await h.config.setString(ConfigKeys.printerSerialPort, 'COM3');
      await h.config.setString(ConfigKeys.printerBaudRate, '9600');
      final printer = RecordingPrinter();

      await printReceipt(const [1, 2, 3], config: h.config, printer: printer);

      expect(printer.printerName, 'TVS RP 3160');
      expect(printer.serialPort, 'COM3');
      expect(printer.baudRate, 9600);
      expect(printer.bytes, const [1, 2, 3]);
    });

    test('falls back to 19200 baud when the setting is absent', () async {
      await h.config.setString(ConfigKeys.printerBaudRate, '');
      final printer = RecordingPrinter();

      await printReceipt(const [0], config: h.config, printer: printer);

      expect(printer.baudRate, 19200);
    });

    test('sends the real ESC/POS bytes, init and cut included', () async {
      final printer = RecordingPrinter();
      final bytes = EscPos.encodeReceipt('KRISHI KENDRA\nTotal Rs 100.00\n');

      await printReceipt(bytes, config: h.config, printer: printer);

      expect(printer.bytes, isNotNull);
      expect(printer.bytes!.take(2), [0x1B, 0x40], reason: 'ESC @ initialise');
      expect(printer.bytes!.skip(printer.bytes!.length - 3), [0x1D, 0x56, 0x00],
          reason: 'GS V 0 full cut');
    });
  });

  group('every print outcome is reported distinctly', () {
    test('a job that did not print never reads like one that did', () async {
      final l10n = await _en();

      final printed = describePrintResult(
          const PrintResult(PrintOutcome.printed, target: 'TVS RP 3160'), l10n);
      final noPrinter =
          describePrintResult(const PrintResult(PrintOutcome.noPrinter), l10n);
      final failed = describePrintResult(
          const PrintResult(PrintOutcome.failed, detail: 'error 1784'), l10n);
      final unsupported = describePrintResult(
          const PrintResult(PrintOutcome.unsupportedPlatform), l10n);

      expect(printed, contains('TVS RP 3160'));
      expect({printed, noPrinter, failed, unsupported}, hasLength(4),
          reason: 'each outcome must be visibly different to the shopkeeper');
      expect(failed, contains('error 1784'),
          reason: 'the OS reason must reach the user');
    });

    test('the non-Windows transport reports unsupported, not success',
        () async {
      final result = await const UnsupportedPrinter().printRaw(const [1, 2, 3]);

      expect(result.outcome, PrintOutcome.unsupportedPlatform);
      expect(result.ok, isFalse);
    });
  });
}
