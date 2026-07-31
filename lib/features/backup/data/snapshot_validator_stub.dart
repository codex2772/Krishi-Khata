// WEB branch of the conditional export in `snapshot_validator.dart`.
// No `dart:ffi`, no `package:sqlite3` — that is the point of the file.

import '../domain/restore.dart';

bool canRestoreOnThisPlatform() => false;

Future<SnapshotValidation> validateSnapshot(String path) async =>
    const SnapshotValidation(
      SnapshotVerdict.unsupportedPlatform,
      detail: 'Restore is available in the desktop app only.',
    );
