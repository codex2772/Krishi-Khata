import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'append_only_guard.dart';
import 'database.dart';

/// Opens the local Drift database directly on SQLite, **without PowerSync**, with
/// Drift managing the schema. Used for the PowerSync-free local path (dev
/// running with no backend configured, and tests). The append-only guard is
/// installed identically to the PowerSync path, so ledger immutability holds
/// regardless of how the DB was opened (CLAUDE.md §4).
AppDatabase openLocalDatabase({File? file}) {
  final QueryExecutor base =
      file == null ? NativeDatabase.memory() : NativeDatabase(file);
  return AppDatabase(
    base.interceptWith(AppendOnlyGuard()),
    driftManagesSchema: true,
  );
}
