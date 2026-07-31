import 'receipt_printer.dart';

/// Used on every non-Windows host. Returns [PrintOutcome.unsupportedPlatform]
/// so the UI reports the truth instead of a success-shaped message.
class UnsupportedPrinter implements ReceiptPrinter {
  const UnsupportedPrinter();

  @override
  Future<PrintResult> printRaw(
    List<int> bytes, {
    String? printerName,
    String? serialPort,
    int baudRate = 19200,
  }) async =>
      const PrintResult(
        PrintOutcome.unsupportedPlatform,
        detail: 'Receipt printing is implemented for Windows only.',
      );
}
