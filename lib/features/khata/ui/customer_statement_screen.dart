import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/money.dart';
import '../../../data/local/database.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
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
                  separatorBuilder: (_, __) => const Divider(height: 1),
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
    final subtitle = [
      if ((customer.village ?? '').isNotEmpty) customer.village!,
      if ((customer.phone ?? '').isNotEmpty) customer.phone!,
    ].join(' · ');

    return StreamBuilder<int>(
      stream: scope.db.watchCustomerOutstandingPaise(customer.id),
      builder: (context, snap) {
        final owed = snap.data ?? 0;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.outstanding, style: theme.textTheme.labelMedium),
              const SizedBox(height: 2),
              Text(
                Money(owed).format(),
                key: const Key('statement-outstanding'),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: owed > 0
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurface,
                ),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(subtitle, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        );
      },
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
    final e = row.entry;
    final isCharge = e.amountPaise > 0; // increases what the farmer owes
    final amountColor =
        isCharge ? theme.colorScheme.error : Colors.green.shade700;
    final signed =
        '${isCharge ? '+' : ''}${Money(e.amountPaise).format()}';

    return ListTile(
      title: Text(_entryLabel(l10n, e)),
      subtitle: Text(
        [e.entryDate, if ((e.note ?? '').isNotEmpty) e.note!].join('  ·  '),
        style: theme.textTheme.bodySmall,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(signed,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: amountColor, fontWeight: FontWeight.w600)),
          Text('${l10n.runningBalanceLabel}: ${Money(row.runningBalancePaise).format()}',
              style: theme.textTheme.bodySmall),
        ],
      ),
      // A mistaken charge is corrected by a reversing entry, not an edit.
      leading: isCharge
          ? IconButton(
              tooltip: l10n.reverseEntry,
              icon: const Icon(Icons.undo),
              onPressed: onReverse,
            )
          : const SizedBox(width: 40),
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
