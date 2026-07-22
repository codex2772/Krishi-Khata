import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/core/money/quantity.dart';
import 'package:krishi_khata/data/local/database.dart';
import 'package:krishi_khata/data/local/local_database.dart';
import 'package:krishi_khata/data/local/queries/balances.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';

const _store = 'store-1';

void main() {
  late AppDatabase db;
  late ProductRepository products;
  late StockService stock;

  setUp(() {
    db = openLocalDatabase(); // in-memory, Drift-managed schema, guard installed
    products = ProductRepository(db, storeId: _store);
    stock = StockService(db, storeId: _store);
  });

  tearDown(() async => db.close());

  Future<String> addProduct({int packSizeMilli = 50000}) => products.create(
        ProductDraft(
          name: 'Urea 50kg',
          category: 'fertilizer',
          gstRateBp: 500,
          unit: 'kg',
          packSizeMilli: packSizeMilli, // 50 kg bag
          reorderLevelMilli: 20000,
        ),
      );

  test('derived stock is correct across purchase_in + adjustment rows', () async {
    final pid = await addProduct();

    // Purchase-in 100 kg, then a -2.5 kg write-off adjustment.
    await stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        qtyMilli: 100000,
        purchasePricePaise: 60000,
      ),
    ]);
    await stock.recordAdjustment(productId: pid, qtyDeltaMilli: -2500);

    // Stock is DERIVED: Σ qty_delta = 100000 - 2500 = 97500.
    expect(await db.productStockMilli(pid), 97500);

    // Both movement kinds are present and immutable rows exist.
    final rows = await db
        .customSelect(
          "SELECT type, qty_delta_milli FROM stock_movements WHERE product_id = ? ORDER BY qty_delta_milli DESC",
          variables: [Variable<String>(pid)],
        )
        .get();
    expect(rows.map((r) => r.read<String>('type')).toList(),
        ['purchase_in', 'adjustment']);
  });

  test('qty reconciles across whole packs AND loose kg, no drift', () async {
    final pid = await addProduct(packSizeMilli: 50000); // 50 kg bag
    const bag = PackConversion(50000);

    // 2 whole bags via purchase-in...
    await stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-bags',
        qtyMilli: bag.packsToQuantity(2).milli, // 100000
        purchasePricePaise: 60000,
      ),
    ]);
    // ...plus 2.5 kg loose as opening stock.
    await stock.recordOpeningStock([
      OpeningStockLine(productId: pid, qtyMilli: Quantity.parse('2.5').milli),
    ]);

    final milli = await db.productStockMilli(pid);
    expect(milli, 102500); // exact integer math, no float drift
    expect(Quantity(milli).format(), '102.5');
  });

  test('append-only guard rejects UPDATE/DELETE on stock_movements', () async {
    final pid = await addProduct();
    await stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B-1',
        qtyMilli: 5000,
        purchasePricePaise: 1000,
      ),
    ]);

    await expectLater(
      db.customUpdate('UPDATE stock_movements SET qty_delta_milli = 0'),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      db.customUpdate('DELETE FROM stock_movements'),
      throwsA(isA<StateError>()),
    );

    // A correction still works — by APPENDING a new adjustment.
    await stock.recordAdjustment(productId: pid, qtyDeltaMilli: -5000);
    expect(await db.productStockMilli(pid), 0);
  });

  test('no mutable stock/quantity/balance column exists on masters', () async {
    final forbidden = RegExp(r'(stock|qty|quantity|balance|on_hand|onhand)');
    for (final table in ['products', 'product_batches']) {
      final cols = await db
          .customSelect("SELECT name FROM pragma_table_info('$table')")
          .get();
      final names = cols.map((r) => r.read<String>('name')).toList();
      for (final n in names) {
        expect(forbidden.hasMatch(n), isFalse,
            reason: '$table.$n looks like a stored stock balance — stock must '
                'be DERIVED from stock_movements, never stored (CLAUDE.md §4)');
      }
    }
  });
}
