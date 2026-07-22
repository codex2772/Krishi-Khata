/// The single, canonical rounding rule for the whole app (CLAUDE.md §3).
///
/// Rule: **round half away from zero** to the smallest unit. Implemented once
/// here and reused for every line amount, tax component, and the bill round-off.
class Rounding {
  Rounding._();

  /// Integer division of [numerator] / [denominator], rounded **half away from
  /// zero**. [denominator] must be positive.
  ///
  /// Examples: `divRound(1005, 10) == 101` (100.5 → 101),
  /// `divRound(-1005, 10) == -101`, `divRound(104, 10) == 10` (10.4 → 10).
  static int divRound(int numerator, int denominator) {
    assert(denominator > 0, 'denominator must be positive');
    if (numerator >= 0) {
      return (numerator + denominator ~/ 2) ~/ denominator;
    } else {
      return -((-numerator + denominator ~/ 2) ~/ denominator);
    }
  }

  /// Round a paise amount to the nearest whole **rupee** (100 paise),
  /// half away from zero. Returns the rounded amount in paise (a multiple of 100).
  static int toNearestRupeePaise(int paise) => divRound(paise, 100) * 100;

  /// Bill round-off: given a grand-total in paise, return the whole-rupee
  /// payable and the round-off delta, such that
  /// `payablePaise == grandTotalPaise + roundOffPaise`.
  ///
  /// `roundOffPaise` is negative when we round down, positive when we round up.
  static BillRoundOff billRoundOff(int grandTotalPaise) {
    final payable = toNearestRupeePaise(grandTotalPaise);
    return BillRoundOff(
      payablePaise: payable,
      roundOffPaise: payable - grandTotalPaise,
    );
  }
}

class BillRoundOff {
  final int payablePaise;
  final int roundOffPaise;
  const BillRoundOff({required this.payablePaise, required this.roundOffPaise});
}
