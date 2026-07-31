import 'package:drift/drift.dart';

import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';

/// Minimal customer master, just enough for billing to attach a customer to a
/// credit/split sale (a khata debit needs a `customer_id`). The full khata slice
/// — customer ledger, statements, payments, reminders — builds on this later.
class CustomerDraft {
  final String name;
  final String? phone;
  final String? village;
  final String? notes;
  const CustomerDraft({
    required this.name,
    this.phone,
    this.village,
    this.notes,
  });
}

class CustomerRepository {
  CustomerRepository(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  /// Create a customer; returns its id.
  Future<String> create(CustomerDraft d) async {
    final id = Ids.newId();
    final now = nowIso();
    await _db.into(_db.customers).insert(CustomersCompanion.insert(
          id: id,
          storeId: storeId,
          name: d.name,
          createdAt: now,
          updatedAt: now,
          phone: Value(d.phone),
          village: Value(d.village),
          notes: Value(d.notes),
        ));
    return id;
  }

  /// Edit an existing customer (master table — a normal UPDATE, allowed).
  Future<void> update(String id, CustomerDraft d) async {
    await (_db.update(_db.customers)..where((t) => t.id.equals(id))).write(
      CustomersCompanion(
        name: Value(d.name),
        phone: Value(d.phone),
        village: Value(d.village),
        notes: Value(d.notes),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  Future<Customer?> getById(String id) =>
      (_db.select(_db.customers)..where((t) => t.id.equals(id)))
          .getSingleOrNull();

  /// Live single-customer stream (statement header reflects edits live).
  Stream<Customer?> watchById(String id) =>
      (_db.select(_db.customers)..where((t) => t.id.equals(id)))
          .watchSingleOrNull();

  /// All non-deleted customers in the store, name-sorted (for the picker).
  Future<List<Customer>> all() => (_db.select(_db.customers)
        ..where((t) => t.storeId.equals(storeId) & t.deletedAt.isNull())
        ..orderBy([(t) => OrderingTerm(expression: t.name)]))
      .get();

  /// Live, filtered customer list. [query] matches name / phone / village.
  Stream<List<Customer>> watch({String query = ''}) {
    final q = _db.select(_db.customers)
      ..where((t) => t.storeId.equals(storeId) & t.deletedAt.isNull());
    final term = query.trim();
    if (term.isNotEmpty) {
      final like = '%$term%';
      q.where(
          (t) => t.name.like(like) | t.phone.like(like) | t.village.like(like));
    }
    q.orderBy([(t) => OrderingTerm(expression: t.name)]);
    return q.watch();
  }
}
