import 'package:flutter/material.dart';

import '../theme/app_dimens.dart';

/// A single column title in a [KGridHeader].
class KHeaderCell {
  const KHeaderCell(this.label,
      {this.width, this.align = TextAlign.left, this.rule = false});

  /// Fixed column width; `null` means the column flexes (Expanded).
  final double? width;
  final String label;
  final TextAlign align;

  /// Draw a hairline column rule on the left edge (ledger "balance" column).
  final bool rule;
}

/// The uppercase column-title strip that turns a list into a data grid. Flat,
/// hairline-bottomed, no elevation — matches the spreadsheet register.
class KGridHeader extends StatelessWidget {
  const KGridHeader({super.key, required this.cells});
  final List<KHeaderCell> cells;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall;
    Widget cell(KHeaderCell c) {
      final inner = Container(
        alignment: c.align == TextAlign.right
            ? Alignment.centerRight
            : Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: AppDimens.xs + 2),
        decoration: c.rule
            ? BoxDecoration(
                border:
                    Border(left: BorderSide(color: theme.colorScheme.outline)))
            : null,
        // Two lines, not one. A column title is one to three words, and in
        // Hindi the same title is materially wider than in English —
        // "Last activity" fits 120px, "अंतिम गतिविधि" does not. Ellipsizing a
        // *header* is worse than wrapping it: the row data stays readable but
        // the reader no longer knows what the column is.
        child: Text(c.label,
            style: style,
            textAlign: c.align,
            maxLines: 2,
            overflow: TextOverflow.ellipsis),
      );
      return c.width == null
          ? Expanded(child: inner)
          : SizedBox(width: c.width, child: inner);
    }

    return Container(
      height: AppDimens.gridHeaderHeight,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: theme.colorScheme.outline)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppDimens.m - 6),
      child: Row(children: cells.map(cell).toList()),
    );
  }
}

/// A hand-rolled data-grid row: fixed vertical rhythm, a hairline bottom rule,
/// no ListTile padding, no ripple/elevation. Wrap the whole thing in an
/// [InkWell] at the call site if the row is tappable.
class KGridRow extends StatelessWidget {
  const KGridRow({
    super.key,
    required this.children,
    this.minHeight = AppDimens.gridRowHeight,
  });

  final List<Widget> children;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      decoration: BoxDecoration(
        border: Border(
            bottom: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppDimens.m - 6),
      child: Row(children: children),
    );
  }
}

/// A fixed-width grid cell (numeric or otherwise) with the standard 6px gutter.
Widget kCell(Widget child,
    {double? width,
    Alignment align = Alignment.centerLeft,
    bool rule = false,
    Color? ruleColor}) {
  final inner = Builder(builder: (context) {
    return Container(
      alignment: align,
      padding:
          const EdgeInsets.symmetric(horizontal: AppDimens.xs + 2, vertical: 6),
      decoration: rule
          ? BoxDecoration(
              border: Border(
                  left: BorderSide(
                      color:
                          ruleColor ?? Theme.of(context).colorScheme.outline)))
          : null,
      child: child,
    );
  });
  return width == null
      ? Expanded(child: inner)
      : SizedBox(width: width, child: inner);
}
