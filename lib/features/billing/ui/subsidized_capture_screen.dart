import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../data/batch_repository.dart';

/// Fast "record the PoS sale" capture for subsidised fertilisers (urea/DAP/MOP/
/// NPK, `is_subsidized_fertilizer = true`). The govt PoS machine already billed
/// these, so we do NOT re-bill them as a Bill of Supply — we only record the
/// same append-only rows (stock-out + khata debit if on credit) and the
/// `pos_txn_id`, in ≤5 seconds, so stock, khata and books stay correct.
class SubsidizedCaptureScreen extends StatefulWidget {
  const SubsidizedCaptureScreen({super.key});

  @override
  State<SubsidizedCaptureScreen> createState() =>
      _SubsidizedCaptureScreenState();
}

class _SubsidizedCaptureScreenState extends State<SubsidizedCaptureScreen> {
  List<Product> _products = [];
  Product? _product;

  List<BatchStock> _batches = [];
  BatchStock? _batch;

  List<Customer> _customers = [];
  Customer? _customer;

  final _qty = TextEditingController();
  final _amount = TextEditingController();
  final _posTxn = TextEditingController();
  bool _onCredit = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final scope = AppScope.of(context);
    final products = await scope.products.all();
    final customers = await scope.customers.all();
    if (!mounted) return;
    setState(() {
      // Surface subsidised items first — the fast path is meant for them — but
      // don't hide the rest.
      _products = [
        ...products.where((p) => p.isSubsidizedFertilizer),
        ...products.where((p) => !p.isSubsidizedFertilizer),
      ];
      _customers = customers;
    });
  }

  Future<void> _onProduct(Product p) async {
    final batches = await AppScope.of(context).batches.forProduct(p.id);
    if (!mounted) return;
    setState(() {
      _product = p;
      _batches = batches;
      _batch = _suggestBatch(batches); // FEFO default
    });
  }

  BatchStock? _suggestBatch(List<BatchStock> batches) {
    if (batches.isEmpty) return null;
    for (final b in batches) {
      if (b.hasStock) return b;
    }
    return batches.first;
  }

  @override
  void dispose() {
    for (final c in [_qty, _amount, _posTxn]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final product = _product;
    if (product == null ||
        _qty.text.trim().isEmpty ||
        _amount.text.trim().isEmpty) {
      _snack(l10n.requiredField);
      return;
    }
    if (_onCredit && _customer == null) {
      _snack(l10n.creditNeedsCustomer);
      return;
    }

    final qtyMilli = Quantity.parse(_qty.text).milli;
    final amountPaise = Money.parseRupees(_amount.text).paise;
    if (qtyMilli <= 0) {
      _snack(l10n.requiredField);
      return;
    }

    setState(() => _saving = true);
    final posTxn = _posTxn.text.trim();
    await scope.billing.recordSubsidizedPosSale(
      productId: product.id,
      batchId: _batch?.batch.id,
      qtyMilli: qtyMilli,
      amountPaise: amountPaise,
      posTxnId: posTxn.isEmpty ? null : posTxn,
      onCredit: _onCredit,
      customerId: _onCredit ? _customer!.id : null,
    );
    if (!mounted) return;
    _snack(l10n.posSaleSaved);
    Navigator.of(context).pop(true);
  }

  void _snack(String msg) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.posCaptureTitle)),
      body: ListView(
        padding: AppDimens.screenPad,
        children: [
          _InfoNote(text: l10n.posCaptureHint),
          const SizedBox(height: AppDimens.m),
          DropdownMenu<Product>(
            key: const Key('pos-product-picker'),
            label: Text(l10n.selectProduct),
            width: double.infinity,
            enableFilter: true,
            onSelected: (p) {
              if (p != null) _onProduct(p);
            },
            dropdownMenuEntries: [
              for (final p in _products)
                DropdownMenuEntry(value: p, label: p.name),
            ],
          ),
          const SizedBox(height: 12),
          if (_batches.isNotEmpty)
            DropdownMenu<BatchStock>(
              key: const Key('pos-batch-picker'),
              label: Text(l10n.batchLabel),
              width: double.infinity,
              initialSelection: _batch,
              onSelected: (b) => setState(() => _batch = b),
              dropdownMenuEntries: [
                for (final b in _batches)
                  DropdownMenuEntry(
                    value: b,
                    label:
                        '${b.batch.batchNumber} · ${Quantity(b.stockMilli).format()} ${_product?.unit ?? ''}',
                  ),
              ],
            ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                key: const Key('pos-qty'),
                controller: _qty,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l10n.fieldQuantity,
                  suffixText: _product?.unit,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: const Key('pos-amount'),
                controller: _amount,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: l10n.fieldAmount),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          TextField(
            key: const Key('pos-txn'),
            controller: _posTxn,
            decoration: InputDecoration(
              labelText: '${l10n.fieldPosTxnId} (${l10n.optional})',
            ),
          ),
          SwitchListTile(
            key: const Key('pos-credit-switch'),
            value: _onCredit,
            onChanged: (v) => setState(() => _onCredit = v),
            title: Text(l10n.onCreditLabel),
            contentPadding: EdgeInsets.zero,
          ),
          if (_onCredit)
            DropdownMenu<Customer>(
              key: const Key('pos-customer-picker'),
              label: Text(l10n.selectCustomer),
              width: double.infinity,
              enableFilter: true,
              onSelected: (c) => setState(() => _customer = c),
              dropdownMenuEntries: [
                for (final c in _customers)
                  DropdownMenuEntry(value: c, label: c.name),
              ],
            ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(AppDimens.m),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('save-pos'),
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.point_of_sale, size: 18),
            label: Text(l10n.recordPosSale),
          ),
        ),
      ),
    );
  }
}

/// A quiet, secondary-toned info note — used for the "the govt PoS already
/// billed this" explainer so the capture screen reads as a record, not a bill.
class _InfoNote extends StatelessWidget {
  const _InfoNote({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(AppDimens.m),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: AppDimens.cardRadius,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline,
              size: 18, color: theme.colorScheme.onSecondaryContainer),
          const SizedBox(width: AppDimens.s),
          Expanded(
            child: Text(text,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSecondaryContainer)),
          ),
        ],
      ),
    );
  }
}
