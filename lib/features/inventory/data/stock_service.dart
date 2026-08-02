import 'package:drift/drift.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/money/quantity.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../../billing/domain/billing.dart';
import '../../suppliers/domain/supplier_ledger.dart';
import '../domain/inventory.dart';

/// One line of a stock-in (purchase). Creates a batch + an append-only
/// `purchase_in` movement. All quantities are base-unit milli; prices are paise.
class StockInLine {
  final String productId;
  final String batchNumber;
  final String? mfgDate; // YYYY-MM-DD
  final String? expiryDate; // YYYY-MM-DD
  final int qtyMilli; // > 0
  final int purchasePricePaise; // per base unit
  final int gstRateBp;

  const StockInLine({
    required this.productId,
    required this.batchNumber,
    this.mfgDate,
    this.expiryDate,
    required this.qtyMilli,
    required this.purchasePricePaise,
    this.gstRateBp = 0,
  });
}

/// One line of a bulk opening-stock entry (mid-season onboarding). Recorded as
/// an `adjustment` movement with source `opening` — no supplier/purchase doc.
class OpeningStockLine {
  final String productId;
  final int qtyMilli;
  final String? batchNumber;
  final String? expiryDate;

  const OpeningStockLine({
    required this.productId,
    required this.qtyMilli,
    this.batchNumber,
    this.expiryDate,
  });
}

/// A product plus its DERIVED stock (never stored). Stock = Σ qty_delta_milli.
class InventoryRow {
  final Product product;
  final int stockMilli;
  const InventoryRow({required this.product, required this.stockMilli});

  bool get isLowStock {
    final r = product.reorderLevelMilli;
    return r != null && stockMilli <= r;
  }
}

class StockService {
  StockService(
    this._db, {
    required this.storeId,
    this.actor = const SingleUserActor(),
  });

  final AppDatabase _db;
  final String storeId;

  /// Who is moving the stock. Receiving stock, correcting a count and writing
  /// stock off are three different permissions — a biller receives deliveries,
  /// but only an owner may declare 50 kg destroyed.
  final Actor actor;

  /// Record a purchase: creates the purchase, a batch + purchase_item per line,
  /// and a `purchase_in` movement per line. Returns the purchase id.
  ///
  /// When the purchase is not fully paid, the unpaid remainder is appended to
  /// the supplier ledger as a `purchase` debit — the payables mirror of a credit
  /// sale writing a khata debit. That needs a supplier: you cannot owe money to
  /// nobody.
  ///
  /// Everything runs in one transaction so a bill, its stock effects and its
  /// payable can never be half-written.
  Future<String> recordStockIn({
    String? supplierId,
    String? supplierInvoiceNo,
    String? purchaseDate,
    String paymentType = PaymentType.cash,
    int? amountPaidPaise,
    required List<StockInLine> lines,
  }) async {
    requirePermission(actor, Perm.stockIn);
    return _db.transaction<String>(() async {
      final now = nowIso();
      final date = purchaseDate ?? todayDate();
      final purchaseId = Ids.newId();

      var total = 0;
      for (final line in lines) {
        total +=
            lineAmountPaise(Quantity(line.qtyMilli), line.purchasePricePaise);
      }

      // Default: paid in full at the counter, which is what a cash purchase is.
      final paid =
          amountPaidPaise ?? (paymentType == PaymentType.cash ? total : 0);
      if (paid < 0) {
        throw ArgumentError('Amount paid cannot be negative.');
      }
      if (paid > total) {
        throw ArgumentError('Amount paid cannot exceed the purchase total.');
      }
      final owed = total - paid;
      if (owed > 0 && (supplierId == null || supplierId.isEmpty)) {
        throw ArgumentError(
            'A purchase on credit needs a supplier to owe the money to.');
      }

      await _db.into(_db.purchases).insert(PurchasesCompanion.insert(
            id: purchaseId,
            storeId: storeId,
            purchaseDate: date,
            totalPaise: total,
            createdAt: now,
            updatedAt: now,
            supplierId: Value(supplierId),
            supplierInvoiceNo: Value(supplierInvoiceNo),
            paymentType: Value(paymentType),
            amountPaidPaise: Value(paid),
            staffId: Value(actor.staffId),
          ));

      // The payable, appended to the supplier ledger (never a stored balance).
      if (owed > 0) {
        await _db
            .into(_db.supplierLedgerEntries)
            .insert(SupplierLedgerEntriesCompanion.insert(
              id: Ids.newId(),
              storeId: storeId,
              supplierId: supplierId!,
              entryDate: date,
              type: SupplierLedgerType.purchase,
              amountPaise: owed, // positive: the shop now owes more
              sourceType: SupplierLedgerSource.purchase,
              createdAt: now,
              sourceId: Value(purchaseId),
              note: Value(supplierInvoiceNo),
              staffId: Value(actor.staffId),
            ));
      }

      for (final line in lines) {
        final batchId = Ids.newId();
        await _db
            .into(_db.productBatches)
            .insert(ProductBatchesCompanion.insert(
              id: batchId,
              storeId: storeId,
              productId: line.productId,
              batchNumber: line.batchNumber,
              createdAt: now,
              updatedAt: now,
              mfgDate: Value(line.mfgDate),
              expiryDate: Value(line.expiryDate),
              purchasePricePaise: Value(line.purchasePricePaise),
              supplierId: Value(supplierId),
            ));

        final lineTotal =
            lineAmountPaise(Quantity(line.qtyMilli), line.purchasePricePaise);
        await _db.into(_db.purchaseItems).insert(PurchaseItemsCompanion.insert(
              id: Ids.newId(),
              storeId: storeId,
              purchaseId: purchaseId,
              productId: line.productId,
              qtyMilli: line.qtyMilli,
              unitPricePaise: line.purchasePricePaise,
              gstRateBp: line.gstRateBp,
              lineTotalPaise: lineTotal,
              createdAt: now,
              updatedAt: now,
              batchId: Value(batchId),
            ));

        await _appendMovement(
          productId: line.productId,
          batchId: batchId,
          type: StockMovementType.purchaseIn,
          qtyDeltaMilli: line.qtyMilli,
          sourceType: StockSource.purchase,
          sourceId: purchaseId,
          date: date,
        );
      }

      return purchaseId;
    });
  }

