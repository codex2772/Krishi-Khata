import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/money.dart';
import '../../../data/local/database.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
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
          const Divider(height: 1),
          _LedgerColumnHeader(l10n: l10n),
          const Divider(height: 1),
          Expanded(
            child: StreamBuilder<List<StatementRow>>(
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
                return ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, indent: AppDimens.m),
                  itemBuilder: (context, i) => _StatementTile(
                    row: rows[i],
                    onReverse: () => _confirmReverse(context, rows[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.all(12),
        child: FilledButton.icon(
          key: const Key('open-record-payment'),
          icon: const Icon(Icons.payments_outlined),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => RecordPaymentScreen(customer: customer))),
          label: Text(l10n.recordPayment),
        ),
      ),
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
        .replaceAll('{name}', customer.name)
        .replaceAll('{amount}', Money(outstanding).format());
    final uri = WhatsAppShare.uri(phone: customer.phone, message: message);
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
              // Honest about the deep-link: it pre-fills the text; nothing is
              // sent automatically and no document is attached.
              Text(l10n.reminderNote,
                  style: Theme.of(ctx).textTheme.bodySmall),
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
            : (owed < 0 ? khata.receivedContainer : theme.colorScheme.surfaceContainer);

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

/// The bahi-khata column titles — Particulars · Amount · Balance — so the
/// running ledger reads like the page a shopkeeper turns around to a farmer.
class _LedgerColumnHeader extends StatelessWidget {
  const _LedgerColumnHeader({required this.l10n});
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall;
    return Container(
      color: theme.colorScheme.surfaceContainer,
      padding: const EdgeInsets.fromLTRB(
          40, AppDimens.xs, AppDimens.m, AppDimens.xs),
      child: Row(
        children: [
          Expanded(child: Text(l10n.itemHeader, style: style)),
          SizedBox(
              width: 92,
              child: Text(l10n.amountHeader,
                  style: style, textAlign: TextAlign.right)),
          const SizedBox(width: AppDimens.m),
          SizedBox(
              width: 104,
              child: Text(l10n.runningBalanceLabel,
                  style: style, textAlign: TextAlign.right)),
        ],
      ),
    );
  }
}

class _StatementTile extends StatelessWidget {
  const _StatementTile({required this.row, required this.onReverse});
  final StatementRow row;
  final VoidCallback onReverse;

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

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppDimens.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Leading 40px: a mistaken charge is corrected by a reversing entry,
          // never an edit — so charges carry an undo; credits carry a marker.
          SizedBox(
            width: 40,
            child: isCharge
                ? IconButton(
                    tooltip: l10n.reverseEntry,
                    icon: const Icon(Icons.undo, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: onReverse,
                  )
                : Icon(Icons.south_west, size: 16, color: khata.received),
          ),
          // Particulars.
          Expanded(
            child: Column(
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
          // Signed movement (owed = +, received = −).
          SizedBox(
            width: 92,
            child: AmountText(
              Money(e.amountPaise),
              tone: isCharge ? AmountTone.owed : AmountTone.received,
              showSign: true,
              style: theme.textTheme.titleSmall,
            ),
          ),
          const SizedBox(width: AppDimens.m),
          // Running balance — the unmissable column.
          SizedBox(
            width: 104,
            child: AmountText(
              Money(bal),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700, color: balColor),
            ),
          ),
        ],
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
