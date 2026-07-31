import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../data/local/database.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/widgets/amount_text.dart';

/// Pay a distributor. Writes a `supplier_payments` document and a negative
/// ledger entry that reduces the derived payable by exactly this amount.
class RecordSupplierPaymentScreen extends StatefulWidget {
  const RecordSupplierPaymentScreen({super.key, required this.supplier});

  final Supplier supplier;

  @override
  State<RecordSupplierPaymentScreen> createState() =>
      _RecordSupplierPaymentScreenState();
}

class _RecordSupplierPaymentScreenState
    extends State<RecordSupplierPaymentScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _method = 'cash';
  bool _busy = false;

  static const _methods = ['cash', 'upi', 'cheque', 'bank'];

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  String _methodLabel(AppLocalizations l10n, String m) => switch (m) {
        'upi' => l10n.methodUpi,
        'cheque' => l10n.methodCheque,
        'bank' => l10n.methodBank,
        _ => l10n.payCash,
      };

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    final Money amount;
    try {
      amount = Money.parseRupees(_amount.text);
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.requiredField)));
      return;
    }
    if (amount.paise <= 0) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.requiredField)));
      return;
    }

    setState(() => _busy = true);
    await scope.supplierPayments.recordPayment(
      supplierId: widget.supplier.id,
      amountPaise: amount.paise,
      method: _method,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    messenger.showSnackBar(SnackBar(content: Text(l10n.paidToSupplier)));
    navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text('${l10n.payToSupplier} · ${widget.supplier.name}'),
      ),
      body: ListView(
        padding: AppDimens.screenPad,
        children: [
          Row(
            children: [
              Text(l10n.totalPayable, style: theme.textTheme.labelSmall),
              const Spacer(),
              StreamBuilder<int>(
                stream: scope.db.watchSupplierPayablePaise(widget.supplier.id),
                builder: (context, snap) => AmountText(
                  Money(snap.data ?? 0),
                  tone: AmountTone.owed,
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.l),
          TextField(
            key: const Key('supplier-payment-amount'),
            controller: _amount,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.fieldAmount),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: AppDimens.m),
          Text(l10n.paymentMethodLabel, style: theme.textTheme.labelSmall),
          const SizedBox(height: AppDimens.s),
          SegmentedButton<String>(
            key: const Key('supplier-payment-method'),
            segments: [
              for (final m in _methods)
                ButtonSegment(value: m, label: Text(_methodLabel(l10n, m))),
            ],
            selected: {_method},
            onSelectionChanged: (s) => setState(() => _method = s.first),
          ),
          const SizedBox(height: AppDimens.m),
          TextField(
            controller: _note,
            decoration: InputDecoration(
              labelText: '${l10n.fieldNote} (${l10n.optional})',
            ),
          ),
          const SizedBox(height: AppDimens.xl),
          FilledButton(
            key: const Key('supplier-payment-save'),
            onPressed: _busy ? null : _save,
            child: Text(l10n.savePayment),
          ),
        ],
      ),
    );
  }
}
