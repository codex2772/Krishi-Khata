import 'dart:io';

import '../config/config_keys.dart';
import '../config/config_service.dart';

/// Resolves the one folder backups and CSV exports are written to.
///
/// Deliberately a **configured path**, not a native folder-picker dialog: a
/// picker would add another platform plugin that cannot be verified without the
/// Windows runner, and backup is the feature that must work when nothing else
/// does. The folder is editable in Settings and defaults to the platform
/// documents directory, so a shop that never touches Settings still gets one.
class ExportFolder {
  ExportFolder({
    required this.config,
    Future<Directory> Function()? defaultFolder,
  }) : _defaultFolder = defaultFolder;

  final ConfigService config;
  final Future<Directory> Function()? _defaultFolder;

  /// The configured folder, else the platform default, else null when neither
  /// is available (the state a widget test runs in).
  Future<Directory?> resolve() async {
    final configured =
        (await config.getString(ConfigKeys.backupFolder) ?? '').trim();
    if (configured.isNotEmpty) return Directory(configured);
    if (_defaultFolder == null) return null;
    return _defaultFolder();
  }

  /// Resolve and create the folder, ready to write into.
  Future<Directory?> ensure() async {
    final dir = await resolve();
    if (dir == null) return null;
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// Join a filename onto a directory using the platform separator.
  static String join(Directory dir, String name) =>
      '${dir.path}${Platform.pathSeparator}$name';

  /// `20260731-142530` — sorts chronologically as a filename.
  static String stamp([DateTime? at]) {
    final n = at ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}${two(n.month)}${two(n.day)}-'
        '${two(n.hour)}${two(n.minute)}${two(n.second)}';
  }
}
