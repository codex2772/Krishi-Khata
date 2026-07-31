import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../../core/money/rounding.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/status_pill.dart';
import '../../billing/domain/billing.dart';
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

  // Purchases were previously recorded with no supplier at all; a payable needs
  // to be owed to somebody.
  List<Supplier> _suppliers = [];
  Supplier? _supplier;
  String _paymentType = PaymentType.cash;
  final _invoiceNo = TextEditingController();

  final _batch = TextEditingController();
  final _expiry = TextEditingController();
  final _qty = TextEditingController();
  final _price = TextEditingController();
  bool _inPacks = false;

  final List<_LineDraft> _lines = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadProducts();
      _loadSuppliers();
    });
  }

  Future<void> _loadProducts() async {
    final list = await AppScope.of(context).products.all();
    if (mounted) setState(() => _products = list);
  }

  Future<void> _loadSuppliers() async {
    final list = await AppScope.of(context).suppliers.all();
    if (mounted) setState(() => _suppliers = list);
  }

  @override
  void dispose() {
    for (final c in [_batch, _expiry, _qty, _price, _invoiceNo]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _resolveQtyMilli() {
    if (_qty.text.trim().isEmpty) return null;
    final entered = Quantity.parse(_qty.text).milli;
    if (_inPacks && _selected?.packSizeMilli != null) {
      // packs → base units, exact integer math (CLAUDE.md §2).
      return Rounding.divRound(
          entered * _selected!.packSizeMilli!, Quantity.scale);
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
    if (_paymentType != PaymentType.cash && _supplier == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.supplierRequiredForCredit)));
      return;
    }
    await AppScope.of(context).stock.recordStockIn(
      supplierId: _supplier?.id,
      supplierInvoiceNo:
          _invoiceNo.text.trim().isEmpty ? null : _invoiceNo.text.trim(),
      paymentType: _paymentType,
      amountPaidPaise: _paymentType == PaymentType.credit ? 0 : null,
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
                Row(children: [
                  Expanded(
                    child: DropdownMenu<Supplier>(
                      key: const Key('supplier-picker'),
                      label: Text('${l10n.fieldSupplier} (${l10n.optional})'),
                      width: double.infinity,
                      enableFilter: true,
                      onSelected: (v) => setState(() => _supplier = v),
                      dropdownMenuEntries: [
                        for (final s in _suppliers)
                          DropdownMenuEntry(value: s, label: s.name),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('supplier-invoice-no'),
                      controller: _invoiceNo,
                      decoration: InputDecoration(
                        labelText: '${l10n.billNoLabel} (${l10n.optional})',
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: SegmentedButton<String>(
                    key: const Key('purchase-payment-type'),
                    segments: [
                      ButtonSegment(
                          value: PaymentType.cash, label: Text(l10n.payCash)),
                      ButtonSegment(
                          value: PaymentType.credit,
                          label: Text(l10n.payCredit)),
                    ],
                    selected: {_paymentType},
                    onSelectionChanged: (v) =>
                        setState(() => _paymentType = v.first),
                  ),
                ),
                const SizedBox(height: 8),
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
                        label: Text(l10n.packsLabel),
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
            child: _lines.isEmpty
                ? Center(
                    child: Text(l10n.noLinesYet,
                        style: Theme.of(context).textTheme.bodySmall))
                : ListView.separated(
                    itemCount: _lines.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, indent: AppDimens.m),
                    itemBuilder: (context, i) =>
                        _StockLineTile(line: _lines[i]),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(AppDimens.m),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('save-stock-in'),
            onPressed: _save,
            icon: const Icon(Icons.check, size: 18),
            label: Text(l10n.saveStockIn),
          ),
        ),
      ),
    );
  }
}

/// A staged stock-in line, with a near-expiry / expired flag when its batch is
/// dated — near-expiry is a semantic state the shopkeeper should catch on
/// intake, not at the till.
class _StockLineTile extends StatelessWidget {
  const _StockLineTile({required this.line});
  final _LineDraft line;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final status = _expiryStatus(line.expiryDate);

    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.m, vertical: AppDimens.s),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(
                    child: Text('${line.product.name}  ·  ${line.batchNumber}',
                        style: theme.textTheme.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  if (status != _Expiry.ok) ...[
                    const SizedBox(width: AppDimens.s),
                    StatusPill(
                      label: status == _Expiry.expired
                          ? l10n.expiredBadge
                          : l10n.nearExpiryBadge,
                      foreground: status == _Expiry.expired
                          ? khata.overdue
                          : khata.nearExpiry,
                      background: khata.nearExpiryContainer,
                    ),
                  ],
                ]),
                const SizedBox(height: 2),
                Text(
                  '${Quantity(line.qtyMilli).format()} ${line.product.unit}'
                  '${line.expiryDate == null ? '' : '  ·  ${l10n.fieldExpiryDate}: ${line.expiryDate}'}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppDimens.s),
          AmountText(Money(line.pricePaise), style: theme.textTheme.titleSmall),
        ],
      ),
    );
  }
}

enum _Expiry { ok, near, expired }

/// Classify an ISO `YYYY-MM-DD` expiry as ok / near (≤120 days) / expired.
/// Presentation-only — no bearing on the append-only stock movement.
_Expiry _expiryStatus(String? iso) {
  if (iso == null) return _Expiry.ok;
  final date = DateTime.tryParse(iso);
  if (date == null) return _Expiry.ok;
  final days = date.difference(DateTime.now()).inDays;
  if (days < 0) return _Expiry.expired;
  if (days <= 120) return _Expiry.near;
  return _Expiry.ok;
}
