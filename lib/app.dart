import 'package:flutter/material.dart';

import 'app_scope.dart';
import 'core/config/config_service.dart';
import 'data/local/database.dart';
import 'features/inventory/data/product_repository.dart';
import 'features/inventory/data/stock_service.dart';
import 'features/inventory/ui/inventory_screen.dart';
import 'l10n/app_localizations.dart';

/// Root app widget. Phase 1 (products + inventory slice): the local Drift DB is
/// the source of truth; PowerSync is optional and not required for this slice.
class KrishiKhataApp extends StatelessWidget {
  const KrishiKhataApp({
    super.key,
    required this.db,
    required this.storeId,
    required this.config,
    required this.products,
    required this.stock,
  });

  final AppDatabase db;
  final String storeId;
  final ConfigService config;
  final ProductRepository products;
  final StockService stock;

  @override
  Widget build(BuildContext context) {
    // AppScope sits ABOVE MaterialApp so every pushed route (stock-in, forms)
    // can read it, not just the home route.
    return AppScope(
      db: db,
      storeId: storeId,
      config: config,
      products: products,
      stock: stock,
      child: MaterialApp(
        onGenerateTitle: (ctx) => AppLocalizations.of(ctx).appTitle,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.green),
        home: const InventoryScreen(),
      ),
    );
  }
}
