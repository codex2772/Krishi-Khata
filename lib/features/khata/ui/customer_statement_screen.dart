import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/auth/permissions.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/money.dart';
import '../../../core/platform/link_launcher.dart';
import '../../../data/local/database.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/grid.dart';
import '../../billing/domain/billing.dart';
import '../../billing/output/whatsapp_share.dart';
import '../data/ledger_repository.dart';
import 'customer_form_screen.dart';
import 'record_payment_screen.dart';

/// A customer's khata statement: a running ledger built purely from
/// `ledger_entries` (opening + credit-sale debits + payment credits +
/// corrections), oldest-first so it reads like a paper bahi-khata and ends at
/// the current outstanding. Record payment, send a WhatsApp reminder, and
/// correct mistakes by APPENDING a reversing entry — never editing history.
class CustomerStatementScreen extends StatelessWidget {
  const CustomerStatementScreen({super.key, required this.customer});

  final Customer customer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);

    return Scaffold(
      appBar: AppBar(
        title: StreamBuilder<Customer?>(
          stream: scope.customers.watchById(customer.id),
          builder: (context, snap) => Text(snap.data?.name ?? customer.name),
        ),
        actions: [
          IconButton(
            tooltip: l10n.sendReminder,
            icon: const Icon(Icons.chat_outlined),
            onPressed: () => _sendReminder(context),
          ),
          IconButton(
            tooltip: l10n.editCustomerTitle,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => CustomerFormScreen(existing: customer))),
          ),
        ],
      ),
      body: Column(
        children: [
          _OutstandingHeader(customer: customer),
          _LedgerColumnHeader(l10n: l10n),
          Expanded(
            // Who took each payment is the question a shopkeeper asks this
            // screen when a figure looks wrong, so the names are loaded with
            // the statement rather than looked up per row.
            child: FutureBuilder<Map<String, String>>(
              future: scope.staff.namesById(),
              builder: (context, nameSnap) {
                final staffNames =
                    nameSnap.data ?? const <String, String>{};
                return StreamBuilder<List<StatementRow>>(
                  stream: scope.ledger.watchStatement(customer.id),
                  builder: (context, snap) {
                    final rows = snap.data ?? const <StatementRow>[];
                    if (snap.connectionState == ConnectionState.waiting &&
                        !snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (rows.isEmpty) {
                      return Center(child: Text(l10n.statementEmpty));
                    }
                    return ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, i) => _StatementTile(
                        row: rows[i],
                        staffNames: staffNames,
                        canReverse: scope.staffSession.can(Perm.ledgerReverse),
                        onReverse: () => _confirmReverse(context, rows[i]),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: scope.staffSession.can(Perm.paymentRecord)
          ? _RecordPaymentBar(customer: customer, l10n: l10n)
          : null,
    );
  }

  Future<void> _confirmReverse(BuildContext context, StatementRow row) async {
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
    // Correction = a NEW reversing entry; the original row is never mutated.
    await scope.ledger.recordReversal(row.entry, note: l10n.ledgerReversal);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.reversedToast)));
    }
  }

  Future<void> _sendReminder(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final template =
        await scope.config.getString(ConfigKeys.reminderTemplate) ?? '';
    final outstanding = await scope.db.customerOutstandingPaise(customer.id);
    final message = template
        .replaceAll(ReminderTokens.name, customer.name)
        .replaceAll(ReminderTokens.amount, Money(outstanding).format());
    final uri = WhatsAppShare.uri(phone: customer.phone, message: message);
    if (!context.mounted) return;

    // Honest about the deep-link: WhatsApp opens with the reminder pre-filled
    // and the shopkeeper taps send; nothing goes out automatically.
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(l10n.reminderNote)));

    if (await const LinkLauncher().open(uri)) return;

    // Launch failed: fall back to showing the message so it can still be sent.
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.reminderTitle),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.shareFailed, style: Theme.of(ctx).textTheme.bodySmall),
              const SizedBox(height: 12),
              Text(message),
              const SizedBox(height: 12),
              SelectableText(uri.toString(),
                  style: const TextStyle(fontFamily: 'monospace')),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: message));
              if (ctx.mounted) {
                ScaffoldMessenger.of(ctx)
                    .showSnackBar(SnackBar(content: Text(l10n.copied)));
              }
            },
            child: Text(l10n.copyMessage),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
  }
}

class _OutstandingHeader extends StatelessWidget {
  const _OutstandingHeader({required this.customer});
  final Customer customer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final subtitle = [
      if ((customer.village ?? '').isNotEmpty) customer.village!,
      if ((customer.phone ?? '').isNotEmpty) customer.phone!,
    ].join('  ·  ');

