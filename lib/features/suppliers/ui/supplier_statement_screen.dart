import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../data/local/database.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/grid.dart';
import '../data/supplier_ledger_repository.dart';
import '../domain/supplier_ledger.dart';
import 'record_supplier_payment_screen.dart';
import 'supplier_form_screen.dart';

/// A distributor's payables statement: every entry oldest-first with its
/// running balance, reading down the page like a paper bahi-khata and ending at
/// what the shop currently owes. Corrections are new rows, never edits.
class SupplierStatementScreen extends StatelessWidget {
  const SupplierStatementScreen({super.key, required this.supplier});

  final Supplier supplier;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(supplier.name),
        actions: [
          IconButton(
            tooltip: l10n.editSupplierTitle,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SupplierFormScreen(existing: supplier),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('supplier-record-payment'),
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => RecordSupplierPaymentScreen(supplier: supplier),
          ),
        ),
        icon: const Icon(Icons.payments_outlined),
        label: Text(l10n.payToSupplier),
      ),
      body: Column(
        children: [
          _PayableHeader(supplier: supplier),
          KGridHeader(cells: [
            KHeaderCell(l10n.colDate, width: 104),
            KHeaderCell(l10n.colType),
            KHeaderCell(l10n.colTotal, width: 130, align: TextAlign.right),
            KHeaderCell(l10n.runningBalanceLabel,
                width: 140, align: TextAlign.right, rule: true),
          ]),
          Expanded(
            child: StreamBuilder<List<SupplierStatementRow>>(
              stream: scope.supplierLedger.watchStatement(supplier.id),
              builder: (context, snap) {
                final rows = snap.data ?? const <SupplierStatementRow>[];
                if (rows.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppDimens.xl),
                      child: Text(l10n.supplierStatementEmpty,
                          style: theme.textTheme.bodySmall),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final r = rows[i];
                    final increases = r.entry.amountPaise > 0;
                    return KGridRow(children: [
                      kCell(Text(r.entry.entryDate), width: 104),
                      kCell(Text(_label(l10n, r.entry.type),
                          overflow: TextOverflow.ellipsis)),
                      kCell(
                        AmountText(
                          Money(r.entry.amountPaise),
                          showSign: true,
                          tone:
                              increases ? AmountTone.owed : AmountTone.received,
                        ),
                        width: 130,
                        align: Alignment.centerRight,
                      ),
                      kCell(
                        AmountText(
                          Money(r.runningBalancePaise),
                          style: theme.textTheme.titleSmall,
                        ),
                        width: 140,
                        align: Alignment.centerRight,
                        rule: true,
                        ruleColor: khata.owed,
                      ),
                    ]);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static String _label(AppLocalizations l10n, String type) => switch (type) {
        SupplierLedgerType.purchase => l10n.supplierLedgerPurchase,
        SupplierLedgerType.payment => l10n.supplierLedgerPayment,
        SupplierLedgerType.opening => l10n.supplierLedgerOpening,
        _ => l10n.supplierLedgerAdjustment,
      };
}

class _PayableHeader extends StatelessWidget {
  const _PayableHeader({required this.supplier});

  final Supplier supplier;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);

    return Container(
      width: double.infinity,
      padding: AppDimens.screenPad,
      color: theme.colorScheme.surfaceContainerLow,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.totalPayable, style: theme.textTheme.labelSmall),
                if ((supplier.phone ?? '').isNotEmpty)
                  Text(supplier.phone!, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          StreamBuilder<int>(
            stream: scope.db.watchSupplierPayablePaise(supplier.id),
            builder: (context, snap) => AmountText(
              Money(snap.data ?? 0),
              style: theme.textTheme.headlineSmall?.copyWith(
                color: (snap.data ?? 0) > 0 ? khata.owed : khata.received,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
