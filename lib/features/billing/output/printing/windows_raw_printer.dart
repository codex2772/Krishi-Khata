// ============================================================================
// UNVERIFIED ON HARDWARE — the one clearly-marked seam (docs/STATUS.md §3).
//
// This is a real transport, not a stub: it calls the Win32 print spooler and
// the serial API through `package:win32` FFI and reports the OS's actual return
// codes. What it has NOT had is a single execution. At the time of writing the
// repo has no `windows/` runner, so this file has never been compiled for
// Windows, and no thermal printer has ever been attached. Its Dart API surface
// is checked by `flutter analyze`; its runtime behaviour is checked by nothing.
//
// To verify (needs a Windows machine + an 80mm ESC/POS printer):
//   1. flutter create . --platforms=windows,android
//   2. Install the printer so it appears in Windows "Printers & scanners"
//      (USB thermal printers install as a normal Windows printer), OR note its
//      COM port if it presents as serial.
//   3. Settings → set Printer name (blank = Windows default) or Serial port.
//   4. Make a bill → Print. A failure here surfaces as a visible error with the
//      Win32 detail string; it will not be reported as success.
//
// Two paths, because thermal printers ship both ways:
//   * SPOOLER (default) — OpenPrinter/StartDocPrinter with the "RAW" datatype
//     hands bytes to the installed driver untouched. This is the "Windows print
//     driver" route.
//   * SERIAL — CreateFile on \\.\COMn + SetCommState + WriteFile, for printers
//     exposed as a COM port.
//
// No platform plugin and no native runner code of our own is involved: win32 is
// pure Dart FFI, which is why this could be added without a windows/ directory.
// ============================================================================

import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'receipt_printer.dart';

class WindowsRawPrinter implements ReceiptPrinter {
  const WindowsRawPrinter();

  @override
  Future<PrintResult> printRaw(
    List<int> bytes, {
    String? printerName,
    String? serialPort,
    int baudRate = 19200,
  }) async {
    final port = serialPort?.trim() ?? '';
    if (port.isNotEmpty) {
      return _writeSerial(bytes, port: port, baudRate: baudRate);
    }
    return _writeSpooler(bytes, printerName: printerName?.trim() ?? '');
  }

  // --- Spooler (RAW datatype) ----------------------------------------------

  PrintResult _writeSpooler(List<int> bytes, {required String printerName}) {
    final name = printerName.isEmpty ? _defaultPrinterName() : printerName;
    if (name == null || name.isEmpty) {
      return const PrintResult(
        PrintOutcome.noPrinter,
        detail: 'No printer name given and Windows has no default printer.',
      );
    }

    final pName = name.toNativeUtf16();
    final phPrinter = calloc<IntPtr>();
    final docName = 'Krishi Khata receipt'.toNativeUtf16();
    final dataType = 'RAW'.toNativeUtf16();
    final docInfo = calloc<DOC_INFO_1>();
    final buffer = calloc<Uint8>(bytes.length);
    final written = calloc<Uint32>();

    try {
      if (OpenPrinter(pName, phPrinter, nullptr) == 0) {
        return PrintResult(
          PrintOutcome.noPrinter,
          target: name,
          detail: 'OpenPrinter failed (error ${GetLastError()}).',
        );
      }
      final hPrinter = phPrinter.value;

      try {
        docInfo.ref
          ..pDocName = docName
          ..pOutputFile = nullptr
          ..pDatatype = dataType;

        // Level 1 + DOC_INFO_1. RAW means "do not let the driver reinterpret
        // these bytes" — essential, they are ESC/POS control codes.
        if (StartDocPrinter(hPrinter, 1, docInfo.cast()) == 0) {
          return PrintResult(
            PrintOutcome.failed,
            target: name,
            detail: 'StartDocPrinter failed (error ${GetLastError()}).',
          );
        }
        if (StartPagePrinter(hPrinter) == 0) {
          EndDocPrinter(hPrinter);
          return PrintResult(
            PrintOutcome.failed,
            target: name,
            detail: 'StartPagePrinter failed (error ${GetLastError()}).',
          );
        }

        buffer.asTypedList(bytes.length).setAll(0, bytes);
        final ok = WritePrinter(hPrinter, buffer, bytes.length, written);

        EndPagePrinter(hPrinter);
        EndDocPrinter(hPrinter);

        if (ok == 0) {
          return PrintResult(
            PrintOutcome.failed,
            target: name,
            detail: 'WritePrinter failed (error ${GetLastError()}).',
          );
        }
        if (written.value != bytes.length) {
          return PrintResult(
            PrintOutcome.failed,
            target: name,
            detail: 'Short write: ${written.value}/${bytes.length} bytes.',
          );
        }
        return PrintResult(PrintOutcome.printed, target: name);
      } finally {
        ClosePrinter(hPrinter);
      }
    } finally {
      calloc
        ..free(pName)
        ..free(phPrinter)
        ..free(docName)
        ..free(dataType)
        ..free(docInfo)
        ..free(buffer)
        ..free(written);
    }
  }

