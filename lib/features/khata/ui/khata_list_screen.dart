import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../data/khata_repository.dart';
import 'customer_form_screen.dart';
import 'customer_statement_screen.dart';
import 'opening_balance_screen.dart';

/// Khata home: customers sorted by outstanding (highest udhaar first) with fast
/// search, and the shop's total udhaar up top. Outstanding is DERIVED from the
/// ledger, never stored (CLAUDE.md §4-5).
class KhataListScreen extends StatefulWidget {
  const KhataListScreen({super.key});

  @override
  State<KhataListScreen> createState() => _KhataListScreenState();
}

class _KhataListScreenState extends State<KhataListScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) _searchFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navKhata),
        actions: [
          IconButton(
            tooltip: l10n.openingBalanceAction,
            icon: const Icon(Icons.playlist_add),
            onPressed: () => _push(const OpeningBalanceScreen()),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _push(const CustomerFormScreen()),
        icon: const Icon(Icons.person_add_alt),
        label: Text(l10n.quickAddCustomer),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              controller: _search,
              focusNode: _searchFocus,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: l10n.searchCustomerHint,
                border: const OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          _TotalUdhaarBanner(storeId: scope.storeId),
          Expanded(
            child: StreamBuilder<List<CustomerOutstanding>>(
              stream: scope.khata.watchByOutstanding(query: _query),
              builder: (context, snap) {
                final rows = snap.data ?? const <CustomerOutstanding>[];
                if (snap.connectionState == ConnectionState.waiting &&
                    !snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (rows.isEmpty) {
                  return Center(child: Text(l10n.noCustomers));
                }
                return ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) => _CustomerTile(
                    row: rows[i],
                    onTap: () => _push(
                        CustomerStatementScreen(customer: rows[i].customer)),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TotalUdhaarBanner extends StatelessWidget {
  const _TotalUdhaarBanner({required this.storeId});
  final String storeId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    return StreamBuilder<int>(
      stream: scope.db.watchTotalOutstandingPaise(storeId),
      builder: (context, snap) {
        final total = snap.data ?? 0;
        // The shop's whole outstanding, up top, in the owed colour — the first
        // number a shopkeeper looks for.
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(
              AppDimens.m, AppDimens.xs, AppDimens.m, AppDimens.s),
          decoration: BoxDecoration(
            color: khata.owedContainer,
            borderRadius: AppDimens.cardRadius,
            border: Border.all(color: khata.owed.withValues(alpha: 0.25)),
          ),
          child: Row(
            children: [
              Container(
                width: 4,
                height: 46,
                decoration: BoxDecoration(
                  color: khata.owed,
                  borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(AppDimens.radiusM)),
                ),
              ),
              const SizedBox(width: AppDimens.m),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppDimens.s),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.totalUdhaar.toUpperCase(),
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: khata.onOwedContainer)),
                      AmountText(
                        Money(total),
                        key: const Key('total-udhaar'),
                        align: TextAlign.left,
                        style: theme.textTheme.headlineMedium
                            ?.copyWith(color: khata.owed),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: AppDimens.m),
                child: Icon(Icons.account_balance_wallet_outlined,
                    color: khata.owed.withValues(alpha: 0.55), size: 26),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CustomerTile extends StatelessWidget {
  const _CustomerTile({required this.row, required this.onTap});
  final CustomerOutstanding row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final c = row.customer;
    final subtitle = [
      if ((c.village ?? '').isNotEmpty) c.village!,
      if ((c.phone ?? '').isNotEmpty) c.phone!,
    ].join('  ·  ');
    final initial =
        c.name.trim().isEmpty ? '?' : c.name.trim()[0].toUpperCase();

    return ListTile(
      leading: CircleAvatar(
        radius: 16,
        backgroundColor:
            row.owes ? khata.owedContainer : theme.colorScheme.surfaceContainer,
        child: Text(
          initial,
          style: theme.textTheme.titleSmall?.copyWith(
            color: row.owes
                ? khata.onOwedContainer
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: subtitle.isEmpty ? null : Text(subtitle),
      onTap: onTap,
      trailing: row.owes
          ? AmountText(
              Money(row.outstandingPaise),
              tone: AmountTone.owed,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_outline,
                    size: 15, color: khata.received),
                const SizedBox(width: 4),
                Text(l10n.settledLabel,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: khata.received)),
              ],
            ),
    );
  }
}
