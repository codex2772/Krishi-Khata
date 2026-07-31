import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../../data/local/database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/grid.dart';
import '../../../ui/widgets/key_hint.dart';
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

  /// True when the sale may proceed. Asks only when a pesticide line is present
  /// AND the shop's pesticide licence has actually lapsed — a shop with no
  /// pesticide licence on file is a data gap, not a proven offence, so billing
  /// stays quiet rather than crying wolf on every sale.
  Future<bool> _confirmPesticideLicence() async {
    final scope = AppScope.of(context);
    final l10n = AppLocalizations.of(context);

    final sellsPesticide =
        _lines.any((l) => l.product.requiresPesticideLicense);
    if (!sellsPesticide) return true;
    if (!await scope.licences.pesticideLicenceExpired()) return true;
    if (!mounted) return false;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.gpp_bad),
        title: Text(l10n.licenceExpired),
        content: Text(l10n.pesticideLicenceWarning),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('billing-sell-anyway'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.sellAnyway),
          ),
        ],
      ),
    );
    return proceed ?? false;
  }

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

    // Warn — never block — when a pesticide is going out on a lapsed licence.
    // Selling it is an offence, but the shopkeeper decides; the app's job is to
    // make sure they are not uninformed.
    if (!await _confirmPesticideLicence()) return;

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
    await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => BillOfSupplyView(doc: doc)));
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
    final theme = Theme.of(context);
    final bill = _bill();
    final needsCustomer = _paymentType != PaymentType.cash;

    return CallbackShortcuts(
      // Keyboard-first: F2 saves the bill from anywhere on the screen; Enter in
      // the scan field already adds a line (TextInputAction.search).
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): () {
          if (!_saving) _save();
        },
      },
      child: Focus(
        autofocus: false,
        child: Scaffold(
          appBar: AppBar(title: Text(l10n.billingTitle)),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppDimens.m, AppDimens.m, AppDimens.m, AppDimens.s),
                child: TextField(
                  key: const Key('bill-scan'),
                  controller: _scan,
                  focusNode: _scanFocus,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  style: theme.textTheme.titleMedium,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.qr_code_scanner, size: 20),
                    hintText: l10n.scanOrSearchItem,
                  ),
                  onSubmitted: _addByCode,
                ),
              ),
              if (_lines.isNotEmpty) const _CartHeader(),
              Expanded(
                child: _lines.isEmpty
                    ? _EmptyCart(l10n: l10n)
                    : ListView.builder(
                        itemCount: _lines.length,
                        itemBuilder: (context, i) => _CartLineTile(
                          line: _lines[i],
                          unitLabel: _lines[i].product.unit,
                          onChanged: () => setState(() {}),
                          onRemove: () => _removeLine(_lines[i]),
                          onBatch: (b) => setState(() => _lines[i].batch = b),
                        ),
                      ),
              ),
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
        ),
      ),
    );
  }
}

