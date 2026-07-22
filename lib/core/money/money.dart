/// Money as **integer paise**. 100 paise = ₹1.
///
/// INVARIANT (see CLAUDE.md §1): money is never a `double`. Storage and all
/// business logic use [Money]/paise; rupee formatting happens only here, at the
/// display edge.
class Money implements Comparable<Money> {
  /// The amount in paise. May be negative (e.g. a customer credit balance).
  final int paise;

  const Money(this.paise);

  static const Money zero = Money(0);

  /// Build from whole rupees + paise, e.g. `Money.rupees(123, 45)` == ₹123.45.
  factory Money.rupees(int rupees, [int paise = 0]) {
    if (paise < 0 || paise > 99) {
      throw ArgumentError.value(paise, 'paise', 'must be 0..99');
    }
    final sign = rupees < 0 ? -1 : 1;
    return Money(rupees * 100 + sign * paise);
  }

  /// Parse a user-entered rupee string like `"123"`, `"123.4"`, `"123.45"`.
  ///
  /// Rejects more than 2 decimal places so we never silently lose sub-paise
  /// precision. Accepts an optional leading `-` and surrounding whitespace.
  factory Money.parseRupees(String input) {
    final s = input.trim().replaceAll(',', '');
    final match = RegExp(r'^(-?)(\d+)(?:\.(\d{1,2}))?$').firstMatch(s);
    if (match == null) {
      throw FormatException('Not a valid rupee amount: "$input"');
    }
    final neg = match.group(1) == '-';
    final rupees = int.parse(match.group(2)!);
    final frac = match.group(3);
    // Pad fractional part to exactly 2 digits: "4" -> 40 paise, "45" -> 45.
    final paisePart = frac == null ? 0 : int.parse(frac.padRight(2, '0'));
    final total = rupees * 100 + paisePart;
    return Money(neg ? -total : total);
  }

  Money operator +(Money other) => Money(paise + other.paise);
  Money operator -(Money other) => Money(paise - other.paise);
  Money operator -() => Money(-paise);

  bool operator <(Money o) => paise < o.paise;
  bool operator <=(Money o) => paise <= o.paise;
  bool operator >(Money o) => paise > o.paise;
  bool operator >=(Money o) => paise >= o.paise;

  bool get isZero => paise == 0;
  bool get isNegative => paise < 0;
  Money get abs => Money(paise.abs());

  @override
  int compareTo(Money other) => paise.compareTo(other.paise);

  @override
  bool operator ==(Object other) => other is Money && other.paise == paise;

  @override
  int get hashCode => paise.hashCode;

  /// Display string with Indian digit grouping, e.g. `-₹1,23,456.78`.
  /// DISPLAY EDGE ONLY — do not feed this back into logic.
  String format({bool symbol = true}) {
    final negative = paise < 0;
    final abs = paise.abs();
    final rupees = abs ~/ 100;
    final p = abs % 100;
    final grouped = _groupIndian(rupees.toString());
    final body = '$grouped.${p.toString().padLeft(2, '0')}';
    return '${negative ? '-' : ''}${symbol ? '₹' : ''}$body';
  }

  @override
  String toString() => 'Money(${format()})';

  /// Indian grouping: last 3 digits, then groups of 2. `1234567` -> `12,34,567`.
  static String _groupIndian(String digits) {
    if (digits.length <= 3) return digits;
    final last3 = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    return '${parts.join(',')},$last3';
  }
}
