/// Validates a candidate snapshot **before** the live database is touched.
///
/// Conditional export, same reason as `printer_transport.dart`: the real
/// implementation opens SQLite through `package:sqlite3`, which pulls in
/// `dart:ffi` and cannot be compiled by dart2js. Nothing that the web build
/// compiles may import `snapshot_validator_native.dart` directly.
library;

export 'snapshot_validator_stub.dart'
    if (dart.library.ffi) 'snapshot_validator_native.dart'
    show validateSnapshot, canRestoreOnThisPlatform;
