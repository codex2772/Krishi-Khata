/// The one import every printing consumer should use.
///
/// Re-exports the platform-neutral types and, via a **conditional export**, the
/// transport factory for the platform actually being compiled:
///
///   * `dart.library.ffi` present (Windows / macOS / Linux / mobile) →
///     `printer_transport_native.dart`, which reaches the Win32 spooler and the
///     serial path.
///   * otherwise (the dart2js web preview) → `printer_transport_stub.dart`,
///     which has no `dart:ffi`, no `win32` and no transport at all.
///
/// The stub branch is why `windows_raw_printer.dart` is never pulled into a web
/// build. Nothing that dart2js compiles may import `win32`, `dart:ffi` or
/// `windows_raw_printer.dart` directly — always come through here.
library;

export 'receipt_printer.dart' show PrintOutcome, PrintResult, ReceiptPrinter;

export 'printer_transport_stub.dart'
    if (dart.library.ffi) 'printer_transport_native.dart'
    show defaultReceiptPrinter;
