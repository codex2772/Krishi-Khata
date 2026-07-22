import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/quantity.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../data/stock_service.dart';

class _OpeningRow {
  Product? product;
  final TextEditingController qty = TextEditingController();
  final FocusNode qtyFocus = FocusNode();
}

/// Bulk opening-stock entry for mid-season onboarding: many product+quantity
/// rows entered fast. Pressing Enter on a quantity adds the next row.
class OpeningStockScreen extends StatefulWidget {
  const OpeningStockScreen({super.key});

  @override
  State<OpeningStockScreen> createState() => _OpeningStockScreenState();
}

class _OpeningStockScreenState extends State<OpeningStockScreen> {
  List<Product> _products = [];
  final List<_OpeningRow> _rows = [_OpeningRow()];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final list = await AppScope.of(context).products.all();
    if (mounted) setState(() => _products = list);
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.qty.dispose();
      r.qtyFocus.dispose();
    }
    super.dispose();
  }

  void _addRow({bool focus = false}) {
    final row = _OpeningRow();
    setState(() => _rows.add(row));
    if (focus) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => row.qtyFocus.requestFocus());
    }
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final lines = <OpeningStockLine>[];
    for (final r in _rows) {
      final p = r.product;
      final text = r.qty.text.trim();
      if (p == null || text.isEmpty) continue;
      final milli = Quantity.parse(text).milli;
      if (milli <= 0) continue;
      lines.add(OpeningStockLine(productId: p.id, qtyMilli: milli));
    }
    if (lines.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noLinesYet)));
      return;
    }
    await AppScope.of(context).stock.recordOpeningStock(lines);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.openingStockSaved)));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.openingStockTitle)),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _addRow(focus: true),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(l10n.openingStockHint,
                style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _rows.length,
              itemBuilder: (context, i) {
                final row = _rows[i];
                final isLast = i == _rows.length - 1;
                return Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(children: [
                    Expanded(
                      flex: 3,
                      child: DropdownMenu<Product>(
                        key: Key('opening-product-$i'),
                        label: Text(l10n.selectProduct),
                        width: double.infinity,
                        enableFilter: true,
                        onSelected: (p) => setState(() => row.product = p),
                        dropdownMenuEntries: [
                          for (final p in _products)
                            DropdownMenuEntry(value: p, label: p.name),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        key: Key('opening-qty-$i'),
                        controller: row.qty,
                        focusNode: row.qtyFocus,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.next,
                        decoration:
                            InputDecoration(labelText: l10n.fieldQuantity),
                        onSubmitted: (_) {
                          if (isLast) {
                            _addRow(focus: true);
                          }
                        },
                      ),
                    ),
                  ]),
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton(
          key: const Key('save-opening-stock'),
          onPressed: _save,
          child: Text(l10n.saveOpeningStock),
        ),
      ),
    );
  }
}
