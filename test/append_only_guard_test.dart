import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/data/local/append_only_guard.dart';

void main() {
  group('AppendOnlyGuard.isBlockedStatement', () {
    test('blocks UPDATE on the ledgers', () {
      expect(
        AppendOnlyGuard.isBlockedStatement(
            'UPDATE ledger_entries SET note = ? WHERE id = ?'),
        isTrue,
      );
      expect(
        AppendOnlyGuard.isBlockedStatement(
            'update stock_movements set qty_delta_milli = 0'),
        isTrue,
      );
    });

    test('blocks DELETE on the ledgers', () {
      expect(
        AppendOnlyGuard.isBlockedStatement(
            'DELETE FROM ledger_entries WHERE id = ?'),
        isTrue,
      );
      expect(
        AppendOnlyGuard.isBlockedStatement('  delete from stock_movements'),
        isTrue,
      );
    });

    test('allows INSERT / SELECT on the ledgers', () {
      expect(
        AppendOnlyGuard.isBlockedStatement(
            'INSERT INTO ledger_entries (id) VALUES (?)'),
        isFalse,
      );
      expect(
        AppendOnlyGuard.isBlockedStatement('SELECT * FROM ledger_entries'),
        isFalse,
      );
    });

    test('allows UPDATE / DELETE on non-ledger tables', () {
      expect(
        AppendOnlyGuard.isBlockedStatement(
            'UPDATE customers SET deleted_at = ? WHERE id = ?'),
        isFalse,
      );
      expect(
        AppendOnlyGuard.isBlockedStatement(
            'DELETE FROM sale_items WHERE id = ?'),
        isFalse,
      );
    });

    test('word-boundary: does not fire on lookalike names', () {
      expect(
        AppendOnlyGuard.isBlockedStatement(
            'UPDATE ledger_entries_archive SET x = 1'),
        isFalse,
      );
    });
  });
}
