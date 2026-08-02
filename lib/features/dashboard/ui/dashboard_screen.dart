import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/config/config_keys.dart';
import '../../../core/money/money.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/amount_text.dart';
import '../../../ui/widgets/status_pill.dart';
import '../../backup/data/backup_service.dart';
import '../../licences/data/licence_repository.dart';
import '../../licences/ui/licence_list_screen.dart';
import '../../reports/domain/reports.dart';

/// The first thing the shopkeeper sees. Every figure on it is derived on read
/// from the two append-only ledgers plus the sale/payment documents — nothing
/// here is a stored total (CLAUDE.md §4).
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.onOpenReport, this.refreshToken = 0});

  /// Lets "View all" jump to the matching report inside the shell.
  final void Function(ReportKind kind)? onOpenReport;

  /// Bumped by the shell each time the dashboard is opened, so the figures are
  /// re-read after billing or collecting in another section.
  final int refreshToken;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  DashboardSummary _summary = DashboardSummary.empty;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load();
    }
  }

  @override
  void didUpdateWidget(DashboardScreen old) {
    super.didUpdateWidget(old);
    if (widget.refreshToken != old.refreshToken) _load();
  }

  Future<void> _load() async {
    final scope = AppScope.of(context);
    final overdueAfter =
        await scope.config.getInt(ConfigKeys.overdueAfterDays) ?? 30;
    final summary =
        await scope.reports.dashboardSummary(overdueAfterDays: overdueAfter);
    if (mounted) setState(() => _summary = summary);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = _summary;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navDashboard),
        actions: [
          IconButton(
            key: const Key('dashboard-refresh'),
            tooltip: l10n.refresh,
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: ListView(
        padding: AppDimens.screenPad,
        children: [
          // Above today's takings on purpose: trading on a lapsed licence is an
          // offence, so it outranks every commercial number on the screen.
          if (s.licenceAlerts.isNotEmpty) ...[
            _LicenceAlertCard(alerts: s.licenceAlerts),
            const SizedBox(height: AppDimens.xl),
          ],
          _TodaySection(summary: s),
          const SizedBox(height: AppDimens.xl),
          _LowStockSection(rows: s.lowStock, onViewAll: widget.onOpenReport),
          const SizedBox(height: AppDimens.xl),
          _NearExpirySection(
              rows: s.nearExpiry, onViewAll: widget.onOpenReport),
          const SizedBox(height: AppDimens.xl),
          _BackupCard(onBackedUp: _load),
          const SizedBox(height: AppDimens.xl),
        ],
      ),
    );
  }
}

/// Which report a "View all" should open.
enum ReportKind { dayBook, outstanding, aging, nearExpiry, fcoRegister }