  /// Bulk opening stock for onboarding. Each line optionally creates a batch and
  /// writes one `adjustment`/`opening` movement.
  Future<void> recordOpeningStock(List<OpeningStockLine> lines) async {
    requirePermission(actor, Perm.stockIn);
    await _db.transaction(() async {
      final now = nowIso();
      final date = todayDate();
      for (final line in lines) {
        String? batchId;
        if (line.batchNumber != null && line.batchNumber!.isNotEmpty) {
          batchId = Ids.newId();
          await _db.into(_db.productBatches).insert(
                ProductBatchesCompanion.insert(
                  id: batchId,
                  storeId: storeId,
                  productId: line.productId,
                  batchNumber: line.batchNumber!,
                  createdAt: now,
                  updatedAt: now,
                  expiryDate: Value(line.expiryDate),
                ),
              );
        }
        await _appendMovement(
          productId: line.productId,
          batchId: batchId,
          type: StockMovementType.adjustment,
          qtyDeltaMilli: line.qtyMilli,
          sourceType: StockSource.opening,
          sourceId: null,
          date: date,
          note: 'opening stock',
        );
      }
    });
  }

  /// Manual stock correction (+/-). Recorded as a new `adjustment` movement —
  /// never by editing history (CLAUDE.md §4).
  Future<void> recordAdjustment({
    required String productId,
    String? batchId,
    required int qtyDeltaMilli,
    String? note,
  }) async {
    requirePermission(actor, Perm.stockAdjust);
    await _appendMovement(
      productId: productId,
      batchId: batchId,
      type: StockMovementType.adjustment,
      qtyDeltaMilli: qtyDeltaMilli,
      sourceType: StockSource.manual,
      sourceId: null,
      date: todayDate(),
      note: note,
    );
  }

  /// Write off stock that cannot be sold — expired, damaged, sampled.
  ///
  /// Appends a NEGATIVE `write_off` movement (CLAUDE.md §4). It is never a
  /// mutable stock edit and never a delete: the stock genuinely existed and
  /// genuinely left, and the FCO register must be able to show both. Written-off
  /// quantity therefore leaves derived sellable stock AND appears in the
  /// register as an issue — it does not silently vanish.
  Future<void> recordWriteOff({
    required String productId,
    String? batchId,
    required int qtyMilli,
    required String reason,
    String? note,
    String? date,
  }) async {
    requirePermission(actor, Perm.stockWriteOff);
    if (qtyMilli <= 0) {
      throw ArgumentError('Write-off quantity must be greater than zero.');
    }
    if (!WriteOffReason.all.contains(reason)) {
      throw ArgumentError('Unknown write-off reason: $reason');
    }
    await _appendMovement(
      productId: productId,
      batchId: batchId,
      type: StockMovementType.writeOff,
      qtyDeltaMilli: -qtyMilli, // negative: the stock is gone
      sourceType: StockSource.manual,
      date: date ?? todayDate(),
      note: note,
      reason: reason,
    );
  }

  Future<void> _appendMovement({
    required String productId,
    String? batchId,
    required String type,
    required int qtyDeltaMilli,
    required String sourceType,
    String? sourceId,
    required String date,
    String? note,
    String? reason,
  }) {
    return _db.into(_db.stockMovements).insert(StockMovementsCompanion.insert(
          id: Ids.newId(),
          storeId: storeId,
          productId: productId,
          movementDate: date,
          type: type,
          qtyDeltaMilli: qtyDeltaMilli,
          sourceType: sourceType,
          createdAt: nowIso(),
          batchId: Value(batchId),
          sourceId: Value(sourceId),
          note: Value(note),
          reason: Value(reason),
          staffId: Value(actor.staffId),
        ));
  }

  /// Live inventory: every non-deleted product with its DERIVED stock
  /// (Σ qty_delta_milli). Filter by name/name_hi/hsn/barcode.
  Stream<List<InventoryRow>> watchInventory({String query = ''}) {
    final stock = _db.stockMovements.qtyDeltaMilli.sum();
    final q = _db.select(_db.products).join([
      leftOuterJoin(
        _db.stockMovements,
        _db.stockMovements.productId.equalsExp(_db.products.id),
      ),
    ])
      ..where(_db.products.storeId.equals(storeId) &
          _db.products.deletedAt.isNull());

    final term = query.trim();
    if (term.isNotEmpty) {
      final like = '%$term%';
      q.where(_db.products.name.like(like) |
          _db.products.nameHi.like(like) |
          _db.products.hsnCode.like(like) |
          _db.products.barcode.like(like));
    }

    q
      ..addColumns([stock])
      ..groupBy([_db.products.id])
      ..orderBy([OrderingTerm(expression: _db.products.name)]);

    return q.watch().map((rows) => rows
        .map((r) => InventoryRow(
              product: r.readTable(_db.products),
              stockMilli: r.read(stock) ?? 0,
            ))
        .toList());
  }
}
