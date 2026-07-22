import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../data/batch_repository.dart';
import '../data/billing_service.dart';
import '../data/customer_repository.dart';
import '../domain/bill_math.dart';
import '../domain/billing.dart';
import '../output/bill_of_supply.dart';
import 'bill_of_supply_view.dart';

/// One cart line held in UI state until the bill is saved. Qty and rate are
/// live text controllers so the shopkeeper can adjust them inline; the derived
/// amount recomputes on every keystroke.
class _CartLine {
  final Product product;
  List<BatchStock> batches;
  BatchStock? batch;
  final TextEditingController qty;
  final TextEditingController rate;

  _CartLine({
    required this.product,
    required this.batches,
    required this.batch,
    required this.qty,
    required this.rate,
  });

  int get qtyMilli {
    try {
      return Quantity.parse(qty.text).milli;
    } on FormatException {
      return 0;
    }
  }

  int get ratePaise {
    try {
      return Money.parseRupees(rate.text).paise;
    } on FormatException {
      return 0;
    }
  }

  void dispose() {
    qty.dispose();
    rate.dispose();
  }
}

/// Fast, keyboard-first billing for non-subsidised items. Scan/search adds a
/// line (FEFO batch, qty 1, sale price prefilled); adjust inline; pick payment;
/// save. On save the service writes stock-out + (for credit) a khata debit in
/// one transaction, then a Bill of Supply is shown to print/share.
class BillingScreen extends StatefulWidget {
  const BillingScreen({super.key});

  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> {
  final _scan = TextEditingController();
  final _scanFocus = FocusNode();
  final _amountPaid = TextEditingController();

  List<Product> _products = [];
  List<Customer> _customers = [];
  final List<_CartLine> _lines = [];

  String? _scheme; // read from config, never hardcoded (CLAUDE.md §8)
  String _paymentType = PaymentType.cash;
  Customer? _customer;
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
    final scheme = await scope.config.getString(ConfigKeys.gstScheme);
    if (!mounted) return;
    setState(() {
      _products = products;
      _customers = customers;
      _scheme = scheme ?? GstScheme.regular;
    });
  }

