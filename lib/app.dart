import 'package:flutter/material.dart';

import 'app_scope.dart';
import 'core/config/config_service.dart';
import 'data/local/database.dart';
import 'features/billing/data/batch_repository.dart';
import 'features/billing/data/billing_service.dart';
import 'features/billing/data/customer_repository.dart';
import 'features/inventory/data/product_repository.dart';
import 'features/inventory/data/stock_service.dart';
import 'features/inventory/ui/inventory_screen.dart';
import 'features/khata/data/khata_repository.dart';
import 'features/khata/data/ledger_repository.dart';
import 'features/khata/data/payment_service.dart';
import 'l10n/app_localizations.dart';
import 'ui/theme/app_theme.dart';

/// Root app widget. Phase 1 (products + inventory + billing slices): the local
/// Drift DB is the source of truth; PowerSync is optional and not required.
class KrishiKhataApp extends StatelessWidget {
  const KrishiKhataApp({
    super.key,
    required this.db,
    required this.storeId,
    required this.config,
    required this.products,
    required this.stock,
    required this.billing,
    required this.customers,
    required this.batches,
    required this.khata,
    required this.ledger,
    required this.payments,
  });

  final AppDatabase db;
  final String storeId;
  final ConfigService config;
  final ProductRepository products;
  final StockService stock;
  final BillingService billing;
  final CustomerRepository customers;
  final BatchRepository batches;
  final KhataRepository khata;
  final LedgerRepository ledger;
  final PaymentService payments;

  @override
  Widget build(BuildContext context) {
    // AppScope sits ABOVE MaterialApp so every pushed route (billing, stock-in,
    // forms) can read it, not just the home route.
    return AppScope(
      db: db,
      storeId: storeId,
      config: config,
      products: products,
      stock: stock,
      billing: billing,
      customers: customers,
      batches: batches,
      khata: khata,
      ledger: ledger,
      payments: payments,
      child: MaterialApp(
        onGenerateTitle: (ctx) => AppLocalizations.of(ctx).appTitle,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        // The pilot is a daylight counter tool; ship the tuned light theme by
        // default (dark is available for later opt-in).
        themeMode: ThemeMode.light,
        home: const InventoryScreen(),
      ),
    );
  }
}
