import 'package:flutter/material.dart';

import '../../../app_scope.dart';
import '../../../core/auth/session_controller.dart';
import '../../../core/money/quantity.dart';
import '../../../features/billing/ui/billing_screen.dart';
import '../../../features/billing/ui/subsidized_capture_screen.dart';
import '../../../features/khata/ui/khata_list_screen.dart';
import '../../../features/settings/ui/settings_screen.dart';
import '../../../l10n/app_localizations.dart';
import '../../../ui/theme/app_dimens.dart';
import '../../../ui/theme/app_typography.dart';
import '../../../ui/theme/khata_colors.dart';
import '../../../ui/widgets/grid.dart';
import '../../../ui/widgets/status_pill.dart';
import '../domain/inventory.dart';
import '../data/stock_service.dart';
import 'opening_stock_screen.dart';
import 'product_form_screen.dart';
import 'stock_in_screen.dart';

/// Inventory list: keyboard-driven search + barcode-wedge input, each product
/// shown with its DERIVED stock (never a stored balance).
class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key, this.session});

  /// Passed through to Settings so it can show sync status / sign out. Null in
  /// tests and in local-only builds.
  final SessionController? session;

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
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
    if (mounted) _searchFocus.requestFocus(); // keep the counter keyboard-ready
  }

  /// Barcode-wedge: a scanner types the code + Enter into the focused field. If
  /// it matches a product exactly, open it; otherwise the term just filters.
  Future<void> _onSubmitted(String value) async {
    final code = value.trim();
    if (code.isEmpty) return;
    final product = await AppScope.of(context).products.getByBarcode(code);
    if (product != null && mounted) {
      await _push(ProductFormScreen(existing: product));
      _search.clear();
      setState(() => _query = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scope = AppScope.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.inventoryTitle),
        actions: [
          IconButton(
            tooltip: l10n.navKhata,
            icon: const Icon(Icons.account_balance_wallet_outlined),
            onPressed: () => _push(const KhataListScreen()),
          ),
          IconButton(
            tooltip: l10n.newBillAction,
            icon: const Icon(Icons.receipt_long),
            onPressed: () => _push(const BillingScreen()),
          ),
          IconButton(
            tooltip: l10n.posSaleAction,
            icon: const Icon(Icons.point_of_sale),
            onPressed: () => _push(const SubsidizedCaptureScreen()),
          ),
          IconButton(
            tooltip: l10n.stockInAction,
            icon: const Icon(Icons.add_box_outlined),
            onPressed: () => _push(const StockInScreen()),
          ),
          IconButton(
            tooltip: l10n.openingStockAction,
            icon: const Icon(Icons.playlist_add),
            onPressed: () => _push(const OpeningStockScreen()),
          ),
          IconButton(
            tooltip: l10n.navSettings,
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => _push(SettingsScreen(session: widget.session)),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _push(const ProductFormScreen()),
        icon: const Icon(Icons.add),
        label: Text(l10n.addProduct),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppDimens.m, AppDimens.m, AppDimens.m, AppDimens.s),
            child: TextField(
              controller: _search,
              focusNode: _searchFocus,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText: l10n.searchOrScanHint,
              ),
              onChanged: (v) => setState(() => _query = v),
              onSubmitted: _onSubmitted,
            ),
          ),
          Expanded(
            child: StreamBuilder<List<InventoryRow>>(
              stream: scope.stock.watchInventory(query: _query),
              builder: (context, snap) {
                final rows = snap.data ?? const <InventoryRow>[];
                if (snap.connectionState == ConnectionState.waiting &&
                    !snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (rows.isEmpty) {
                  return Center(child: Text(l10n.noProducts));
                }
                return Column(
                  children: [
                    KGridHeader(cells: [
                      const KHeaderCell('', width: 40),
                      KHeaderCell(l10n.itemHeader),
                      KHeaderCell(l10n.stockLabel,
                          width: 128, align: TextAlign.right),
                    ]),
                    Expanded(
                      child: ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, i) =>
                            _InventoryTile(row: rows[i], onEdit: _push),
                      ),
                    ),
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

class _InventoryTile extends StatelessWidget {
  const _InventoryTile({required this.row, required this.onEdit});

  final InventoryRow row;
  final Future<void> Function(Widget) onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final khata = KhataColors.of(context);
    final p = row.product;
    // Kept as ONE string so the derived-stock column reads as a unit; tabular
    // figures keep the digits aligned down the column.
    final stockText = '${Quantity(row.stockMilli).format()} ${p.unit}';

    return InkWell(
      onTap: () => onEdit(ProductFormScreen(existing: p)),
      child: KGridRow(children: [
        // Category marker.
        SizedBox(
          width: 40,
          child: Center(
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainer,
                borderRadius: AppDimens.pillRadius,
              ),
              child: Icon(_categoryIcon(p.category),
                  size: 17, color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ),
        kCell(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.name,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              if (p.nameHi != null)
                Text(p.nameHi!,
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        kCell(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(stockText,
                  key: const Key('stock-value'),
                  style: AppTypography.numeric(theme.textTheme.titleMedium)
                      .copyWith(
                    fontWeight: FontWeight.w600,
                    color: row.isLowStock
                        ? khata.lowStock
                        : theme.colorScheme.onSurface,
                  )),
              if (row.isLowStock) ...[
                const SizedBox(height: 2),
                StatusPill(
                  label: l10n.lowStockBadge,
                  icon: Icons.trending_down,
                  foreground: khata.lowStock,
                  background: khata.lowStockContainer,
                ),
              ],
            ],
          ),
          width: 128,
          align: Alignment.centerRight,
        ),
      ]),
    );
  }
}

IconData _categoryIcon(String category) {
  switch (category) {
    case ProductCategory.fertilizer:
      return Icons.grass;
    case ProductCategory.pesticide:
      return Icons.pest_control_outlined;
    case ProductCategory.seed:
      return Icons.spa_outlined;
    case ProductCategory.micronutrient:
      return Icons.science_outlined;
    default:
      return Icons.inventory_2_outlined;
  }
}