  @override
  void dispose() {
    _scan.dispose();
    _scanFocus.dispose();
    _amountPaid.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  // --- item entry -----------------------------------------------------------

  /// Barcode-wedge / typed search: a scanner types the code + Enter. Match by
  /// exact barcode first, else the first product whose name/hi/hsn contains the
  /// term, then add a line.
  Future<void> _addByCode(String value) async {
    final l10n = AppLocalizations.of(context);
    final term = value.trim();
    if (term.isEmpty) return;
    final scope = AppScope.of(context);
    var product = await scope.products.getByBarcode(term);
    product ??= _firstNameMatch(term);
    if (product == null) {
      _snack(l10n.itemNotFound(term));
      return;
    }
    await _addProduct(product);
    _scan.clear();
    if (mounted) _scanFocus.requestFocus();
  }

  Product? _firstNameMatch(String term) {
    final t = term.toLowerCase();
    for (final p in _products) {
      if (p.name.toLowerCase().contains(t) ||
          (p.nameHi ?? '').toLowerCase().contains(t) ||
          (p.hsnCode ?? '').toLowerCase().contains(t)) {
        return p;
      }
    }
    return null;
  }

  Future<void> _addProduct(Product p) async {
    final batches = await AppScope.of(context).batches.forProduct(p.id);
    if (!mounted) return;
    setState(() {
      _lines.add(_CartLine(
        product: p,
        batches: batches,
        batch: _suggestBatch(batches), // FEFO default
        qty: TextEditingController(text: '1'),
        rate: TextEditingController(
          text: p.salePricePaise == null
              ? ''
              : Money(p.salePricePaise!).format(symbol: false),
        ),
      ));
    });
  }

  BatchStock? _suggestBatch(List<BatchStock> batches) {
    if (batches.isEmpty) return null;
    for (final b in batches) {
      if (b.hasStock) return b;
    }
    return batches.first;
  }

  void _removeLine(_CartLine line) {
    setState(() {
      _lines.remove(line);
      line.dispose();
    });
  }

  // --- computation ----------------------------------------------------------

  List<SaleLineInput> _lineInputs() => [
        for (final l in _lines)
          if (l.qtyMilli > 0)
            SaleLineInput(
              productId: l.product.id,
              batchId: l.batch?.batch.id,
              qtyMilli: l.qtyMilli,
              unitPricePaise: l.ratePaise,
              gstRateBp: l.product.gstRateBp,
            ),
      ];

  ComputedBill? _bill() {
    if (_scheme == null) return null;
    final inputs = _lineInputs();
    if (inputs.isEmpty) return null;
    return computeBill(scheme: _scheme!, lines: inputs);
  }

  int _amountPaidPaise(ComputedBill bill) {
    switch (_paymentType) {
      case PaymentType.cash:
        return bill.payablePaise;
      case PaymentType.credit:
        return 0;
      default: // split
        try {
          final paid = Money.parseRupees(_amountPaid.text).paise;
          return paid.clamp(0, bill.payablePaise);
        } on FormatException {
          return 0;
        }
    }
  }

  // --- save -----------------------------------------------------------------

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final bill = _bill();
    if (bill == null) {
      _snack(l10n.noItemsYet);
      return;
    }
    final amountPaid = _amountPaidPaise(bill);
    final credit = bill.payablePaise - amountPaid;
    if (credit > 0 && _customer == null) {
      _snack(l10n.creditNeedsCustomer);
      return;
    }

    setState(() => _saving = true);
    final result = await scope.billing.recordSale(SaleRequest(
      customerId: _customer?.id,
      paymentType: _paymentType,
      amountPaidPaise: amountPaid,
      lines: _lineInputs(),
    ));
    final scheme = await scope.billing.gstScheme();
    final doc = await buildBillOfSupply(
      scope.db,
      storeId: scope.storeId,
      scheme: scheme,
      result: result,
    );
    if (!mounted) return;
    _snack(l10n.billSaved);
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => BillOfSupplyView(doc: doc)));
    if (mounted) _resetCart();
  }

  void _resetCart() {
    setState(() {
      for (final l in _lines) {
        l.dispose();
      }
      _lines.clear();
      _paymentType = PaymentType.cash;
      _customer = null;
      _amountPaid.clear();
      _saving = false;
    });
    _scanFocus.requestFocus();
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  // --- quick-add customer ---------------------------------------------------

  Future<void> _quickAddCustomer() async {
    final l10n = AppLocalizations.of(context);
    final name = TextEditingController();
    final phone = TextEditingController();
    final created = await showDialog<Customer?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.quickAddCustomer),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('new-customer-name'),
              controller: name,
              autofocus: true,
              decoration: InputDecoration(labelText: l10n.fieldCustomerName),
            ),
            TextField(
              key: const Key('new-customer-phone'),
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: '${l10n.fieldCustomerPhone} (${l10n.optional})',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('save-new-customer'),
            onPressed: () async {
              if (name.text.trim().isEmpty) return;
              final scope = AppScope.of(ctx);
              final id = await scope.customers.create(CustomerDraft(
                name: name.text.trim(),
                phone: phone.text.trim().isEmpty ? null : phone.text.trim(),
              ));
              final c = await scope.customers.getById(id);
              if (ctx.mounted) Navigator.of(ctx).pop(c);
            },
            child: Text(l10n.add),
          ),
        ],
      ),
    );
    name.dispose();
    phone.dispose();
    if (created != null && mounted) {
      setState(() {
        _customers = [..._customers, created]
          ..sort((a, b) => a.name.compareTo(b.name));
        _customer = created;
      });
    }
  }

  // --- build ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bill = _bill();
    final needsCustomer = _paymentType != PaymentType.cash;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.billingTitle)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: TextField(
              key: const Key('bill-scan'),
              controller: _scan,
              focusNode: _scanFocus,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.qr_code_scanner),
                hintText: l10n.scanOrSearchItem,
                border: const OutlineInputBorder(),
              ),
              onSubmitted: _addByCode,
            ),
          ),
          Expanded(
            child: _lines.isEmpty
                ? Center(child: Text(l10n.noItemsYet))
                : ListView.separated(
                    itemCount: _lines.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) => _CartLineTile(
                      line: _lines[i],
                      unitLabel: _lines[i].product.unit,
                      onChanged: () => setState(() {}),
                      onRemove: () => _removeLine(_lines[i]),
                      onBatch: (b) => setState(() => _lines[i].batch = b),
                    ),
                  ),
          ),
          const Divider(height: 1),
          _PaymentBar(
            l10n: l10n,
            paymentType: _paymentType,
            onPaymentType: (t) => setState(() => _paymentType = t),
            amountPaid: _amountPaid,
            onAmountPaidChanged: () => setState(() {}),
            needsCustomer: needsCustomer,
            customers: _customers,
            customer: _customer,
            onCustomer: (c) => setState(() => _customer = c),
            onQuickAddCustomer: _quickAddCustomer,
            bill: bill,
            saving: _saving,
            onSave: _save,
          ),
        ],
      ),
    );
  }
}

