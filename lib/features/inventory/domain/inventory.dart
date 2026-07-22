// Domain vocabulary for the inventory slice. Values are stored as text in the
// DB (matching the plan's data model); UI labels come from ARB, never from
// these raw strings (CLAUDE.md §9).

class ProductCategory {
  const ProductCategory._();
  static const fertilizer = 'fertilizer';
  static const pesticide = 'pesticide';
  static const seed = 'seed';
  static const micronutrient = 'micronutrient';
  static const all = [fertilizer, pesticide, seed, micronutrient];
}

/// `stock_movements.type` values (CLAUDE.md §4). All movements are append-only.
class StockMovementType {
  const StockMovementType._();
  static const purchaseIn = 'purchase_in';
  static const saleOut = 'sale_out';
  static const adjustment = 'adjustment';
  static const writeOff = 'write_off';
}

/// `stock_movements.source_type` values.
class StockSource {
  const StockSource._();
  static const purchase = 'purchase';
  static const opening = 'opening';
  static const manual = 'manual';
  static const sale = 'sale';
}

/// Common base units. Free-form text is allowed, but these seed the picker.
class Units {
  const Units._();
  static const kg = 'kg';
  static const litre = 'litre';
  static const packet = 'packet';
  static const bag = 'bag';
  static const common = [kg, litre, packet, bag];
}
