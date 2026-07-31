import 'package:drift/drift.dart';

import '../../data/local/database.dart';

/// Offline-safe invoice numbering (CLAUDE.md §10).
///
/// Format: `<prefix>-<deviceCode>-<seq>`, e.g. `INV-A7-00042`.
///  - `seq` is a device-local monotonic counter in the LOCAL-ONLY
///    `local_counters` table (never synced), so no two invoices on the same
///    device collide.
///  - `deviceCode` (short, stable per device) guarantees uniqueness ACROSS
///    devices without any coordination, even fully offline.
///
/// The server may additionally stamp a canonical display number at sync time,
/// but this device-side value is always unique and human-usable immediately.
class InvoiceNumberService {
  InvoiceNumberService(
    this._db, {
    required this.prefix,
    required this.deviceCode,
  });

  final AppDatabase _db;
  final String prefix;
  final String deviceCode;

  static const _counterId = 'invoice_seq';

  /// Atomically allocate the next invoice number.
  Future<String> next() async {
    final seq = await _db.transaction<int>(() async {
      final now = DateTime.now().toUtc().toIso8601String();
      final row = await _db.customSelect(
        'SELECT value FROM local_counters WHERE id = ?',
        variables: [const Variable<String>(_counterId)],
      ).getSingleOrNull();

      if (row == null) {
        await _db.customInsert(
          'INSERT INTO local_counters (id, value, updated_at) VALUES (?, 1, ?)',
          variables: [
            const Variable<String>(_counterId),
            Variable<String>(now)
          ],
        );
        return 1;
      }
      final nextVal = row.read<int>('value') + 1;
      await _db.customUpdate(
        'UPDATE local_counters SET value = ?, updated_at = ? WHERE id = ?',
        variables: [
          Variable<int>(nextVal),
          Variable<String>(now),
          const Variable<String>(_counterId),
        ],
      );
      return nextVal;
    });

    return '$prefix-$deviceCode-${seq.toString().padLeft(5, '0')}';
  }
}
