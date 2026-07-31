import 'package:flutter/material.dart';

import '../../core/auth/session_controller.dart';
import '../../features/billing/ui/billing_screen.dart';
import '../../features/dashboard/ui/dashboard_screen.dart';
import '../../features/inventory/ui/inventory_screen.dart';
import '../../features/khata/ui/collections_screen.dart';
import '../../features/khata/ui/khata_list_screen.dart';
import '../../features/suppliers/ui/supplier_list_screen.dart';
import '../../features/reports/ui/reports_screen.dart';
import '../../features/settings/ui/settings_screen.dart';
import '../../l10n/app_localizations.dart';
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

/// Desktop navigation shell: a permanent rail down the left, the section
/// filling the rest.
///
/// Replaces the five icon buttons that used to live in the Inventory app bar —
/// navigation hidden inside one feature's toolbar is not navigation. The rail
/// stays put while pushed routes (forms, bills) cover the window as before.
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.session, this.initialSection});

  final SessionController? session;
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
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);

    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            key: const Key('app-shell-rail'),
            selectedIndex: _section.index,
            onDestinationSelected: (i) => _go(ShellSection.values[i]),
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
            destinations: [
              for (final s in ShellSection.values)
                NavigationRailDestination(
                  icon: Icon(_icons[s]!.$1),
                  selectedIcon: Icon(_icons[s]!.$2),
                  label: Text(_label(l10n, s)),
                ),
            ],
          ),
          Expanded(
            child: IndexedStack(
              index: _section.index,
              children: [
                for (final s in ShellSection.values)
                  // Unvisited sections stay as empty placeholders until opened.
                  _built.containsKey(s) || s == _section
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
