import '../../../core/platform/export_folder.dart';
import 'csv.dart';

import 'dart:io';

/// Result of writing a report to disk.
class ExportResult {
  const ExportResult({required this.ok, this.path, this.detail});

  final bool ok;
  final String? path;
  final String? detail;
}

/// Writes a report to a CSV file in the shared export folder.
///
/// Headers and cell text are passed in already localized — a CSV an inspector
/// or an accountant reads is user-facing, so it obeys CLAUDE.md §9 like any
/// screen does.
class ReportExporter {
  const ReportExporter(this.folder);

  final ExportFolder folder;

  /// Write [rows] (first row = header) as `<baseName>-<timestamp>.csv`.
  Future<ExportResult> writeCsv(
      String baseName, List<List<String>> rows) async {
    try {
      final dir = await folder.ensure();
      if (dir == null) {
        return const ExportResult(
          ok: false,
          detail: 'No export folder is set.',
        );
      }
      final path =
          ExportFolder.join(dir, '$baseName-${ExportFolder.stamp()}.csv');
      File(path).writeAsStringSync(Csv.encode(rows));
      return ExportResult(ok: true, path: path);
    } catch (e) {
      return ExportResult(ok: false, detail: '$e');
    }
  }
}
