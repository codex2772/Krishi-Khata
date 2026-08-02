import 'package:flutter/material.dart';

import '../../core/auth/permissions.dart';
import '../../core/auth/session_controller.dart';
import '../../core/auth/staff_session.dart';
import '../../features/billing/ui/billing_screen.dart';
import '../../features/dashboard/ui/dashboard_screen.dart';
import '../../features/inventory/ui/inventory_screen.dart';
import '../../features/khata/ui/collections_screen.dart';
import '../../features/khata/ui/khata_list_screen.dart';
import '../../features/staff/ui/staff_picker.dart';
import '../../features/suppliers/ui/supplier_list_screen.dart';
import '../../features/reports/ui/reports_screen.dart';
import '../../features/settings/ui/settings_screen.dart';
import '../../l10n/app_localizations.dart';
import '../theme/app_dimens.dart';
import '../theme/khata_colors.dart';

/// The six sections from PLAN §4, in the order a shopkeeper's day runs.
enum ShellSection {
  dashboard,
  billing,
  khata,
  collections,
  suppliers,
  inventory,
  reports,
  settings
}

/// Which permission a section needs to appear at all. Null = always shown.
///
/// A section is hidden when the signed-in role cannot use ANY of the listed
/// permissions. This is the UI half of enforcement and it is honestly only that:
/// hiding Khata stops a biller misclicking, it does not stop a determined one.
/// What stops them is the `ledger_entries` policy and the `khata_by_store` sync
/// bucket (docs/DECISIONS.md §24).
///
/// Dashboard and Settings are deliberately ungated. The dashboard is where the
/// app lands and would otherwise leave a viewer staring at an empty window;
/// Settings holds the language toggle, which everyone needs and nobody can
/// abuse — the dangerous controls inside it carry their own checks.
const Map<ShellSection, List<String>> kSectionPermissions = {
  ShellSection.dashboard: [],
  ShellSection.billing: [Perm.saleRecord],
  ShellSection.khata: [Perm.khataView],
  ShellSection.collections: [Perm.khataView],
  ShellSection.suppliers: [Perm.stockIn, Perm.supplierPay],
  ShellSection.inventory: [Perm.stockIn, Perm.productManage],
  ShellSection.reports: [Perm.reportsView],
  ShellSection.settings: [],
};

/// True when [session] may see [section].
bool sectionVisible(StaffSession session, ShellSection section) {
  final required = kSectionPermissions[section] ?? const <String>[];
  if (required.isEmpty) return true;
  return required.any(session.can);
}

