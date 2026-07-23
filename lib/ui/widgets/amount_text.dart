import 'package:flutter/material.dart';

import '../../core/money/money.dart';
import '../theme/app_typography.dart';
import '../theme/khata_colors.dart';

/// Which semantic colour an amount carries.
enum AmountTone {
  /// Follows surrounding text colour.
  neutral,

  /// Udhaar the farmer owes the shop.
  owed,

  /// Money received (payment / credit).
  received,
}

/// A money amount rendered the one right way: Indian digit grouping (via
/// [Money.format]), **tabular figures** so it aligns in a column, and an
/// optional semantic colour. Right-aligned by default because amounts live in
/// right-hand columns.
///
/// The rupee symbol and grouping come from [Money.format] — the display edge —
/// so this widget never does money maths (CLAUDE.md §1).
class AmountText extends StatelessWidget {
  const AmountText(
    this.money, {
    super.key,
    this.tone = AmountTone.neutral,
    this.style,
    this.showSign = false,
    this.symbol = true,
    this.align = TextAlign.right,
  });

  final Money money;
  final AmountTone tone;
  final TextStyle? style;

  /// Prefix a `+` on positive values (for signed ledger rows). Negatives always
  /// keep their `-` from [Money.format].
  final bool showSign;
  final bool symbol;
  final TextAlign align;

  @override
  Widget build(BuildContext context) {
    final base = style ?? Theme.of(context).textTheme.bodyMedium;
    final sign = showSign && money.paise > 0 ? '+' : '';
    return Text(
      '$sign${money.format(symbol: symbol)}',
      textAlign: align,
      style: AppTypography.numeric(base).copyWith(color: _color(context, base)),
    );
  }

  Color? _color(BuildContext context, TextStyle? base) {
    switch (tone) {
      case AmountTone.owed:
        return KhataColors.of(context).owed;
      case AmountTone.received:
        return KhataColors.of(context).received;
      case AmountTone.neutral:
        return base?.color;
    }
  }
}
