import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/auth/permissions.dart';
import '../../../core/money/money.dart';
import '../../../data/local/database.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/grid.dart';
import '../data/staff_advance_repository.dart';
import '../domain/staff_advance.dart';

/// One employee's advance ledger: every advance and repayment oldest-first with
/// a running balance, ending at what they currently owe.
///
/// Same shape as the customer and supplier statements on purpose — it is the
/// same idea pointed at a third party, and a shopkeeper who can read one can
/// read all three. Corrections are reversing entries; nothing here edits
/// history (CLAUDE.md §4).
class StaffAdvanceStatementScreen extends StatelessWidget {
  const StaffAdvanceStatementScreen({super.key, required this.staff});

  final StaffData staff;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final canManage = scope.staffSession.can(Perm.staffAdvanceManage);
    final canReverse = scope.staffSession.can(Perm.ledgerReverse);

    return Scaffold(
      appBar: AppBar(title: Text(staff.name)),
      body: Column(
        children: [
          _BalanceHeader(staff: staff),
          _ColumnHeader(l10n: l10n),
          Expanded(
            child: StreamBuilder<List<StaffAdvanceRow>>(
              stream: scope.staffAdvances.watchStatement(staff.id),
              builder: (context, snap) {
                final rows = snap.data ?? const <StaffAdvanceRow>[];
                if (snap.connectionState == ConnectionState.waiting &&
                    !snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (rows.isEmpty) {
                  return Center(
                    child: Text(l10n.advancesStatementEmpty,
                        key: const Key('advance-statement-empty')),
                  );
                }
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) => _AdvanceEntryTile(
                    row: rows[i],
                    canReverse: canReverse,
                    onReverse: () => _confirmReverse(context, rows[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: canManage
          ? _ActionBar(staff: staff, l10n: l10n)
          : null,
    );
  }

  Future<void> _confirmReverse(BuildContext context, StaffAdvanceRow row) async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.reverseEntry),
        content: Text(l10n.reverseConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.reverse),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // A correction is a NEW opposite-signed entry; the original is untouched.
    await scope.staffAdvances
        .recordReversal(row.entry, note: l10n.ledgerReversal);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.reversedToast)));
    }
  }
}

class _BalanceHeader extends StatelessWidget {
  const _BalanceHeader({required this.staff});
  final StaffData staff;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);

    return StreamBuilder<int>(
      stream: scope.db.watchStaffAdvanceBalancePaise(staff.id),
      builder: (context, snap) {
        final owed = snap.data ?? 0;
        final tone = owed > 0
            ? AmountTone.owed
            : (owed < 0 ? AmountTone.received : AmountTone.neutral);
        final bg = owed > 0
            ? khata.owedContainer
            : (owed < 0
                ? khata.receivedContainer
                : theme.colorScheme.surfaceContainer);

        return Container(
          width: double.infinity,
          color: bg,
          padding: const EdgeInsets.fromLTRB(
              AppDimens.l, AppDimens.m, AppDimens.l, AppDimens.m),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  (owed < 0 ? l10n.advancesShopOwes : l10n.advancesOutstanding)
                      .toUpperCase(),
                  style: theme.textTheme.labelSmall,
                ),
              ),
              AmountText(
                Money(owed.abs()),
                key: const Key('advance-balance'),
                tone: tone,
                style: theme.textTheme.headlineMedium,
              ),
            ],
          ),
        );
      },
    );
  }
}

const double _kMarkW = 28;
const double _kMoveW = 92;
const double _kBalW = 104;

class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader({required this.l10n});
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) => KGridHeader(cells: [
        const KHeaderCell('', width: _kMarkW),
        KHeaderCell(l10n.itemHeader),
        KHeaderCell(l10n.amountHeader, width: _kMoveW, align: TextAlign.right),
        KHeaderCell(l10n.runningBalanceLabel,
            width: _kBalW, align: TextAlign.right, rule: true),
      ]);
}

class _AdvanceEntryTile extends StatelessWidget {
  const _AdvanceEntryTile({
    required this.row,
    required this.canReverse,
    required this.onReverse,
  });

