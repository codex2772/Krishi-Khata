import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/key_hint.dart';
import '../data/ledger_repository.dart';

/// Bulk opening-balance onboarding for a shop starting mid-season: enter each
/// farmer's existing udhaar fast. Type name + amount, press Enter to stage the
/// row and jump back to the name field. On save each row becomes a new customer
/// and one `opening` ledger entry, in a single transaction (CLAUDE.md §4-5).
class OpeningBalanceScreen extends StatefulWidget {
  const OpeningBalanceScreen({super.key});

  @override
  State<OpeningBalanceScreen> createState() => _OpeningBalanceScreenState();
}

class _OpeningBalanceScreenState extends State<OpeningBalanceScreen> {
  final _name = TextEditingController();
  final _village = TextEditingController();
  final _amount = TextEditingController();
  final _nameFocus = FocusNode();

  final List<OpeningBalanceDraft> _rows = [];
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _village.dispose();
    _amount.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _addRow() {
    final l10n = AppLocalizations.of(context);
    final name = _name.text.trim();
    if (name.isEmpty || _amount.text.trim().isEmpty) {
      _snack(l10n.requiredField);
      return;
    }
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
    setState(() {
      _rows.add(OpeningBalanceDraft(
        name: name,
        village: _village.text.trim().isEmpty ? null : _village.text.trim(),
        amountPaise: amount,
      ));
      _name.clear();
      _village.clear();
      _amount.clear();
    });
    _nameFocus.requestFocus(); // keep flying through the list
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    if (_rows.isEmpty) {
      _snack(l10n.openingNeedsRows);
      return;
    }
    setState(() => _saving = true);
    await AppScope.of(context).ledger.recordOpeningBalances(_rows);
    if (!mounted) return;
    _snack(l10n.openingBalancesSaved);
    Navigator.of(context).pop(true);
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.openingBalanceTitle)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Text(l10n.openingBalanceHint,
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      key: const Key('opening-name'),
                      controller: _name,
                      focusNode: _nameFocus,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(labelText: l10n.fieldName),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _village,
                      decoration:
                          InputDecoration(labelText: l10n.fieldCustomerVillage),
                    ),
                  ),
                ]),
                Row(children: [
                  Expanded(
                    child: TextField(
                      key: const Key('opening-amount'),
                      controller: _amount,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      decoration:
                          InputDecoration(labelText: l10n.fieldOpeningAmount),
                      onSubmitted: (_) => _addRow(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('opening-add-row'),
                    onPressed: _addRow,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(l10n.addRow),
                  ),
                ]),
                const SizedBox(height: AppDimens.s),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: KeyHint(keyLabel: 'Enter', action: l10n.kbdNextRow),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _rows.isEmpty
                ? Center(child: Text(l10n.openingNeedsRows))
                : ListView.builder(
                    itemCount: _rows.length,
                    itemBuilder: (context, i) {
                      final r = _rows[i];
                      final sub = (r.village ?? '').isEmpty ? null : r.village;
                      return ListTile(
                        dense: true,
                        title: Text(r.name),
                        subtitle: sub == null ? null : Text(sub),
                        trailing: AmountText(
                          Money(r.amountPaise),
                          tone: AmountTone.owed,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        leading: IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(() => _rows.removeAt(i)),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton(
          key: const Key('save-opening-balances'),
          onPressed: _saving ? null : _save,
          child: Text(l10n.saveOpeningBalances),
        ),
      ),
    );
  }
}
