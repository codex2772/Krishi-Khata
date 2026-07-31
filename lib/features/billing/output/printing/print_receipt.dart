import '../../../../core/config/config_keys.dart';
import '../../../../core/config/config_service.dart';
import '../../../../l10n/app_localizations.dart';
// The conditional barrel, never `windows_raw_printer.dart` directly — this file
// is on the web build's import path via bill_of_supply_view.dart.
import 'printer_transport.dart';

export 'printer_transport.dart'
    show PrintOutcome, PrintResult, ReceiptPrinter, defaultReceiptPrinter;

/// Send encoded ESC/POS [bytes] to the configured device.
///
/// The printer target lives in the `settings` table (CLAUDE.md §8), never in
/// code: blank printer name = the Windows default printer; a serial port set
/// means bypass the spooler. Pass [printer] to substitute the transport.
Future<PrintResult> printReceipt(
  List<int> bytes, {
  required ConfigService config,
  ReceiptPrinter? printer,
}) async {
  final target = printer ?? defaultReceiptPrinter();
  return target.printRaw(
    bytes,
    printerName: await config.getString(ConfigKeys.printerName),
    serialPort: await config.getString(ConfigKeys.printerSerialPort),
    baudRate: await config.getInt(ConfigKeys.printerBaudRate) ?? 19200,
  );
}

/// Turn a [PrintResult] into the message the shopkeeper sees. Every branch is
/// distinguishable — a job that did not print never reads like one that did.
String describePrintResult(PrintResult result, AppLocalizations l10n) {
  switch (result.outcome) {
    case PrintOutcome.printed:
      return l10n.printSucceeded(result.target ?? '');
    case PrintOutcome.noPrinter:
      return l10n.printNoPrinter;
    case PrintOutcome.unsupportedPlatform:
      return l10n.printUnsupported;
    case PrintOutcome.failed:
      return l10n.printFailed(result.detail ?? '');
  }
}