    return StreamBuilder<int>(
      stream: scope.db.watchCustomerOutstandingPaise(customer.id),
      builder: (context, snap) {
        final owed = snap.data ?? 0;
        // owed > 0: farmer owes the shop (udhaar). owed < 0: farmer is in
        // advance/credit. == 0: settled.
        final tone = owed > 0
            ? AmountTone.owed
            : (owed < 0 ? AmountTone.received : AmountTone.neutral);
        final label = owed < 0 ? l10n.advanceLabel : l10n.outstanding;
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
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label.toUpperCase(),
                        style: theme.textTheme.labelSmall),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(subtitle, style: theme.textTheme.bodySmall),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppDimens.m),
              AmountText(
                Money(owed.abs()),
                key: const Key('statement-outstanding'),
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

// Ledger column widths — shared by header and rows.
const double _kMarkW = 28;
const double _kMoveW = 92;
const double _kBalW = 104;

/// The bahi-khata column titles — Particulars · Amount · Balance — so the
/// running ledger reads like the page a shopkeeper turns around to a farmer.
class _LedgerColumnHeader extends StatelessWidget {
  const _LedgerColumnHeader({required this.l10n});
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    return KGridHeader(cells: [
      const KHeaderCell('', width: _kMarkW),
      KHeaderCell(l10n.itemHeader),
      KHeaderCell(l10n.amountHeader, width: _kMoveW, align: TextAlign.right),
      KHeaderCell(l10n.runningBalanceLabel,
          width: _kBalW, align: TextAlign.right, rule: true),
    ]);
  }
}

class _StatementTile extends StatelessWidget {
  const _StatementTile({
    required this.row,
    required this.onReverse,
    required this.staffNames,
    required this.canReverse,
  });
  final StatementRow row;
  final VoidCallback onReverse;
  final Map<String, String> staffNames;
  final bool canReverse;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final e = row.entry;
    final isCharge = e.amountPaise > 0; // increases what the farmer owes
    final bal = row.runningBalancePaise;
    final balColor = bal > 0
        ? khata.owed
        : (bal < 0 ? khata.received : theme.colorScheme.onSurfaceVariant);

    // A mistaken charge is corrected by a reversing entry, never an edit — so
    // charges carry an undo; credits carry a quiet inflow marker. A role
    // without `ledger.reverse` gets the marker without the undo.
    final marker = SizedBox(
      width: _kMarkW,
      child: isCharge && canReverse
          ? IconButton(
              tooltip: l10n.reverseEntry,
              icon: const Icon(Icons.undo, size: 15),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              visualDensity: VisualDensity.compact,
              color: theme.colorScheme.onSurfaceVariant,
              onPressed: onReverse,
            )
          : (isCharge
              ? const SizedBox.shrink()
              : Icon(Icons.south_west, size: 14, color: khata.received)),
    );

    // Attribution. Absent for a row written before the shop had staff, and for
    // one written by somebody since removed — in both cases the honest thing is
    // to say nothing rather than invent a name.
    final by = staffNames[e.staffId];

    return KGridRow(
      minHeight: 46,
      children: [
        marker,
        kCell(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_entryLabel(l10n, e), style: theme.textTheme.titleSmall),
              Text(
                [
                  e.entryDate,
                  if ((e.note ?? '').isNotEmpty) e.note!,
                  if (by != null) l10n.recordedBy(by),
                ].join('  ·  '),
                key: Key('statement-line-${e.id}'),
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
        // Running balance — the unmissable column, set off by a column rule.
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

/// Flat, hairline-topped action bar for recording a payment — matches the
/// spreadsheet register (no floating card, no elevation).
class _RecordPaymentBar extends StatelessWidget {
  const _RecordPaymentBar({required this.customer, required this.l10n});
  final Customer customer;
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
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: const Key('open-record-payment'),
          icon: const Icon(Icons.payments_outlined, size: 18),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => RecordPaymentScreen(customer: customer))),
          label: Text(l10n.recordPayment),
        ),
      ),
    );
  }
}

String _entryLabel(AppLocalizations l10n, LedgerEntry e) {
  switch (e.type) {
    case LedgerEntryType.opening:
      return l10n.ledgerOpening;
    case LedgerEntryType.credit:
      return l10n.ledgerPayment;
    case LedgerEntryType.adjustment:
      return e.sourceId != null ? l10n.ledgerReversal : l10n.ledgerAdjustment;
    default: // debit
      return e.sourceType == LedgerSource.sale
          ? l10n.ledgerCreditSale
          : l10n.ledgerAdjustment;
  }
}
