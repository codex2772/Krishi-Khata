import 'rounding.dart';

/// A quantity as **integer milli-units** (3 decimal places) of a product's base
/// unit (CLAUDE.md §2). Never a `double`.
///
/// Loose sales (e.g. 2.5 kg) and whole-pack sales (e.g. 2 bags of 50 kg) are both
/// represented in base-unit milli, so they reconcile exactly with integer math.
class Quantity implements Comparable<Quantity> {
  /// Fixed-point scale: 1 base unit == 1000 milli-units (3 decimals).
  static const int scale = 1000;

  final int milli;

  const Quantity(this.milli);

  static const Quantity zero = Quantity(0);

  /// Whole base units, e.g. `Quantity.units(3)` == 3.000 kg.
  factory Quantity.units(int whole) => Quantity(whole * scale);

  /// Parse a user-entered quantity like `"2"`, `"2.5"`, `"0.250"`.
  /// Rejects more than 3 decimal places.
  factory Quantity.parse(String input) {
    final s = input.trim();
    final match = RegExp(r'^(-?)(\d+)(?:\.(\d{1,3}))?$').firstMatch(s);
    if (match == null) {
      throw FormatException('Not a valid quantity: "$input"');
    }
    final neg = match.group(1) == '-';
    final whole = int.parse(match.group(2)!);
    final frac = match.group(3);
    final fracMilli = frac == null ? 0 : int.parse(frac.padRight(3, '0'));
    final total = whole * scale + fracMilli;
    return Quantity(neg ? -total : total);
  }

  Quantity operator +(Quantity o) => Quantity(milli + o.milli);
  Quantity operator -(Quantity o) => Quantity(milli - o.milli);
  Quantity operator -() => Quantity(-milli);

  bool operator <(Quantity o) => milli < o.milli;
  bool operator <=(Quantity o) => milli <= o.milli;
  bool operator >(Quantity o) => milli > o.milli;
  bool operator >=(Quantity o) => milli >= o.milli;

  bool get isZero => milli == 0;
  bool get isNegative => milli < 0;
  Quantity get abs => Quantity(milli.abs());

  @override
  int compareTo(Quantity o) => milli.compareTo(o.milli);

  @override
  bool operator ==(Object other) => other is Quantity && other.milli == milli;

  @override
  int get hashCode => milli.hashCode;

  /// Display string, trailing zeros trimmed. `2500` -> `"2.5"`, `3000` -> `"3"`.
  String format() {
    final negative = milli < 0;
    final abs = milli.abs();
    final whole = abs ~/ scale;
    final frac = abs % scale;
    final sign = negative ? '-' : '';
    if (frac == 0) return '$sign$whole';
    final fracStr =
        frac.toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '');
    return '$sign$whole.$fracStr';
  }

  @override
  String toString() => 'Quantity(${format()})';
}

/// Whole-pack ⇄ base-unit conversion, kept exact via integers (CLAUDE.md §2).
///
/// [packSizeMilli] is the base-unit size of one pack in milli-units — e.g. a
/// 50 kg bag with base unit kg has `packSizeMilli = 50 * Quantity.scale`.
class PackConversion {
  final int packSizeMilli;
  const PackConversion(this.packSizeMilli)
      : assert(packSizeMilli > 0, 'pack size must be positive');

  /// `packs` whole packs expressed as a base-unit [Quantity]. Exact.
  Quantity packsToQuantity(int packs) => Quantity(packs * packSizeMilli);

  /// How many whole packs a base-unit quantity represents, and the loose
  /// remainder. `2.5 bags` of 50 kg -> (2 packs, 25 kg remainder).
  ({int wholePacks, Quantity looseRemainder}) split(Quantity q) {
    final packs = q.milli ~/ packSizeMilli;
    final rem = q.milli - packs * packSizeMilli;
    return (wholePacks: packs, looseRemainder: Quantity(rem));
  }
}

/// Compute a line amount in paise from a [Quantity] and a per-base-unit price.
///
/// Uses the single canonical rounding rule (CLAUDE.md §3):
/// `linePaise = round(qtyMilli * unitPricePaise / 1000)`.
int lineAmountPaise(Quantity qty, int unitPricePaise) =>
    Rounding.divRound(qty.milli * unitPricePaise, Quantity.scale);
