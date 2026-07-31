import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../core/money/quantity.dart';
import '../../../core/platform/link_launcher.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/widgets/amount_text.dart';
import '../output/bill_of_supply.dart';
import '../output/escpos.dart';
import '../output/printing/print_receipt.dart';
import '../output/whatsapp_share.dart';

/// Build the printed/shared bill labels from ARB, so no bill string is hardcoded
/// (CLAUDE.md §9). Passed into the pure ESC/POS + share renderers.
BillLabels billLabelsFromL10n(AppLocalizations l10n) => BillLabels(
      titleComposition: l10n.billOfSupplyTitle.toUpperCase(),
      titleRegular: l10n.taxInvoiceTitle.toUpperCase(),
      dealerDeclaration: l10n.compositionDeclaration,
      billNo: l10n.billNoLabel,
      date: l10n.dateLabel,
      customer: l10n.customerLabel,
      phone: l10n.phoneLabel,
      item: l10n.itemHeader,
      qty: l10n.qtyHeader,
      rate: l10n.rateHeader,
      amount: l10n.amountHeader,
      subtotal: l10n.subtotalLabel,
      roundOff: l10n.roundOffLabel,
      total: l10n.totalLabel,
      paid: l10n.paidLabel,
      balance: l10n.balanceKhataLabel,
      thankYou: l10n.thankYouLabel,
    );

/// Displays a finished Bill of Supply (composition) / Tax Invoice (regular) with
/// Print (ESC/POS thermal) and WhatsApp-share actions. For a composition bill it
/// shows NO GST/CGST/SGST and no per-item tax column — only qty × rate = amount.
class BillOfSupplyView extends StatelessWidget {
  const BillOfSupplyView({super.key, required this.doc});

  final BillOfSupply doc;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final labels = billLabelsFromL10n(l10n);
    final title =
        doc.isComposition ? l10n.billOfSupplyTitle : l10n.taxInvoiceTitle;

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            tooltip: l10n.printThermal,
            icon: const Icon(Icons.print_outlined),
            onPressed: () => _print(context, labels),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLowest,
              border: Border.symmetric(
                  vertical:
                      BorderSide(color: theme.colorScheme.outlineVariant)),
            ),
            child: ListView(
              padding: const EdgeInsets.all(AppDimens.xl),
              children: [
                Center(
                  child: Text(doc.storeName,
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center),
                ),
                if ((doc.storeAddress ?? '').isNotEmpty)
                  Center(
                      child:
                          Text(doc.storeAddress!, textAlign: TextAlign.center)),
                const SizedBox(height: 12),
                Center(
                  child: Text(
                    title.toUpperCase(),
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                if (doc.isComposition) ...[
                  const SizedBox(height: 4),
                  Center(
                    child: Text(
                      l10n.compositionDeclaration,
                      style: theme.textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
                const Divider(height: 24),
                _kv(labels.billNo, doc.invoiceNo,
                    key: const Key('bos-invoice')),
                _kv(labels.date, doc.saleDate),
                if ((doc.customerName ?? '').isNotEmpty)
                  _kv(labels.customer, _customerLine(doc)),
                const Divider(height: 24),
                _LineHeader(labels: labels),
                const SizedBox(height: 4),
                for (final line in doc.lines) _LineRow(line: line),
                const Divider(height: 24),
                _total(context, labels.subtotal, doc.subtotalPaise),
                if (doc.roundOffPaise != 0)
                  _total(context, labels.roundOff, doc.roundOffPaise),
                _total(context, labels.total, doc.payablePaise,
                    emphasise: true),
                _total(context, labels.paid, doc.amountPaidPaise),
                if (doc.balancePaise > 0)
                  _total(context, labels.balance, doc.balancePaise,
                      key: const Key('bos-balance')),
                const SizedBox(height: 24),
                FilledButton.icon(
                  icon: const Icon(Icons.chat_outlined),
                  onPressed: () => _share(context, labels),
                  label: Text(l10n.shareWhatsApp),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _customerLine(BillOfSupply doc) {
    final village =
        (doc.customerVillage ?? '').isEmpty ? '' : ' (${doc.customerVillage})';
    return '${doc.customerName}$village';
  }

  /// Encode and send to the real printer. The result is reported as-is —
  /// success, "no printer", or the OS error. See
  /// features/billing/output/printing/windows_raw_printer.dart for the seam.
  Future<void> _print(BuildContext context, BillLabels labels) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final config = AppScope.of(context).config;

    final bytes = EscPos.encodeBillOfSupply(doc, labels);
    messenger.showSnackBar(SnackBar(content: Text(l10n.printing)));

    final result = await printReceipt(bytes, config: config);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
          SnackBar(content: Text(describePrintResult(result, l10n))));
  }

  Future<void> _share(BuildContext context, BillLabels labels) async {
    final l10n = AppLocalizations.of(context);
    final uri = WhatsAppShare.forBill(doc, labels);
    final message = renderReceiptText(doc, labels);

    // Honest about the deep-link limitation — WhatsApp opens with the text
    // pre-filled and the user taps send; no PDF is attached.
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text(l10n.whatsappShareNote)));

    if (await const LinkLauncher().open(uri)) return;

    // Launch failed (no WhatsApp / no handler): fall back to the copy path
    // rather than silently doing nothing.
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.shareWhatsApp),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.shareFailed, style: Theme.of(ctx).textTheme.bodySmall),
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

Widget _kv(String k, String v, {Key? key}) => Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 92, child: Text('$k:')),
          Expanded(child: Text(v)),
        ],
      ),
    );

Widget _total(BuildContext context, String label, int paise,
    {bool emphasise = false, Key? key}) {
  final style = emphasise
      ? Theme.of(context)
          .textTheme
          .titleMedium
          ?.copyWith(fontWeight: FontWeight.bold)
      : Theme.of(context).textTheme.bodyMedium;
  return Padding(
    key: key,
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: style),
        AmountText(Money(paise), style: style),
      ],
    ),
  );
}

class _LineHeader extends StatelessWidget {
  const _LineHeader({required this.labels});
  final BillLabels labels;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context)
        .textTheme
        .labelMedium
        ?.copyWith(fontWeight: FontWeight.bold);
    return Row(
      children: [
        Expanded(flex: 4, child: Text(labels.item, style: style)),
        Expanded(
            flex: 3,
            child: Text('${labels.qty} × ${labels.rate}', style: style)),
        Expanded(
          flex: 3,
          child: Text(labels.amount, style: style, textAlign: TextAlign.right),
        ),
      ],
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({required this.line});
  final BillLine line;

  @override
  Widget build(BuildContext context) {
    final qtyRate =
        '${Quantity(line.qtyMilli).format()} ${line.unit} × ${Money(line.unitPricePaise).format()}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 4, child: Text(line.name)),
          Expanded(
              flex: 3,
              child:
                  Text(qtyRate, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(flex: 3, child: AmountText(Money(line.amountPaise))),
        ],
      ),
    );
  }
}
