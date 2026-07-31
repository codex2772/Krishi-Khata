import 'package:drift/drift.dart';

import '../../../data/local/database.dart';

/// A customer with their DERIVED outstanding (Σ signed `ledger_entries`, never a
/// stored balance — CLAUDE.md §4-5). Positive = the farmer owes the shop.
class CustomerOutstanding {
  final Customer customer;
  final int outstandingPaise;
  const CustomerOutstanding({
    required this.customer,
    required this.outstandingPaise,
  });

  bool get owes => outstandingPaise > 0;
}

/// Read model for the khata customer list. The outstanding is computed by
/// summing the ledger; the list is sorted by it (highest udhaar first) so the
/// shopkeeper sees who to chase at a glance.
class KhataRepository {
  KhataRepository(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  /// Live list of customers with derived outstanding, sorted highest-first then
  /// by name. [query] filters by name / phone / village.
  Stream<List<CustomerOutstanding>> watchByOutstanding({String query = ''}) {
    final bal = _db.ledgerEntries.amountPaise.sum();
    final q = _db.select(_db.customers).join([
      leftOuterJoin(
        _db.ledgerEntries,
        _db.ledgerEntries.customerId.equalsExp(_db.customers.id),
      ),
    ])
      ..where(_db.customers.storeId.equals(storeId) &
          _db.customers.deletedAt.isNull());

    final term = query.trim();
    if (term.isNotEmpty) {
      final like = '%$term%';
      q.where(_db.customers.name.like(like) |
          _db.customers.phone.like(like) |
          _db.customers.village.like(like));
    }

    q
      ..addColumns([bal])
      ..groupBy([_db.customers.id]);

    return q.watch().map((rows) {
      final list = rows
          .map((r) => CustomerOutstanding(
                customer: r.readTable(_db.customers),
                outstandingPaise: r.read(bal) ?? 0,
              ))
          .toList();
      // Sort in Dart: highest outstanding first, then name. (Avoids ordering by
      // an aggregate in SQL and keeps the intent obvious.)
      list.sort((a, b) {
        final byBalance = b.outstandingPaise.compareTo(a.outstandingPaise);
        return byBalance != 0
            ? byBalance
            : a.customer.name
                .toLowerCase()
                .compareTo(b.customer.name.toLowerCase());
      });
      return list;
    });
  }
}
