import 'package:drift/drift.dart';

// Master tables (CLAUDE.md §6/§7). Every synced table has id/store_id/
// created_at/updated_at; master tables additionally have deleted_at
// (soft-delete). Money = paise (int), quantity = milli (int), gst rate =
// basis points (int), timestamps = ISO-8601 UTC text.
//
// NOTE: the underlying SQLite objects are created & owned by PowerSync
// (see lib/data/sync/powersync_schema.dart). Drift does NOT run CREATE TABLE
// migrations — these classes are the typed query layer over PowerSync's views.
// Keep columns in lockstep with powersync_schema.dart and the Postgres DDL.

/// The store itself. `stores.id` **is** the store_id every other table
/// references, so there is no separate store_id column here.
class Stores extends Table {
  @override
  String get tableName => 'stores';

  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get gstin => text().nullable()();

  /// 'regular' | 'composition' — read at runtime, never hardcoded (§8).
  TextColumn get gstScheme => text().named('gst_scheme')();
  TextColumn get fcoLicense => text().named('fco_license').nullable()();
  TextColumn get address => text().nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Products extends Table {
  @override
  String get tableName => 'products';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  TextColumn get name => text()();
  TextColumn get nameHi => text().named('name_hi').nullable()();

  /// 'fertilizer' | 'pesticide' | 'seed' | 'micronutrient'.
  TextColumn get category => text()();
  TextColumn get hsnCode => text().named('hsn_code').nullable()();

  /// Scannable code (EAN/UPC or shop code). Matched by barcode-wedge search.
  TextColumn get barcode => text().nullable()();

  /// GST rate in basis points (5% = 500). Placeholder seed; confirm per HSN.
  IntColumn get gstRateBp => integer().named('gst_rate_bp')();

  /// Base unit label, e.g. 'kg' | 'litre' | 'packet' | 'bag'.
  TextColumn get unit => text()();

  /// One pack (bag) size in base-unit milli, for whole-pack ⇄ loose math.
  IntColumn get packSizeMilli =>
      integer().named('pack_size_milli').nullable()();

  IntColumn get mrpPaise => integer().named('mrp_paise').nullable()();
  IntColumn get salePricePaise =>
      integer().named('sale_price_paise').nullable()();

  IntColumn get reorderLevelMilli =>
      integer().named('reorder_level_milli').nullable()();

  BoolColumn get requiresPesticideLicense => boolean()
      .named('requires_pesticide_license')
      .withDefault(const Constant(false))();
  BoolColumn get isSubsidizedFertilizer => boolean()
      .named('is_subsidized_fertilizer')
      .withDefault(const Constant(false))();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class ProductBatches extends Table {
  @override
  String get tableName => 'product_batches';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get productId => text().named('product_id')();

  TextColumn get batchNumber => text().named('batch_number')();
  TextColumn get mfgDate => text().named('mfg_date').nullable()();
  TextColumn get expiryDate => text().named('expiry_date').nullable()();
  IntColumn get purchasePricePaise =>
      integer().named('purchase_price_paise').nullable()();
  TextColumn get supplierId => text().named('supplier_id').nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Farmers / customers. NOTE (§5): no opening_balance column — the opening
/// balance is a `ledger_entries` row of type 'opening'.
class Customers extends Table {
  @override
  String get tableName => 'customers';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get village => text().nullable()();
  TextColumn get notes => text().nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Suppliers extends Table {
  @override
  String get tableName => 'suppliers';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get gstin => text().nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Pesticide / seed / fertilizer licenses (light in MVP; alerts later).
class Licenses extends Table {
  @override
  String get tableName => 'licenses';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();

  TextColumn get type => text()(); // 'pesticide' | 'seed' | 'fertilizer'
  TextColumn get number => text()();

  /// The department that issued it — inspectors ask.
  TextColumn get issuingAuthority =>
      text().named('issuing_authority').nullable()();
  TextColumn get issuedDate => text().named('issued_date').nullable()();
  TextColumn get expiryDate => text().named('expiry_date').nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Collections follow-up for one customer: the next promise-to-pay date and a
/// free-text note.
///
/// Mutable by design and deliberately NOT in `ledger_entries` — a promise that
/// slips must be editable, and a ledger row must never be (CLAUDE.md §4). One
/// live row per customer: the shopkeeper tracks the next promise, not a history.
class CustomerFollowups extends Table {
  @override
  String get tableName => 'customer_followups';

  TextColumn get id => text()();
  TextColumn get storeId => text().named('store_id')();
  TextColumn get customerId => text().named('customer_id')();

  /// `YYYY-MM-DD` — a calendar date, like every other business date.
  TextColumn get promiseDate => text().named('promise_date').nullable()();
  TextColumn get note => text().nullable()();

  TextColumn get createdAt => text().named('created_at')();
  TextColumn get updatedAt => text().named('updated_at')();
  TextColumn get deletedAt => text().named('deleted_at').nullable()();

  @override
  Set<Column> get primaryKey => {id};
}
