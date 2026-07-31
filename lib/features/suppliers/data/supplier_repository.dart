import 'package:drift/drift.dart';

import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';

class SupplierDraft {
  final String name;
  final String? phone;
  final String? gstin;

  const SupplierDraft({required this.name, this.phone, this.gstin});
}

/// A supplier with their DERIVED payable (Σ signed `supplier_ledger_entries`,
/// never a stored balance — CLAUDE.md §4-5). Positive = the shop owes them.
class SupplierPayable {
  final Supplier supplier;
  final int payablePaise;

  const SupplierPayable({required this.supplier, required this.payablePaise});

  bool get owed => payablePaise > 0;
}

/// Supplier master CRUD + the payables read model.
///
/// Deliberately shaped like `CustomerRepository` / `KhataRepository`: the two
/// sides of the business are the same problem pointed in opposite directions.
class SupplierRepository {
  SupplierRepository(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  Future<String> create(SupplierDraft d) async {
    final id = Ids.newId();
    final now = nowIso();
    await _db.into(_db.suppliers).insert(SuppliersCompanion.insert(
          id: id,
          storeId: storeId,
          name: d.name.trim(),
          createdAt: now,
          updatedAt: now,
          phone: Value(d.phone?.trim()),
          gstin: Value(d.gstin?.trim()),
        ));
    return id;
  }

  Future<void> update(String id, SupplierDraft d) async {
    await (_db.update(_db.suppliers)..where((s) => s.id.equals(id))).write(
      SuppliersCompanion(
        name: Value(d.name.trim()),
        phone: Value(d.phone?.trim()),
        gstin: Value(d.gstin?.trim()),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  /// Soft-delete (master table — CLAUDE.md §6). The ledger is untouched.
  Future<void> softDelete(String id) async {
    await (_db.update(_db.suppliers)..where((s) => s.id.equals(id)))
        .write(SuppliersCompanion(deletedAt: Value(nowIso())));
  }

  Future<List<Supplier>> all() {
    return (_db.select(_db.suppliers)
          ..where((s) => s.storeId.equals(storeId) & s.deletedAt.isNull())
          ..orderBy([(s) => OrderingTerm(expression: s.name)]))
        .get();
  }

  Future<Supplier?> byId(String id) =>
      (_db.select(_db.suppliers)..where((s) => s.id.equals(id)))
          .getSingleOrNull();

  /// Live list with derived payable, biggest first then by name — the same
  /// "who do I need to deal with" ordering the khata list uses.
  Stream<List<SupplierPayable>> watchByPayable({String query = ''}) {
    final bal = _db.supplierLedgerEntries.amountPaise.sum();
    final q = _db.select(_db.suppliers).join([
      leftOuterJoin(
        _db.supplierLedgerEntries,
        _db.supplierLedgerEntries.supplierId.equalsExp(_db.suppliers.id),
      ),
    ])
      ..where(_db.suppliers.storeId.equals(storeId) &
          _db.suppliers.deletedAt.isNull());

    final term = query.trim();
    if (term.isNotEmpty) {
      final like = '%$term%';
      q.where(_db.suppliers.name.like(like) |
          _db.suppliers.phone.like(like) |
          _db.suppliers.gstin.like(like));
    }

    q
      ..addColumns([bal])
      ..groupBy([_db.suppliers.id]);

    return q.watch().map((rows) {
      final list = rows
          .map((r) => SupplierPayable(
                supplier: r.readTable(_db.suppliers),
                payablePaise: r.read(bal) ?? 0,
              ))
          .toList();
      list.sort((a, b) {
        final byBalance = b.payablePaise.compareTo(a.payablePaise);
        return byBalance != 0
            ? byBalance
            : a.supplier.name
                .toLowerCase()
                .compareTo(b.supplier.name.toLowerCase());
      });
      return list;
    });
  }
}
