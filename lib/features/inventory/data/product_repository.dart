import 'package:drift/drift.dart';

import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';

/// Form/data for creating or editing a product. Money is paise, quantities are
/// milli-units, gst rate is basis points (CLAUDE.md §1-3) — never floats.
class ProductDraft {
  final String name;
  final String? nameHi;
  final String category;
  final String? hsnCode;
  final String? barcode;
  final int gstRateBp;
  final String unit;
  final int? packSizeMilli;
  final int? mrpPaise;
  final int? salePricePaise;
  final int? reorderLevelMilli;
  final bool requiresPesticideLicense;
  final bool isSubsidizedFertilizer;

  const ProductDraft({
    required this.name,
    this.nameHi,
    required this.category,
    this.hsnCode,
    this.barcode,
    required this.gstRateBp,
    required this.unit,
    this.packSizeMilli,
    this.mrpPaise,
    this.salePricePaise,
    this.reorderLevelMilli,
    this.requiresPesticideLicense = false,
    this.isSubsidizedFertilizer = false,
  });
}

class ProductRepository {
  ProductRepository(this._db, {required this.storeId});

  final AppDatabase _db;
  final String storeId;

  /// Insert a new product; returns its id.
  Future<String> create(ProductDraft d) async {
    final id = Ids.newId();
    final now = nowIso();
    await _db.into(_db.products).insert(ProductsCompanion.insert(
          id: id,
          storeId: storeId,
          name: d.name,
          category: d.category,
          gstRateBp: d.gstRateBp,
          unit: d.unit,
          createdAt: now,
          updatedAt: now,
          nameHi: Value(d.nameHi),
          hsnCode: Value(d.hsnCode),
          barcode: Value(d.barcode),
          packSizeMilli: Value(d.packSizeMilli),
          mrpPaise: Value(d.mrpPaise),
          salePricePaise: Value(d.salePricePaise),
          reorderLevelMilli: Value(d.reorderLevelMilli),
          requiresPesticideLicense: Value(d.requiresPesticideLicense),
          isSubsidizedFertilizer: Value(d.isSubsidizedFertilizer),
        ));
    return id;
  }

  /// Edit an existing product (master table — a normal UPDATE, allowed).
  Future<void> update(String id, ProductDraft d) async {
    await (_db.update(_db.products)..where((t) => t.id.equals(id))).write(
      ProductsCompanion(
        name: Value(d.name),
        nameHi: Value(d.nameHi),
        category: Value(d.category),
        hsnCode: Value(d.hsnCode),
        barcode: Value(d.barcode),
        gstRateBp: Value(d.gstRateBp),
        unit: Value(d.unit),
        packSizeMilli: Value(d.packSizeMilli),
        mrpPaise: Value(d.mrpPaise),
        salePricePaise: Value(d.salePricePaise),
        reorderLevelMilli: Value(d.reorderLevelMilli),
        requiresPesticideLicense: Value(d.requiresPesticideLicense),
        isSubsidizedFertilizer: Value(d.isSubsidizedFertilizer),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  /// Soft-delete (masters only — never the ledgers; CLAUDE.md §6).
  Future<void> softDelete(String id) async {
    await (_db.update(_db.products)..where((t) => t.id.equals(id))).write(
      ProductsCompanion(deletedAt: Value(nowIso()), updatedAt: Value(nowIso())),
    );
  }

  Future<Product?> getById(String id) =>
      (_db.select(_db.products)..where((t) => t.id.equals(id)))
          .getSingleOrNull();

  /// All non-deleted products in the store, name-sorted (for pickers).
  Future<List<Product>> all() => (_db.select(_db.products)
        ..where((t) => t.storeId.equals(storeId) & t.deletedAt.isNull())
        ..orderBy([(t) => OrderingTerm(expression: t.name)]))
      .get();

  /// Exact barcode lookup within the store (for barcode-wedge scanning).
  Future<Product?> getByBarcode(String code) =>
      (_db.select(_db.products)
            ..where((t) =>
                t.storeId.equals(storeId) &
                t.deletedAt.isNull() &
                t.barcode.equals(code)))
          .getSingleOrNull();

  /// Live, filtered product list. [query] matches name / name_hi / hsn / barcode.
  Stream<List<Product>> watch({String query = ''}) {
    final q = _db.select(_db.products)
      ..where((t) => t.storeId.equals(storeId) & t.deletedAt.isNull());
    final term = query.trim();
    if (term.isNotEmpty) {
      final like = '%$term%';
      q.where((t) =>
          t.name.like(like) |
          t.nameHi.like(like) |
          t.hsnCode.like(like) |
          t.barcode.like(like));
    }
    q.orderBy([(t) => OrderingTerm(expression: t.name)]);
    return q.watch();
  }
}
