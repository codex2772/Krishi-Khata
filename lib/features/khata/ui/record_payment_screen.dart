import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../data/local/database.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/key_hint.dart';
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
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f2): () {
          if (!_saving) _save();
        },
      },
      child: Focus(
        autofocus: false,
        child: Scaffold(
          appBar: AppBar(
              title: Text('${l10n.recordPayment} · ${widget.customer.name}')),
          body: ListView(
            padding: AppDimens.screenPad,
            children: [
              // Current outstanding, live, so the shopkeeper sees what's owed
              // while taking a payment.
              StreamBuilder<int>(
                stream:
                    scope.db.watchCustomerOutstandingPaise(widget.customer.id),
                builder: (context, snap) {
                  final owed = snap.data ?? 0;
                  return Container(
                    decoration: BoxDecoration(
                      color: khata.owedContainer,
                      borderRadius: AppDimens.cardRadius,
                      border:
                          Border.all(color: khata.owed.withValues(alpha: 0.2)),
                    ),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.l, vertical: AppDimens.m),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(l10n.outstanding.toUpperCase(),
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: khata.onOwedContainer)),
                        AmountText(Money(owed),
                            tone: AmountTone.owed,
                            style: theme.textTheme.headlineSmall),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: AppDimens.l),
              Text(l10n.fieldAmount,
                  style: theme.textTheme.labelLarge
                      ?.copyWith(color: khata.received)),
              const SizedBox(height: AppDimens.s),
              TextField(
                key: const Key('payment-amount'),
                controller: _amount,
                autofocus: true,
                keyboardType: TextInputType.number,
                style: theme.textTheme.headlineSmall,
                decoration: const InputDecoration(prefixText: '₹  '),
              ),
              const SizedBox(height: AppDimens.l),
              Text(l10n.paymentMethodLabel, style: theme.textTheme.labelLarge),
              const SizedBox(height: AppDimens.s),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  for (final m in PaymentMethod.all)
                    ButtonSegment(value: m, label: Text(_methodLabel(l10n, m))),
                ],
                selected: {_method},
                onSelectionChanged: (s) => setState(() => _method = s.first),
              ),
              const SizedBox(height: AppDimens.l),
              TextField(
                controller: _note,
                decoration: InputDecoration(
                  labelText: '${l10n.fieldNote} (${l10n.optional})',
                ),
              ),
            ],
          ),
          bottomNavigationBar: _SaveBar(
            saving: _saving,
            onSave: _save,
            label: l10n.savePayment,
            hint: KeyHint(keyLabel: 'F2', action: l10n.kbdRecordPayment),
          ),
        ),
      ),
    );
  }
}

/// A save bar with an icon button and a keyboard hint — reused shape across the
/// keyboard-first screens.
class _SaveBar extends StatelessWidget {
  const _SaveBar({
    required this.saving,
    required this.onSave,
    required this.label,
    required this.hint,
  });

  final bool saving;
  final VoidCallback onSave;
  final String label;
  final KeyHint hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('save-payment'),
              onPressed: saving ? null : onSave,
              icon: const Icon(Icons.check, size: 18),
              label: Text(label),
            ),
          ),
          const SizedBox(height: AppDimens.s),
          hint,
        ],
      ),
    );
  }
}
