/// Platform-neutral restore types. No `dart:ffi`, no `package:sqlite3` — those
/// live behind the conditional export in `snapshot_validator.dart` so the web
/// preview keeps compiling.
library;

/// A backup snapshot found in the backup folder.
class SnapshotInfo {
  const SnapshotInfo({
    required this.path,
    required this.fileName,
    required this.takenAt,
    required this.sizeBytes,
    this.sequence = 0,
  });

  final String path;
  final String fileName;

  /// Parsed from the filename stamp (`krishi-khata-20260731-142530.db`), which
  /// is the moment the backup was taken. Falls back to the file's mtime.
  final DateTime takenAt;
  final int sizeBytes;

  /// Disambiguates backups taken within the same second: 0 for the first,
  /// 1 for `…-2.db`, and so on. Keeps ordering deterministic without
  /// fabricating a more precise timestamp than we actually have.
  final int sequence;

  /// `1.4 MB` — snapshots are small, so one decimal is plenty.
  String get sizeLabel {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// Why a snapshot was rejected, or that it passed.
enum SnapshotVerdict {
  /// Opens, passes `PRAGMA integrity_check`, and has the expected tables.
  valid,

  /// Not a SQLite database, or truncated / corrupt.
  unreadable,

  /// Opens, but does not look like a Krishi Khata database.
  wrongSchema,

  /// A genuine Krishi Khata backup, but from a version of the app before some
  /// tables existed. Restoring it would leave the app missing tables, so it is
  /// refused rather than half-applied (docs/DECISIONS.md §22).
  outdatedSchema,

  /// This platform cannot validate or restore (web preview).
  unsupportedPlatform,
}

/// The outcome of validating a candidate snapshot, plus a plain-language
/// summary of what it holds so the user can tell one backup from another.
class SnapshotValidation {
  const SnapshotValidation(
    this.verdict, {
    this.detail,
    this.customerCount = 0,
    this.ledgerEntryCount = 0,
    this.stockMovementCount = 0,
    this.productCount = 0,
  });

  final SnapshotVerdict verdict;
  final String? detail;

  final int customerCount;
  final int ledgerEntryCount;
  final int stockMovementCount;
  final int productCount;

  bool get ok => verdict == SnapshotVerdict.valid;
}

/// How a restore attempt ended.
enum RestoreOutcome {
  /// Validated, safety copy written, snapshot staged. Takes effect on restart.
  staged,

  /// The chosen file is not a usable Krishi Khata snapshot. Nothing was touched.
  rejected,

  /// Sync is connected — restore is not permitted (docs/DECISIONS.md §15).
  blockedBySync,

  /// No backup folder configured, or it holds no snapshots.
  noSnapshots,

  /// Something failed while staging. The live database was NOT modified.
  failed,

  /// Web preview: no restore transport.
  unsupportedPlatform,
}

class RestoreResult {
  const RestoreResult(
    this.outcome, {
    this.detail,
    this.safetyBackupPath,
    this.stagedPath,
    this.outdated = false,
  });

  final RestoreOutcome outcome;
  final String? detail;

  /// Where the CURRENT database was copied before anything was staged.
  final String? safetyBackupPath;
  final String? stagedPath;

  /// True when the snapshot was a genuine backup from an older app version.
  /// The UI says so plainly instead of implying the file is corrupt.
  final bool outdated;

  bool get ok => outcome == RestoreOutcome.staged;
}

/// What `applyPendingRestore` did at startup.
class RestoreApplied {
  const RestoreApplied({
    required this.applied,
    this.restoredFrom,
    this.preRestoreBackupPath,
    this.detail,
  });

  final bool applied;
  final String? restoredFrom;

  /// The copy of the database as it was immediately before being overwritten —
  /// the thing that makes a mistaken restore itself recoverable.
  final String? preRestoreBackupPath;
  final String? detail;

  static const none = RestoreApplied(applied: false);
}
