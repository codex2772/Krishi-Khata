import 'dart:convert';
import 'dart:io';

import '../../../core/platform/export_folder.dart';
import '../domain/restore.dart';
import 'backup_service.dart';
import 'snapshot_validator.dart';

/// Restoring a shop's database from a backup snapshot.
///
/// ## Why this is staged rather than immediate
///
/// The live database is open: Drift holds it, and under PowerSync the
/// connection is owned by the sync engine. Overwriting the file underneath an
/// open SQLite connection is how you corrupt a database — the page cache and
/// the WAL still describe the *old* file. So a restore is done in two halves:
///
///   1. **Stage** (app running): validate the snapshot in isolation, take a
///      safety backup of the current data, copy the snapshot to a staging path.
///      Nothing about the live database changes.
///   2. **Apply** (next launch, before anything opens the database): copy the
///      live file aside, swap the staged file into place, clear the staging
///      marker.
///
/// At no point is a half-written database left behind: until the swap in step 2
/// the original is untouched, and the swap itself happens with nothing open.
///
/// ## Sync
///
/// Restore is refused while sync is connected — see docs/DECISIONS.md §15 for
/// the reasoning and the failure mode that rule avoids.
class RestoreService {
  RestoreService({
    required this.folder,
    required this.backup,
    required this.databasePath,
  });

  final ExportFolder folder;
  final BackupService backup;

  /// Absolute path of the live database file. Null in a build with no file-
  /// backed database (the web preview, tests over an in-memory DB).
  final String? databasePath;

  /// Snapshots are `krishi-khata-<stamp>.db`; pre-restore safety copies are
  /// `pre-restore-<stamp>.db`. Both are restorable — the second is what makes a
  /// mistaken restore recoverable.
  static final _snapshotPattern =
      RegExp(r'^(krishi-khata|pre-restore)-(\d{8})-(\d{6})(?:-(\d+))?\.db$');

  static String stagedPathFor(String databasePath) =>
      '$databasePath.restore-pending';
  static String _sidecarPathFor(String databasePath) =>
      '$databasePath.restore-pending.json';

  /// Every snapshot in the backup folder, newest first.
  Future<List<SnapshotInfo>> listSnapshots() async {
    final dir = await folder.resolve();
    if (dir == null || !dir.existsSync()) return const [];

    final out = <SnapshotInfo>[];
    for (final entity in dir.listSync()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      final match = _snapshotPattern.firstMatch(name);
      if (match == null) continue;
      out.add(SnapshotInfo(
        path: entity.path,
        fileName: name,
        takenAt: _parseStamp(match.group(2)!, match.group(3)!) ??
            entity.lastModifiedSync(),
        sizeBytes: entity.lengthSync(),
        sequence: int.tryParse(match.group(4) ?? '') ?? 0,
      ));
    }
    out.sort((a, b) {
      final byTime = b.takenAt.compareTo(a.takenAt);
      return byTime != 0 ? byTime : b.sequence.compareTo(a.sequence);
    });
    return out;
  }

  static DateTime? _parseStamp(String date, String time) {
    final iso = '${date.substring(0, 4)}-${date.substring(4, 6)}-'
        '${date.substring(6, 8)}T${time.substring(0, 2)}:'
        '${time.substring(2, 4)}:${time.substring(4, 6)}';
    return DateTime.tryParse(iso);
  }

  /// Read a snapshot's contents without touching anything, so the UI can tell
  /// the user what they are about to bring back.
  Future<SnapshotValidation> inspect(String snapshotPath) =>
      validateSnapshot(snapshotPath);