class _CartLineTile extends StatelessWidget {
  const _CartLineTile({
    required this.line,
    required this.unitLabel,
    required this.onChanged,
    required this.onRemove,
    required this.onBatch,
  });

  final _CartLine line;
  final String unitLabel;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  final ValueChanged<BatchStock?> onBatch;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final amount = line.qtyMilli > 0 && line.ratePaise > 0
        ? lineAmountPaise(Quantity(line.qtyMilli), line.ratePaise)
        : 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(line.product.name,
                    style: Theme.of(context).textTheme.titleSmall),
              ),
              Text(Money(amount).format(),
                  style: Theme.of(context).textTheme.titleSmall),
              IconButton(
                tooltip: l10n.removeLine,
                icon: const Icon(Icons.close, size: 18),
                onPressed: onRemove,
              ),
            ],
          ),
          Row(
            children: [
              SizedBox(
                width: 84,
                child: TextField(
                  controller: line.qty,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.fieldQuantity,
                    suffixText: unitLabel,
                  ),
                  onChanged: (_) => onChanged(),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 110,
                child: TextField(
                  controller: line.rate,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.fieldRate,
                  ),
                  onChanged: (_) => onChanged(),
                ),
              ),
              const SizedBox(width: 8),
              if (line.batches.isNotEmpty)
                Expanded(
                  child: DropdownButtonFormField<BatchStock>(
                    initialValue: line.batch,
                    isDense: true,
                    decoration:
                        InputDecoration(isDense: true, labelText: l10n.batchLabel),
                    items: [
                      for (final b in line.batches)
                        DropdownMenuItem(
                          value: b,
                          child: Text(
                            '${b.batch.batchNumber}'
                            '${b.hasStock ? '' : ' · ${l10n.batchNoStock}'}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: onBatch,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PaymentBar extends StatelessWidget {
  const _PaymentBar({
    required this.l10n,
    required this.paymentType,
    required this.onPaymentType,
    required this.amountPaid,
    required this.onAmountPaidChanged,
    required this.needsCustomer,
    required this.customers,
    required this.customer,
    required this.onCustomer,
    required this.onQuickAddCustomer,
    required this.bill,
    required this.saving,
    required this.onSave,
  });

  final AppLocalizations l10n;
  final String paymentType;
  final ValueChanged<String> onPaymentType;
  final TextEditingController amountPaid;
  final VoidCallback onAmountPaidChanged;
  final bool needsCustomer;
  final List<Customer> customers;
  final Customer? customer;
  final ValueChanged<Customer?> onCustomer;
  final VoidCallback onQuickAddCustomer;
  final ComputedBill? bill;
  final bool saving;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final payable = bill?.payablePaise ?? 0;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: PaymentType.cash, label: Text(l10n.payCash)),
              ButtonSegment(
                  value: PaymentType.credit, label: Text(l10n.payCredit)),
              ButtonSegment(
                  value: PaymentType.split, label: Text(l10n.paySplit)),
            ],
            selected: {paymentType},
            onSelectionChanged: (s) => onPaymentType(s.first),
          ),
          if (needsCustomer) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<Customer>(
                    key: const Key('customer-picker'),
                    initialValue: customer,
                    isExpanded: true,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: l10n.selectCustomer,
                    ),
                    items: [
                      for (final c in customers)
                        DropdownMenuItem(value: c, child: Text(c.name)),
                    ],
                    onChanged: onCustomer,
                  ),
                ),
                IconButton(
                  key: const Key('add-customer'),
                  tooltip: l10n.quickAddCustomer,
                  icon: const Icon(Icons.person_add_alt),
                  onPressed: onQuickAddCustomer,
                ),
              ],
            ),
          ],
          if (paymentType == PaymentType.split) ...[
            const SizedBox(height: 8),
            TextField(
              key: const Key('amount-paid'),
              controller: amountPaid,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                isDense: true,
                labelText: l10n.fieldAmountPaid,
              ),
              onChanged: (_) => onAmountPaidChanged(),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l10n.payableLabel,
                  style: Theme.of(context).textTheme.titleMedium),
              Text(
                Money(payable).format(),
                key: const Key('payable-total'),
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('save-bill'),
            onPressed: saving ? null : onSave,
            child: Text(l10n.saveBill),
          ),
        ],
      ),
    );
  }
}