/// Empty-cart placeholder — a quiet prompt, keyboard-forward.
class _EmptyCart extends StatelessWidget {
  const _EmptyCart({required this.l10n});
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.receipt_long_outlined,
              size: 40, color: theme.colorScheme.outline),
          const SizedBox(height: AppDimens.s),
          Text(l10n.noItemsYet, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

// Cart column widths — shared by the header and every row so they align.
const double _kQtyW = 58;
const double _kRateW = 84;
const double _kAmtW = 96;
const double _kXW = 28;

/// Column header for the cart: the qty / rate / amount columns read as a grid.
class _CartHeader extends StatelessWidget {
  const _CartHeader();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return KGridHeader(cells: [
      KHeaderCell(l10n.qtyHeader, width: _kQtyW, align: TextAlign.right),
      KHeaderCell(l10n.rateHeader, width: _kRateW, align: TextAlign.right),
      KHeaderCell(l10n.itemHeader),
      KHeaderCell(l10n.amountHeader, width: _kAmtW, align: TextAlign.right),
      const KHeaderCell('', width: _kXW),
    ]);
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
    final theme = Theme.of(context);
    final amount = line.qtyMilli > 0 && line.ratePaise > 0
        ? lineAmountPaise(Quantity(line.qtyMilli), line.ratePaise)
        : 0;

    Widget field(TextEditingController c, {String? prefix, String? suffix}) =>
        SizedBox(
          height: 30,
          child: TextField(
            controller: c,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.right,
            style: theme.textTheme.bodyMedium,
            decoration: InputDecoration(
              isDense: true,
              prefixText: prefix,
              suffixText: suffix,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
            ),
            onChanged: (_) => onChanged(),
          ),
        );

    return KGridRow(children: [
      kCell(field(line.qty, suffix: unitLabel), width: _kQtyW),
      kCell(field(line.rate, prefix: '₹'), width: _kRateW),
      kCell(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(line.product.name,
                style: theme.textTheme.titleSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            if (line.batches.isNotEmpty)
              SizedBox(
                height: 18,
                child: DropdownButtonFormField<BatchStock>(
                  initialValue: line.batch,
                  isDense: true,
                  isExpanded: true,
                  style: theme.textTheme.bodySmall,
                  decoration: const InputDecoration(
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                  ),
                  icon: const Icon(Icons.arrow_drop_down, size: 16),
                  items: [
                    for (final b in line.batches)
                      DropdownMenuItem(
                        value: b,
                        child: Text(
                          '${l10n.batchLabel} ${b.batch.batchNumber}'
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
      ),
      kCell(
        AmountText(Money(amount),
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w600)),
        width: _kAmtW,
        align: Alignment.centerRight,
      ),
      SizedBox(
        width: _kXW,
        child: InkWell(
          onTap: onRemove,
          child: Icon(Icons.close,
              size: 16, color: theme.colorScheme.onSurfaceVariant),
        ),
      ),
    ]);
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

  /// What the shop actually collects now (for the on-khata preview).
  int _paidPaise(int payable) {
    switch (paymentType) {
      case PaymentType.cash:
        return payable;
      case PaymentType.credit:
        return 0;
      default:
        try {
          return Money.parseRupees(amountPaid.text).paise.clamp(0, payable);
        } on FormatException {
          return 0;
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final payable = bill?.payablePaise ?? 0;
    final onKhata = payable - _paidPaise(payable);

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        border:
            Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(
          AppDimens.m, AppDimens.s, AppDimens.m, AppDimens.m),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<String>(
            showSelectedIcon: false,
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
            const SizedBox(height: AppDimens.s),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<Customer>(
                    key: const Key('customer-picker'),
                    initialValue: customer,
                    isExpanded: true,
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.person_outline, size: 18),
                      labelText: l10n.selectCustomer,
                    ),
                    items: [
                      for (final c in customers)
                        DropdownMenuItem(value: c, child: Text(c.name)),
                    ],
                    onChanged: onCustomer,
                  ),
                ),
                const SizedBox(width: AppDimens.xs),
                IconButton.outlined(
                  key: const Key('add-customer'),
                  tooltip: l10n.quickAddCustomer,
                  icon: const Icon(Icons.person_add_alt, size: 18),
                  onPressed: onQuickAddCustomer,
                ),
              ],
            ),
          ],
          if (paymentType == PaymentType.split) ...[
            const SizedBox(height: AppDimens.s),
            TextField(
              key: const Key('amount-paid'),
              controller: amountPaid,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                isDense: true,
                prefixText: '₹ ',
                labelText: l10n.fieldAmountPaid,
              ),
              onChanged: (_) => onAmountPaidChanged(),
            ),
          ],
          const SizedBox(height: AppDimens.s),
          // Payable — the headline number, tabular so it never jitters.
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(l10n.payableLabel, style: theme.textTheme.titleMedium),
              AmountText(
                Money(payable),
                key: const Key('payable-total'),
                style: theme.textTheme.headlineSmall,
              ),
            ],
          ),
          if (needsCustomer && onKhata > 0) ...[
            const SizedBox(height: 2),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(l10n.balanceKhataLabel,
                    style:
                        theme.textTheme.bodySmall?.copyWith(color: khata.owed)),
                AmountText(Money(onKhata),
                    tone: AmountTone.owed, style: theme.textTheme.titleSmall),
              ],
            ),
          ],
          const SizedBox(height: AppDimens.s),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('save-bill'),
                  onPressed: saving ? null : onSave,
                  icon: const Icon(Icons.check, size: 18),
                  label: Text(l10n.saveBill),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.s),
          Center(
            child: KeyHintBar(hints: [
              KeyHint(keyLabel: 'Enter', action: l10n.kbdAddItem),
              KeyHint(keyLabel: 'F2', action: l10n.kbdSaveBill),
            ]),
          ),
        ],
      ),
    );
  }
}