  /// Validate → safety-backup → stage. The live database is not modified.
  ///
  /// [syncConnected] must be the app's real sync state; passing false when sync
  /// is live is exactly the situation docs/DECISIONS.md §15 forbids.
  Future<RestoreResult> prepareRestore(
    String snapshotPath, {
    required bool syncConnected,
  }) async {
    if (!canRestoreOnThisPlatform()) {
      return const RestoreResult(RestoreOutcome.unsupportedPlatform);
    }
    if (syncConnected) {
      return const RestoreResult(RestoreOutcome.blockedBySync);
    }
    final dbPath = databasePath;
    if (dbPath == null) {
      return const RestoreResult(
        RestoreOutcome.failed,
        detail: 'This build has no database file to restore into.',
      );
    }

    // 1. Prove the snapshot is sound BEFORE anything else happens.
    final validation = await validateSnapshot(snapshotPath);
    if (!validation.ok) {
      return RestoreResult(
        RestoreOutcome.rejected,
        detail: validation.detail,
        outdated: validation.verdict == SnapshotVerdict.outdatedSchema,
      );
    }

    // 2. Back up what is about to be replaced. A restore the user regrets must
    //    itself be undoable.
    final safety = await backup.backupNow();
    if (!safety.ok) {
      return RestoreResult(
        RestoreOutcome.failed,
        detail: 'Could not back up the current data first '
            '(${safety.detail ?? safety.outcome.name}). Nothing was changed.',
      );
    }

    // 3. Stage a copy. Staging a copy rather than pointing at the original
    //    means a snapshot deleted or edited before restart cannot break us.
    try {
      final staged = File(stagedPathFor(dbPath));
      if (staged.existsSync()) staged.deleteSync();
      File(snapshotPath).copySync(staged.path);

      final dir = await folder.resolve();
      File(_sidecarPathFor(dbPath)).writeAsStringSync(jsonEncode({
        'source': snapshotPath,
        'stagedAt': DateTime.now().toUtc().toIso8601String(),
        'backupFolder': dir?.path,
      }));

      return RestoreResult(
        RestoreOutcome.staged,
        safetyBackupPath: safety.dbPath,
        stagedPath: staged.path,
      );
    } catch (e) {
      return RestoreResult(RestoreOutcome.failed, detail: '$e');
    }
  }

  /// Whether a restore is waiting to be applied on next launch.
  static bool hasPendingRestore(String databasePath) =>
      File(stagedPathFor(databasePath)).existsSync();

  /// Discard a staged restore without applying it.
  static void cancelPendingRestore(String databasePath) {
    for (final path in [
      stagedPathFor(databasePath),
      _sidecarPathFor(databasePath),
    ]) {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    }
  }

  /// **Call at startup, before the database is opened.**
  ///
  /// Re-validates the staged file (it has been sitting on disk since the app
  /// last ran), copies the live database aside, then swaps. Returns
  /// [RestoreApplied.none] when there is nothing pending.
  ///
  /// If anything fails the staged file is dropped and the live database is left
  /// exactly as it was — a failed restore is a no-op, never a partial one.
  static Future<RestoreApplied> applyPendingRestore(String databasePath) async {
    final staged = File(stagedPathFor(databasePath));
    if (!staged.existsSync()) return RestoreApplied.none;

    final sidecar = File(_sidecarPathFor(databasePath));
    Map<String, dynamic> meta = const {};
    if (sidecar.existsSync()) {
      try {
        meta = jsonDecode(sidecar.readAsStringSync()) as Map<String, dynamic>;
      } catch (_) {/* metadata is a nicety, not a precondition */}
    }

    // Re-validate: the file could have been truncated by a full disk or a
    // crash between staging and now.
    final validation = await validateSnapshot(staged.path);
    if (!validation.ok) {
      cancelPendingRestore(databasePath);
      return RestoreApplied(
        applied: false,
        detail: 'Staged backup was no longer valid '
            '(${validation.detail ?? validation.verdict.name}); '
            'your data was left unchanged.',
      );
    }

    try {
      final live = File(databasePath);
      String? preRestorePath;

      if (live.existsSync()) {
        // The database is closed at this point, so a plain file copy is a
        // consistent copy. This is the guaranteed safety net: it is taken at
        // the exact moment of overwrite.
        final folderPath = meta['backupFolder'] as String? ?? live.parent.path;
        final dir = Directory(folderPath);
        if (!dir.existsSync()) dir.createSync(recursive: true);
        preRestorePath = ExportFolder.join(dir,
            'pre-restore-${ExportFolder.uniqueStamp(dir, 'pre-restore')}.db');
        live.copySync(preRestorePath);
      }

      // A stale WAL/SHM would be replayed over the freshly restored file and
      // silently reintroduce the old pages. They must go.
      for (final suffix in ['-wal', '-shm']) {
        final f = File('$databasePath$suffix');
        if (f.existsSync()) f.deleteSync();
      }

      staged.copySync(databasePath);
      cancelPendingRestore(databasePath);

      return RestoreApplied(
        applied: true,
        restoredFrom: meta['source'] as String?,
        preRestoreBackupPath: preRestorePath,
      );
    } catch (e) {
      // Leave the staged file in place: the live database is still the original
      // and the user can retry rather than lose the snapshot.
      return RestoreApplied(applied: false, detail: '$e');
    }
  }
}
