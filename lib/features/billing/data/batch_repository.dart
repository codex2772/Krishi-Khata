import 'package:drift/drift.dart';

import '../../../data/local/database.dart';

/// A batch of a product with its DERIVED on-hand stock (Σ qty_delta_milli, never
/// a stored balance — CLAUDE.md §4).
class BatchStock {
  final ProductBatche batch; // Drift row type for `product_batches`
  final int stockMilli;
  const BatchStock({required this.batch, required this.stockMilli});

  bool get hasStock => stockMilli > 0;
}

/// Reads product batches for the billing batch picker, ordered **FEFO**
/// (First-Expiry-First-Out): the nearest-expiry batch is suggested by default so
/// stock is sold before it lapses, while the shopkeeper can still override.
class BatchRepository {
  BatchRepository(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  /// All non-deleted batches for a product, each with its derived stock, ordered
  /// FEFO: earliest `expiry_date` first, with undated batches last, then oldest
  /// batch first as a stable tie-break.
  Future<List<BatchStock>> forProduct(String productId) async {
    final stock = _db.stockMovements.qtyDeltaMilli.sum();
    final q = _db.select(_db.productBatches).join([
      leftOuterJoin(
        _db.stockMovements,
        _db.stockMovements.batchId.equalsExp(_db.productBatches.id),
      ),
    ])
      ..where(_db.productBatches.storeId.equals(storeId) &
          _db.productBatches.productId.equals(productId) &
          _db.productBatches.deletedAt.isNull())
      ..addColumns([stock])
      ..groupBy([_db.productBatches.id])
      // NULLs sort last under our FEFO order: date ASC puts nearest expiry
      // first; the second key keeps dated batches ahead of undated ones.
      ..orderBy([
        OrderingTerm(expression: _db.productBatches.expiryDate.isNull()),
        OrderingTerm(expression: _db.productBatches.expiryDate),
        OrderingTerm(expression: _db.productBatches.createdAt),
      ]);

    final rows = await q.get();
    return rows
        .map((r) => BatchStock(
              batch: r.readTable(_db.productBatches),
              stockMilli: r.read(stock) ?? 0,
            ))
        .toList();
  }

  /// FEFO suggestion for a line: the nearest-expiry batch that still has stock;
  /// failing that the nearest-expiry batch at all; `null` if the product has no
  /// batches (the sale then records a stock-out with no batch tag).
  Future<BatchStock?> suggestBatch(String productId) async {
    final batches = await forProduct(productId);
    if (batches.isEmpty) return null;
    for (final b in batches) {
      if (b.hasStock) return b;
    }
    return batches.first;
  }
}
