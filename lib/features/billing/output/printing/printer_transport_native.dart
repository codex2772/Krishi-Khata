// NATIVE branch of the conditional export in `printer_transport.dart`. Selected
// whenever `dart.library.ffi` is available, i.e. every non-web target.
//
// This is the only file outside `windows_raw_printer.dart` that references the
// Win32 transport, and it is unreachable from a web build.

import 'dart:io';

import 'receipt_printer.dart';
import 'unsupported_printer.dart';
import 'windows_raw_printer.dart';

/// The transport for the current platform. Windows gets the real spooler/serial
/// implementation; every other native host reports unsupported, because the MVP
/// printing target is Windows desktop.
ReceiptPrinter defaultReceiptPrinter() =>
    Platform.isWindows ? const WindowsRawPrinter() : const UnsupportedPrinter();
