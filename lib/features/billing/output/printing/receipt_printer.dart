// Platform-neutral printing types. This file must stay free of `dart:ffi`,
// `dart:io`, `win32` and anything else a web build cannot compile — it is on the
// import path of every consumer, including the dart2js web preview.
//
// The transport itself is chosen in `printer_transport.dart` via a conditional
// export, so the Win32 implementation is never reachable from web.

/// What actually happened when we tried to print. Deliberately not a bool: the
/// UI must be able to say *why* nothing came out, and must never render
/// "printed" for a job that was only encoded.
enum PrintOutcome {
  /// Bytes were accepted by the spooler / serial port.
  printed,

  /// Windows, but no printer is installed / the named printer was not found.
  noPrinter,

  /// A printer was found but the write failed (offline, out of paper, denied).
  failed,

  /// Not Windows — or a web build, which has no printer transport at all. The
  /// MVP target is Windows desktop.
  unsupportedPlatform,
}

/// Result of a print attempt. [detail] carries the OS-level reason for display
/// in the error path — it is not localized because it is diagnostic text.
class PrintResult {
  const PrintResult(this.outcome, {this.detail, this.target});

  final PrintOutcome outcome;
  final String? detail;

  /// Which device was used/attempted (printer name or COM port).
  final String? target;

  bool get ok => outcome == PrintOutcome.printed;

  @override
  String toString() =>
      'PrintResult($outcome, target: $target, detail: $detail)';
}

/// Sends already-encoded ESC/POS bytes to a physical device.
abstract class ReceiptPrinter {
  /// [printerName] — blank uses the Windows default printer.
  /// [serialPort]  — e.g. `COM3`; when set, bypasses the spooler entirely.
  Future<PrintResult> printRaw(
    List<int> bytes, {
    String? printerName,
    String? serialPort,
    int baudRate,
  });
}
