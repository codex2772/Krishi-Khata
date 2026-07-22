import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../data/local/database.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/khata.dart';

/// Record a collection against a customer's account (not matched line-by-line to
/// invoices — how these shops actually settle). Writes a payment document + a
/// signed CREDIT ledger entry in one transaction (CLAUDE.md §4).
class RecordPaymentScreen extends StatefulWidget {
  const RecordPaymentScreen({super.key, required this.customer});

  final Customer customer;

  @override
  State<RecordPaymentScreen> createState() => _RecordPaymentScreenState();
}

class _RecordPaymentScreenState extends State<RecordPaymentScreen> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _method = PaymentMethod.cash;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    int amount;
    try {
      amount = Money.parseRupees(_amount.text).paise;
    } on FormatException {
      _snack(l10n.requiredField);
      return;
    }
    if (amount <= 0) {
      _snack(l10n.requiredField);
      return;
    }
    setState(() => _saving = true);
    await scope.payments.recordPayment(
      customerId: widget.customer.id,
      amountPaise: amount,
      method: _method,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
    );
    if (!mounted) return;
    _snack(l10n.paymentSaved);
    Navigator.of(context).pop(true);
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  String _methodLabel(AppLocalizations l10n, String m) {
    switch (m) {
      case PaymentMethod.cash:
        return l10n.payCash;
      case PaymentMethod.upi:
        return l10n.methodUpi;
      case PaymentMethod.cheque:
        return l10n.methodCheque;
      case PaymentMethod.bank:
        return l10n.methodBank;
      default:
        return m;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('${l10n.recordPayment} · ${widget.customer.name}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Current outstanding, live, so the shopkeeper sees what's owed while
          // taking a payment.
          StreamBuilder<int>(
            stream: scope.db.watchCustomerOutstandingPaise(widget.customer.id),
            builder: (context, snap) => Card(
              child: ListTile(
                title: Text(l10n.outstanding),
                trailing: Text(
                  Money(snap.data ?? 0).format(),
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('payment-amount'),
            controller: _amount,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l10n.fieldAmount,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Text(l10n.paymentMethodLabel,
              style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: [
              for (final m in PaymentMethod.all)
                ButtonSegment(value: m, label: Text(_methodLabel(l10n, m))),
            ],
            selected: {_method},
            onSelectionChanged: (s) => setState(() => _method = s.first),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _note,
            decoration: InputDecoration(
              labelText: '${l10n.fieldNote} (${l10n.optional})',
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton(
          key: const Key('save-payment'),
          onPressed: _saving ? null : _save,
          child: Text(l10n.savePayment),
        ),
      ),
    );
  }
}
