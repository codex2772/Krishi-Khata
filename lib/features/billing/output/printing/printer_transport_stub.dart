// WEB / no-FFI branch of the conditional export in `printer_transport.dart`.
//
// Contains no `dart:ffi`, no `dart:io` and no `win32` — that is the entire point
// of the file. dart2js compiles this instead of the native transport, which is
// what keeps the browser preview building.

import 'receipt_printer.dart';
import 'unsupported_printer.dart';

/// There is no receipt transport in a browser, so every attempt reports
/// [PrintOutcome.unsupportedPlatform] — the same answer macOS gives — rather
/// than a success-shaped message.
ReceiptPrinter defaultReceiptPrinter() => const UnsupportedPrinter();
