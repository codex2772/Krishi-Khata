import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/grid.dart';
import '../data/supplier_repository.dart';
import 'supplier_form_screen.dart';
import 'supplier_statement_screen.dart';

/// Payables list: every distributor with what the shop owes them, biggest
/// first. The receivables mirror of the khata list.
class SupplierListScreen extends StatefulWidget {
  const SupplierListScreen({super.key});

  @override
  State<SupplierListScreen> createState() => _SupplierListScreenState();
}

class _SupplierListScreenState extends State<SupplierListScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _push(Widget screen) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.suppliersTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _push(const SupplierFormScreen()),
        icon: const Icon(Icons.add),
        label: Text(l10n.addSupplier),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppDimens.m, AppDimens.m, AppDimens.m, AppDimens.s),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText: l10n.searchSupplierHint,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<SupplierPayable>>(
              stream: scope.suppliers.watchByPayable(query: _query),
              builder: (context, snap) {
                final rows = snap.data ?? const <SupplierPayable>[];
                if (snap.connectionState == ConnectionState.waiting &&
                    !snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (rows.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppDimens.xl),
                      child: Text(l10n.noSuppliers,
                          style: theme.textTheme.bodyMedium),
                    ),
                  );
                }
                final total = rows.fold<int>(0, (a, r) => a + r.payablePaise);
                return Column(
                  children: [
                    KGridHeader(cells: [
                      KHeaderCell(l10n.fieldSupplierName),
                      KHeaderCell(l10n.phoneLabel, width: 140),
                      KHeaderCell(l10n.supplierPayableLabel,
                          width: 150, align: TextAlign.right, rule: true),
                    ]),
                    Expanded(
                      child: ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, i) => _SupplierRow(
                          row: rows[i],
                          onTap: () => _push(SupplierStatementScreen(
                              supplier: rows[i].supplier)),
                        ),
                      ),
                    ),
                    _TotalBar(label: l10n.totalPayable, amount: Money(total)),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SupplierRow extends StatelessWidget {
  const _SupplierRow({required this.row, required this.onTap});

  final SupplierPayable row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = row.supplier;

    return InkWell(
      onTap: onTap,
      child: KGridRow(children: [
        kCell(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.name,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              if ((s.gstin ?? '').isNotEmpty)
                Text(s.gstin!,
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        kCell(Text(s.phone ?? ''), width: 140),
        kCell(
          AmountText(
            Money(row.payablePaise),
            // "Owed" here means owed BY the shop — same visual weight as udhaar,
            // because it is the same kind of obligation pointing the other way.
            tone: row.owed ? AmountTone.owed : AmountTone.received,
            style: theme.textTheme.titleMedium,
          ),
          width: 150,
          align: Alignment.centerRight,
          rule: true,
        ),
      ]),
    );
  }
}

class _TotalBar extends StatelessWidget {
  const _TotalBar({required this.label, required this.amount});

  final String label;
  final Money amount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.m, vertical: AppDimens.s),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: theme.colorScheme.outline)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(label, style: theme.textTheme.labelSmall),
          const SizedBox(width: AppDimens.s),
          AmountText(
            amount,
            style: theme.textTheme.titleMedium?.copyWith(color: khata.owed),
          ),
        ],
      ),
    );
  }
}