class _TodaySection extends StatelessWidget {
  const _TodaySection({required this.summary});
  final DashboardSummary summary;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final khata = KhataColors.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          title: l10n.todaysSales,
          trailing: Text(
            l10n.statBills(summary.billCount),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        // Wraps instead of a fixed row so four tiles survive a narrow window.
        Wrap(
          spacing: AppDimens.m,
          runSpacing: AppDimens.m,
          children: [
            _StatTile(
              label: l10n.statCashSales,
              amount: summary.cashSales,
              accent: khata.received,
            ),
            _StatTile(
              label: l10n.statCreditSales,
              amount: summary.creditSales,
              accent: khata.owed,
            ),
            _StatTile(
              label: l10n.statCollected,
              amount: summary.paymentsReceived,
              accent: khata.received,
            ),
            // Both sides of the business, side by side: what the shop is owed
            // and what it owes. A shopkeeper judging whether to buy stock on
            // credit needs to see them together.
            _StatTile(
              label: l10n.statOwedToMe,
              amount: summary.totalOutstanding,
              accent: khata.overdue,
              emphasise: true,
            ),
            _StatTile(
              label: l10n.statIOwe,
              amount: summary.totalPayable,
              accent: khata.owed,
              emphasise: true,
            ),
            // Recovery is the hard part of the business, so overdue gets the
            // loudest token the theme has, with the 90+ count spelled out.
            _StatTile(
              label: l10n.statOverdue,
              amount: summary.totalOverdue,
              accent: khata.overdue,
              emphasise: true,
              footnote: l10n.statPast90(summary.customersPast90),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.amount,
    required this.accent,
    this.emphasise = false,
    this.footnote,
  });

  final String label;
  final Money amount;
  final Color accent;
  final bool emphasise;

  /// Optional second line, e.g. how many customers are past 90 days.
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 210,
      padding: const EdgeInsets.all(AppDimens.m),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: AppDimens.cardRadius,
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // A short colour bar rather than a coloured number: the semantic
              // token reads at a glance without shouting on every tile.
              Container(width: 3, height: 12, color: accent),
              const SizedBox(width: AppDimens.s),
              Expanded(
                child: Text(label,
                    style: theme.textTheme.labelSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.s),
          AmountText(
            amount,
            align: TextAlign.left,
            style: emphasise
                ? theme.textTheme.headlineSmall
                : theme.textTheme.titleLarge,
          ),
          if (footnote != null)
            // Two lines: "Nobody past 90 days" already ellipsized inside a
            // 210px tile in BOTH languages, and the Hindi
            // "90 दिन से ऊपर कोई नहीं" is longer still. The count is the
            // point of the footnote — truncating it removes the information.
            Text(footnote!,
                style: theme.textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

class _LowStockSection extends StatelessWidget {
  const _LowStockSection({required this.rows, this.onViewAll});

  final List<LowStockRow> rows;
  final void Function(ReportKind)? onViewAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final khata = KhataColors.of(context);
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(title: l10n.sectionLowStock, count: rows.length),
        if (rows.isEmpty)
          Text(l10n.noLowStock, style: theme.textTheme.bodySmall)
        else
          for (final r in rows.take(5))
            _AlertRow(
              title: r.productName,
              subtitle: r.isOut
                  ? l10n.outOfStock
                  : l10n.reorderAt('${r.reorderLevel.format()} ${r.unit}'),
              trailing: '${r.stock.format()} ${r.unit}',
              pillLabel: l10n.lowStockBadge,
              foreground: khata.lowStock,
              background: khata.lowStockContainer,
            ),
        if (rows.length > 5 && onViewAll != null)
          TextButton(
            onPressed: () => onViewAll!(ReportKind.fcoRegister),
            child: Text(l10n.viewAll),
          ),
      ],
    );
  }
}

class _NearExpirySection extends StatelessWidget {
  const _NearExpirySection({required this.rows, this.onViewAll});

  final List<NearExpiryRow> rows;
  final void Function(ReportKind)? onViewAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final khata = KhataColors.of(context);
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(title: l10n.sectionNearExpiry, count: rows.length),
        if (rows.isEmpty)
          Text(l10n.noNearExpiry, style: theme.textTheme.bodySmall)
        else
          for (final r in rows.take(5))
            _AlertRow(
              title: r.productName,
              subtitle: '${l10n.batchLabel} ${r.batchNumber} · '
                  '${r.isExpired ? l10n.expiredDaysAgo(-r.daysToExpiry) : l10n.expiresInDays(r.daysToExpiry)}',
              trailing: '${r.stock.format()} ${r.unit}',
              pillLabel: l10n.nearExpiryBadge,
              // Expired is the loudest state the theme has; near-expiry is
              // the warning one. They must never be confused.
              foreground: r.isExpired ? khata.overdue : khata.nearExpiry,
              background: khata.nearExpiryContainer,
            ),
        if (rows.length > 5 && onViewAll != null)
          TextButton(
            onPressed: () => onViewAll!(ReportKind.nearExpiry),
            child: Text(l10n.viewAll),
          ),
      ],
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.pillLabel,
    required this.foreground,
    required this.background,
  });

  final String title;
  final String subtitle;
  final String trailing;
  final String pillLabel;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: AppDimens.rowMinHeight),
      decoration: BoxDecoration(
        border:
            Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(vertical: AppDimens.s),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: theme.textTheme.bodyMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                Text(subtitle,
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          const SizedBox(width: AppDimens.s),
          StatusPill(
              label: pillLabel, foreground: foreground, background: background),
          const SizedBox(width: AppDimens.m),
          SizedBox(
            width: 110,
            child: Text(trailing,
                textAlign: TextAlign.right, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}

/// Last-backup state + a manual run. Sits on the dashboard on purpose: a shop
/// running offline indefinitely (docs/DECISIONS.md §9) must be able to see that
/// its data is safe without going looking for it.
class _BackupCard extends StatefulWidget {
  const _BackupCard({this.onBackedUp});

  /// Lets the dashboard re-read itself once a backup has run.
  final VoidCallback? onBackedUp;

  @override
  State<_BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends State<_BackupCard> {
  String? _lastBackup;
  bool _busy = false;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final at = await AppScope.of(context).backup.lastBackupAt();
    if (mounted) setState(() => _lastBackup = at);
  }

  Future<void> _backupNow() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    final result = await AppScope.of(context).backup.backupNow();
    if (!mounted) return;
    setState(() => _busy = false);
    await _refresh();
    widget.onBackedUp?.call();

    messenger.showSnackBar(SnackBar(
      content: Text(switch (result.outcome) {
        BackupOutcome.ok => l10n.backupDone(result.dbPath ?? ''),
        BackupOutcome.noFolder => l10n.backupNoFolder,
        BackupOutcome.failed => l10n.backupFailed(result.detail ?? ''),
      }),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final last = _lastBackup;

    return Container(
      padding: const EdgeInsets.all(AppDimens.m),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: AppDimens.cardRadius,
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Icon(Icons.backup_outlined,
              size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: AppDimens.s),
          Expanded(
            child: Text(
              last == null
                  ? l10n.lastBackupNever
                  : l10n.lastBackupAt(_friendly(last)),
              style: theme.textTheme.bodySmall,
            ),
          ),
          FilledButton.tonal(
            key: const Key('dashboard-backup-now'),
            onPressed: _busy ? null : _backupNow,
            child: Text(_busy ? l10n.backupRunning : l10n.backupNow),
          ),
        ],
      ),
    );
  }

  /// `2026-07-31 14:25` in local time — an ISO-8601 UTC string is not something
  /// a shopkeeper should have to read.
  static String _friendly(String iso) {
    final t = DateTime.tryParse(iso)?.toLocal();
    if (t == null) return iso;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }
}

/// The loudest thing the dashboard can say. Deliberately a full-width card
/// above the takings, not a badge in a corner.
class _LicenceAlertCard extends StatelessWidget {
  const _LicenceAlertCard({required this.alerts});

  final List<LicenceStatus> alerts;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final anyExpired = alerts.any((a) => a.isExpired);
    final tone = licenceTone(khata, alerts.first.urgency);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppDimens.m),
      decoration: BoxDecoration(
        color: tone.bg,
        borderRadius: AppDimens.cardRadius,
        border: Border.all(color: tone.fg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(anyExpired ? Icons.gpp_bad : Icons.gpp_maybe,
                  size: 20, color: tone.fg),
              const SizedBox(width: AppDimens.s),
              Text(
                l10n.licenceAlertsTitle,
                style: theme.textTheme.titleSmall?.copyWith(color: tone.fg),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.s),
          for (final a in alerts)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '${licenceTypeLabel(l10n, a.licence.type)} · '
                '${a.licence.number} — ${licenceExpiryLabel(l10n, a)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: a.isExpired ? FontWeight.w600 : null,
                ),
              ),
            ),
          if (anyExpired) ...[
            const SizedBox(height: AppDimens.s),
            Text(l10n.licenceStopTrading,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: tone.fg, fontWeight: FontWeight.w600)),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('dashboard-open-licences'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const LicenceListScreen()),
              ),
              child: Text(l10n.openLicences),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.count, this.trailing});

  final String title;
  final int? count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppDimens.m),
      child: Row(
        children: [
          Text(title,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: theme.colorScheme.primary)),
          if (count != null && count! > 0) ...[
            const SizedBox(width: AppDimens.s),
            Text('$count', style: theme.textTheme.labelSmall),
          ],
          const Spacer(),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}