  final StaffAdvanceRow row;
  final bool canReverse;
  final VoidCallback onReverse;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final e = row.entry;
    final isCharge = e.amountPaise > 0;
    final bal = row.runningBalancePaise;
    final balColor = bal > 0
        ? khata.owed
        : (bal < 0 ? khata.received : theme.colorScheme.onSurfaceVariant);

    return KGridRow(
      minHeight: 46,
      children: [
        SizedBox(
          width: _kMarkW,
          child: isCharge && canReverse
              ? IconButton(
                  tooltip: l10n.reverseEntry,
                  icon: const Icon(Icons.undo, size: 15),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 26, minHeight: 26),
                  visualDensity: VisualDensity.compact,
                  color: theme.colorScheme.onSurfaceVariant,
                  onPressed: onReverse,
                )
              : (isCharge
                  ? const SizedBox.shrink()
                  : Icon(Icons.south_west, size: 14, color: khata.received)),
        ),
        kCell(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_entryLabel(l10n, e), style: theme.textTheme.titleSmall),
              Text(
                [e.entryDate, if ((e.note ?? '').isNotEmpty) e.note!]
                    .join('  ·  '),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        kCell(
          AmountText(
            Money(e.amountPaise),
            tone: isCharge ? AmountTone.owed : AmountTone.received,
            showSign: true,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          width: _kMoveW,
          align: Alignment.centerRight,
        ),
        kCell(
          AmountText(
            Money(bal),
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700, color: balColor),
          ),
          width: _kBalW,
          align: Alignment.centerRight,
          rule: true,
        ),
      ],
    );
  }
}

String _entryLabel(AppLocalizations l10n, StaffAdvanceEntry e) =>
    switch (e.type) {
      StaffAdvanceType.opening => l10n.advancesOpening,
      StaffAdvanceType.repayment => l10n.advancesRepayment,
      StaffAdvanceType.adjustment =>
        e.sourceId != null ? l10n.ledgerReversal : l10n.ledgerAdjustment,
      _ => l10n.advancesAdvance,
    };

/// Give an advance, or take a repayment. Two buttons because they are two
/// different acts and typing a minus sign is not a user interface.
class _ActionBar extends StatelessWidget {
  const _ActionBar({required this.staff, required this.l10n});

  final StaffData staff;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        border: Border(top: BorderSide(color: theme.colorScheme.outline)),
      ),
      padding: const EdgeInsets.all(AppDimens.m),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('give-advance'),
              icon: const Icon(Icons.north_east, size: 18),
              label: Text(l10n.advancesGive),
              onPressed: () => _amountDialog(context, isAdvance: true),
            ),
          ),
          const SizedBox(width: AppDimens.s),
          Expanded(
            child: FilledButton.icon(
              key: const Key('record-repayment'),
              icon: const Icon(Icons.south_west, size: 18),
              label: Text(l10n.advancesRepay),
              onPressed: () => _amountDialog(context, isAdvance: false),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _amountDialog(BuildContext context,
      {required bool isAdvance}) async {
    final scope = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final amount = TextEditingController();
    final note = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: Key(isAdvance ? 'give-advance-dialog' : 'repayment-dialog'),
        title: Text(isAdvance ? l10n.advancesGive : l10n.advancesRepay),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('advance-amount'),
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: l10n.fieldAmount),
            ),
            const SizedBox(height: AppDimens.s),
            TextField(
              key: const Key('advance-note'),
              controller: note,
              decoration: InputDecoration(labelText: l10n.fieldNotes),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('advance-save'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.save),
          ),
        ],
      ),
    );
    if (ok != true) return;

    final Money parsed;
    try {
      // Rupee input goes through Money.parseRupees, never a double
      // (CLAUDE.md §1).
      parsed = Money.parseRupees(amount.text);
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.requiredField)));
      return;
    }
    if (parsed.paise <= 0) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.requiredField)));
      return;
    }

    final text = note.text.trim();
    if (isAdvance) {
      await scope.staffAdvances.recordAdvance(
        staffId: staff.id,
        amountPaise: parsed.paise,
        note: text.isEmpty ? null : text,
      );
    } else {
      await scope.staffAdvances.recordRepayment(
        staffId: staff.id,
        amountPaise: parsed.paise,
        note: text.isEmpty ? null : text,
      );
    }
    messenger.showSnackBar(SnackBar(content: Text(l10n.savedToast)));
  }
}