  String? _defaultPrinterName() {
    final size = calloc<Uint32>()..value = 256;
    final buffer = calloc<Uint16>(256).cast<Utf16>();
    try {
      if (GetDefaultPrinter(buffer, size) == 0) return null;
      return buffer.toDartString();
    } finally {
      calloc
        ..free(size)
        ..free(buffer);
    }
  }

  // --- Serial (COM port) ----------------------------------------------------

  PrintResult _writeSerial(
    List<int> bytes, {
    required String port,
    required int baudRate,
  }) {
    // The \\.\ prefix is required for COM10 and above; harmless below it.
    final path = '\\\\.\\$port'.toNativeUtf16();
    final dcb = calloc<DCB>();
    final buffer = calloc<Uint8>(bytes.length);
    final written = calloc<Uint32>();

    try {
      final handle = CreateFile(
        path,
        GENERIC_WRITE,
        0, // no sharing
        nullptr,
        OPEN_EXISTING,
        0,
        NULL,
      );
      if (handle == INVALID_HANDLE_VALUE) {
        return PrintResult(
          PrintOutcome.noPrinter,
          target: port,
          detail: 'Could not open $port (error ${GetLastError()}).',
        );
      }

      try {
        dcb.ref.DCBlength = sizeOf<DCB>();
        if (GetCommState(handle, dcb) == 0) {
          return PrintResult(
            PrintOutcome.failed,
            target: port,
            detail: 'GetCommState failed (error ${GetLastError()}).',
          );
        }
        // 8-N-1 at the configured baud — the near-universal ESC/POS default.
        dcb.ref
          ..BaudRate = baudRate
          ..ByteSize = 8
          ..Parity = NOPARITY
          ..StopBits = ONESTOPBIT;
        if (SetCommState(handle, dcb) == 0) {
          return PrintResult(
            PrintOutcome.failed,
            target: port,
            detail: 'SetCommState failed (error ${GetLastError()}).',
          );
        }

        buffer.asTypedList(bytes.length).setAll(0, bytes);
        final ok = WriteFile(handle, buffer, bytes.length, written, nullptr);
        if (ok == 0) {
          return PrintResult(
            PrintOutcome.failed,
            target: port,
            detail: 'WriteFile failed (error ${GetLastError()}).',
          );
        }
        if (written.value != bytes.length) {
          return PrintResult(
            PrintOutcome.failed,
            target: port,
            detail: 'Short write: ${written.value}/${bytes.length} bytes.',
          );
        }
        return PrintResult(PrintOutcome.printed, target: port);
      } finally {
        CloseHandle(handle);
      }
    } finally {
      calloc
        ..free(path)
        ..free(dcb)
        ..free(buffer)
        ..free(written);
    }
  }
}
