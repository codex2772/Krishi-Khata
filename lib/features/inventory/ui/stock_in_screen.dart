import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../../core/money/rounding.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../data/stock_service.dart';

/// One entered stock-in line, kept in UI state until saved.
class _LineDraft {
  final Product product;
  final String batchNumber;
  final String? expiryDate;
  final int qtyMilli;
  final int pricePaise;
  _LineDraft(this.product, this.batchNumber, this.expiryDate, this.qtyMilli,
      this.pricePaise);
}

class StockInScreen extends StatefulWidget {
  const StockInScreen({super.key});

  @override
  State<StockInScreen> createState() => _StockInScreenState();
}

class _StockInScreenState extends State<StockInScreen> {
  List<Product> _products = [];
  Product? _selected;

  final _batch = TextEditingController();
  final _expiry = TextEditingController();
  final _qty = TextEditingController();
  final _price = TextEditingController();
  bool _inPacks = false;

  final List<_LineDraft> _lines = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadProducts());
  }

  Future<void> _loadProducts() async {
    final list = await AppScope.of(context).products.all();
    if (mounted) setState(() => _products = list);
  }

  @override
  void dispose() {
    for (final c in [_batch, _expiry, _qty, _price]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _resolveQtyMilli() {
    if (_qty.text.trim().isEmpty) return null;
    final entered = Quantity.parse(_qty.text).milli;
    if (_inPacks && _selected?.packSizeMilli != null) {
      // packs → base units, exact integer math (CLAUDE.md §2).
      return Rounding.divRound(entered * _selected!.packSizeMilli!, Quantity.scale);
    }
    return entered;
  }

  void _addLine() {
    final l10n = AppLocalizations.of(context);
    final product = _selected;
    final qty = _resolveQtyMilli();
    if (product == null ||
        _batch.text.trim().isEmpty ||
        qty == null ||
        qty <= 0 ||
        _price.text.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.requiredField)));
      return;
    }
    setState(() {
      _lines.add(_LineDraft(
        product,
        _batch.text.trim(),
        _expiry.text.trim().isEmpty ? null : _expiry.text.trim(),
        qty,
        Money.parseRupees(_price.text).paise,
      ));
      _batch.clear();
      _expiry.clear();
      _qty.clear();
      _price.clear();
    });
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    if (_lines.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noLinesYet)));
      return;
    }
    await AppScope.of(context).stock.recordStockIn(
          lines: [
            for (final l in _lines)
              StockInLine(
                productId: l.product.id,
                batchNumber: l.batchNumber,
                expiryDate: l.expiryDate,
                qtyMilli: l.qtyMilli,
                purchasePricePaise: l.pricePaise,
                gstRateBp: l.product.gstRateBp,
              ),
          ],
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.stockInSaved)));
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.stockInTitle)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                DropdownMenu<Product>(
                  key: const Key('product-picker'),
                  label: Text(l10n.selectProduct),
                  width: double.infinity,
                  enableFilter: true,
                  onSelected: (p) => setState(() {
                    _selected = p;
                    _inPacks = false;
                  }),
                  dropdownMenuEntries: [
                    for (final p in _products)
                      DropdownMenuEntry(value: p, label: p.name),
                  ],
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: TextField(
                      key: const Key('batch'),
                      controller: _batch,
                      decoration:
                          InputDecoration(labelText: l10n.fieldBatchNumber),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _expiry,
                      decoration: InputDecoration(
                        labelText: '${l10n.fieldExpiryDate} (${l10n.optional})',
                        hintText: 'YYYY-MM-DD',
                      ),
                    ),
                  ),
                ]),
                Row(children: [
                  Expanded(
                    child: TextField(
                      key: const Key('qty'),
                      controller: _qty,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: l10n.fieldQuantity,
                        suffixText: _selected?.unit,
                      ),
                    ),
                  ),
                  if (_selected?.packSizeMilli != null) ...[
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: FilterChip(
                        label: const Text('packs'),
                        selected: _inPacks,
                        onSelected: (v) => setState(() => _inPacks = v),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('price'),
                      controller: _price,
                      keyboardType: TextInputType.number,
                      decoration:
                          InputDecoration(labelText: l10n.fieldPurchasePrice),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _addLine,
                  icon: const Icon(Icons.add),
                  label: Text(l10n.addLine),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              children: [
                for (final l in _lines)
                  ListTile(
                    dense: true,
                    title: Text('${l.product.name}  ·  ${l.batchNumber}'),
                    subtitle: Text(
                        '${Quantity(l.qtyMilli).format()} ${l.product.unit} @ ${Money(l.pricePaise).format()}'),
                  ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton(
          key: const Key('save-stock-in'),
          onPressed: _save,
          child: Text(l10n.saveStockIn),
        ),
      ),
    );
  }
}
