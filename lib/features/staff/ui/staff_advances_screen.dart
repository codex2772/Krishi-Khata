import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/money/money.dart';
import '../../../data/local/queries/balances.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../data/staff_advance_repository.dart';
import 'staff_advance_statement_screen.dart';

/// Who is carrying an advance, and how much.
///
/// Every active employee appears, including those at zero — the shopkeeper opens
/// this screen to GIVE an advance at least as often as to check one, and a list
/// that hides the person you are about to pay is the wrong list.
class StaffAdvancesScreen extends StatelessWidget {
  const StaffAdvancesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.advancesTitle)),
      body: Column(
        children: [
          _TotalBar(),
          Expanded(
            child: StreamBuilder<List<StaffAdvanceBalance>>(
              stream: scope.staffAdvances.watchBalances(),
              builder: (context, snap) {
                final rows = snap.data ?? const <StaffAdvanceBalance>[];
                if (snap.connectionState == ConnectionState.waiting &&
                    !snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (rows.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(AppDimens.xl),
                    child: Text(l10n.advancesNoStaff,
                        key: const Key('advances-empty'),
                        textAlign: TextAlign.center),
                  );
                }
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) => _AdvanceTile(row: rows[i]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Total advances outstanding — derived by SUM over the ledger, never stored.
class _TotalBar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);

    return StreamBuilder<int>(
      stream: scope.db.watchTotalStaffAdvancePaise(scope.storeId),
      builder: (context, snap) {
        final total = snap.data ?? 0;
        return Container(
          width: double.infinity,
          color: total > 0
              ? khata.owedContainer
              : theme.colorScheme.surfaceContainer,
          padding: const EdgeInsets.fromLTRB(
              AppDimens.l, AppDimens.m, AppDimens.l, AppDimens.m),
          child: Row(
            children: [
              Expanded(
                child: Text(l10n.advancesTotal.toUpperCase(),
                    style: theme.textTheme.labelSmall),
              ),
              AmountText(
                Money(total),
                key: const Key('advances-total'),
                tone: total > 0 ? AmountTone.owed : AmountTone.neutral,
                style: theme.textTheme.headlineSmall,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _AdvanceTile extends StatelessWidget {
  const _AdvanceTile({required this.row});

  final StaffAdvanceBalance row;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final owed = row.balancePaise;

    return ListTile(
      key: Key('advance-row-${row.staff.id}'),
      title: Text(row.staff.name),
      subtitle: Text(owed == 0 ? l10n.advancesNoneOutstanding : row.staff.role),
      trailing: AmountText(
        Money(owed.abs()),
        // owed > 0: the employee holds an advance. owed < 0: they have overpaid
        // and the shop owes them — rare, but representable, so it is shown.
        tone: owed > 0
            ? AmountTone.owed
            : (owed < 0 ? AmountTone.received : AmountTone.neutral),
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: owed > 0
              ? khata.owed
              : (owed < 0 ? khata.received : theme.colorScheme.onSurfaceVariant),
        ),
      ),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => StaffAdvanceStatementScreen(staff: row.staff))),
    );
  }
}