/// Desktop navigation shell: a permanent rail down the left, the section
/// filling the rest.
///
/// Replaces the five icon buttons that used to live in the Inventory app bar —
/// navigation hidden inside one feature's toolbar is not navigation. The rail
/// stays put while pushed routes (forms, bills) cover the window as before.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.session,
    this.staffSession,
    this.initialSection,
  });

  final SessionController? session;

  /// Who is at the counter. Null in tests and in single-user mode, where the
  /// rail shows every section and nothing is gated.
  final StaffSession? staffSession;

  final ShellSection? initialSection;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late ShellSection _section = widget.initialSection ?? ShellSection.dashboard;

  /// Which report Reports should open when reached via a dashboard "View all".
  ReportKind? _pendingReport;

  /// Bumped whenever the dashboard is opened, so its figures are re-read after
  /// a bill or a collection was recorded in another section.
  int _dashboardToken = 0;

  /// Same idea for collections: recompute the chase list when it is opened, so
  /// a payment taken a moment ago is reflected.
  int _collectionsToken = 0;

  /// Sections are built on first visit and then kept alive, so switching back
  /// to Billing does not lose a half-typed bill.
  final _built = <ShellSection, Widget>{};

  void _go(ShellSection section) {
    if (_section == section) return;
    setState(() {
      _section = section;
      if (section == ShellSection.dashboard) {
        _dashboardToken++;
        _built.remove(ShellSection.dashboard);
      }
      if (section == ShellSection.collections) {
        _collectionsToken++;
        _built.remove(ShellSection.collections);
      }
    });
  }

  void _openReport(ReportKind kind) {
    setState(() {
      _pendingReport = kind;
      _section = ShellSection.reports;
      // Force Reports to rebuild with the new initial report.
      _built.remove(ShellSection.reports);
    });
  }

  Widget _screen(ShellSection section) => _built.putIfAbsent(section, () {
        switch (section) {
          case ShellSection.dashboard:
            return DashboardScreen(
                onOpenReport: _openReport, refreshToken: _dashboardToken);
          case ShellSection.billing:
            return const BillingScreen();
          case ShellSection.khata:
            return const KhataListScreen();
          case ShellSection.collections:
            return CollectionsScreen(refreshToken: _collectionsToken);
          case ShellSection.suppliers:
            return const SupplierListScreen();
          case ShellSection.inventory:
            return const InventoryScreen();
          case ShellSection.reports:
            return ReportsScreen(initialReport: _pendingReport);
          case ShellSection.settings:
            return SettingsScreen(session: widget.session);
        }
      });

  static const _icons = {
    ShellSection.dashboard: (Icons.dashboard_outlined, Icons.dashboard),
    ShellSection.billing: (Icons.receipt_long_outlined, Icons.receipt_long),
    ShellSection.khata: (
      Icons.account_balance_wallet_outlined,
      Icons.account_balance_wallet
    ),
    ShellSection.collections: (Icons.campaign_outlined, Icons.campaign),
    ShellSection.suppliers: (
      Icons.local_shipping_outlined,
      Icons.local_shipping
    ),
    ShellSection.inventory: (Icons.inventory_2_outlined, Icons.inventory_2),
    ShellSection.reports: (Icons.assessment_outlined, Icons.assessment),
    ShellSection.settings: (Icons.settings_outlined, Icons.settings),
  };

  String _label(AppLocalizations l10n, ShellSection s) => switch (s) {
        ShellSection.dashboard => l10n.navDashboard,
        ShellSection.billing => l10n.navBilling,
        ShellSection.khata => l10n.navKhata,
        ShellSection.collections => l10n.navCollections,
        ShellSection.suppliers => l10n.navSuppliers,
        ShellSection.inventory => l10n.navInventory,
        ShellSection.reports => l10n.navReports,
        ShellSection.settings => l10n.navSettings,
      };

  @override
  Widget build(BuildContext context) {
    final staffSession = widget.staffSession;
    if (staffSession == null) return _build(context, null);
    // The rail re-gates itself when the person at the counter changes, without
    // a restart — that is the whole promise of fast switching.
    return AnimatedBuilder(
      animation: staffSession,
      builder: (context, _) => _build(context, staffSession),
    );
  }

  Widget _build(BuildContext context, StaffSession? staffSession) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);

    final visible = [
      for (final s in ShellSection.values)
        if (staffSession == null || sectionVisible(staffSession, s)) s,
    ];
    // A role change can take the current section away underneath us (a biller
    // demoted to viewer while Billing is open). Fall back rather than crash.
    final current = visible.contains(_section) ? _section : visible.first;

    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            key: const Key('app-shell-rail'),
            selectedIndex: visible.indexOf(current),
            onDestinationSelected: (i) => _go(visible[i]),
            labelType: NavigationRailLabelType.all,
            backgroundColor: khata.brandHeader,
            indicatorColor: theme.colorScheme.primaryContainer,
            selectedIconTheme: IconThemeData(color: theme.colorScheme.primary),
            unselectedIconTheme: IconThemeData(
                color: khata.onBrandHeader.withValues(alpha: 0.75)),
            selectedLabelTextStyle: theme.textTheme.labelSmall
                ?.copyWith(color: khata.onBrandHeader),
            unselectedLabelTextStyle: theme.textTheme.labelSmall
                ?.copyWith(color: khata.onBrandHeader.withValues(alpha: 0.75)),
            trailing: staffSession != null && staffSession.isConfigured
                ? _WhoIsAtTheCounter(session: staffSession)
                : null,
            destinations: [
              for (final s in visible)
                NavigationRailDestination(
                  icon: Icon(_icons[s]!.$1),
                  selectedIcon: Icon(_icons[s]!.$2),
                  label: Text(_label(l10n, s)),
                ),
            ],
          ),
          Expanded(
            child: IndexedStack(
              index: visible.indexOf(current),
              children: [
                for (final s in visible)
                  // Unvisited sections stay as empty placeholders until opened.
                  _built.containsKey(s) || s == current
                      ? _screen(s)
                      : const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The rail's footer: whose name is on the next bill, and one tap to change it.
///
/// Permanently visible rather than tucked into a menu, because the cost of
/// getting it wrong is a payment attributed to the wrong person — and the only
/// reliable way to prevent that is for the current name to be impossible to
/// miss.
///
/// Deliberately two short lines. It sits inside the rail's own scroll view, so
/// anything taller starts stealing room from the destinations on a 768-pixel
/// laptop — and a nav item you have to scroll to find is worse than a name you
/// have to read twice.
class _WhoIsAtTheCounter extends StatelessWidget {
  const _WhoIsAtTheCounter({required this.session});

  final StaffSession session;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final name = session.staffName;

    return Padding(
      padding: const EdgeInsets.only(top: AppDimens.s, bottom: AppDimens.s),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              name ?? '',
              key: const Key('shell-current-staff'),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: khata.onBrandHeader),
            ),
          ),
          TextButton(
            key: const Key('shell-switch-user'),
            onPressed: () => showSwitchUserDialog(context),
            style: TextButton.styleFrom(
              foregroundColor: khata.onBrandHeader,
              padding: const EdgeInsets.symmetric(horizontal: AppDimens.xs),
              minimumSize: const Size(0, 24),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: theme.textTheme.labelSmall,
            ),
            child: Text(l10n.switchUser,
                textAlign: TextAlign.center, maxLines: 1),
          ),
        ],
      ),
    );
  }
}
