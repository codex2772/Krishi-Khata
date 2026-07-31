import 'package:flutter/material.dart';
import 'package:krishi_khata/app_scope.dart';
import 'package:krishi_khata/bootstrap.dart';
import 'package:krishi_khata/core/config/config_keys.dart';
import 'package:krishi_khata/core/config/config_service.dart';
import 'package:krishi_khata/core/config/locale_controller.dart';
import 'package:krishi_khata/data/local/database.dart';
import 'package:krishi_khata/data/local/local_database.dart';
import 'package:krishi_khata/features/billing/data/batch_repository.dart';
import 'package:krishi_khata/features/billing/data/billing_service.dart';
import 'package:krishi_khata/features/billing/data/customer_repository.dart';
import 'package:krishi_khata/features/inventory/data/product_repository.dart';
import 'package:krishi_khata/features/inventory/data/stock_service.dart';
import 'package:krishi_khata/features/khata/data/khata_repository.dart';
import 'package:krishi_khata/features/khata/data/collections_repository.dart';
import 'package:krishi_khata/features/licences/data/licence_repository.dart';
import 'package:krishi_khata/features/khata/data/ledger_repository.dart';
import 'package:krishi_khata/features/backup/data/backup_service.dart';
import 'package:krishi_khata/features/backup/data/restore_service.dart';
import 'package:krishi_khata/features/khata/data/payment_service.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_ledger_repository.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_payment_service.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_repository.dart';
import 'package:krishi_khata/features/reports/data/report_exporter.dart';
import 'package:krishi_khata/features/reports/data/reports_repository.dart';
import 'package:krishi_khata/core/platform/export_folder.dart';
import 'package:krishi_khata/l10n/app_localizations.dart';

/// A fully-wired store over an in-memory Drift DB (no PowerSync), for service and
/// widget tests. Defaults to the pilot's **composition** scheme (Bill of Supply,
/// no GST) unless a different [scheme] is requested.
class Harness {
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
  final CollectionsRepository collections;
  final LicenceRepository licences;
  final SupplierRepository suppliers;
  final SupplierLedgerRepository supplierLedger;
  final SupplierPaymentService supplierPayments;
  final ReportsRepository reports;
  final BackupService backup;
  final RestoreService restore;
  final ReportExporter exporter;

  Harness(
    this.db,
    this.storeId,
    this.config,
    this.products,
    this.stock,
    this.billing,
    this.customers,
    this.batches,
    this.khata,
    this.ledger,
    this.payments,
    this.collections,
    this.licences,
    this.suppliers,
    this.supplierLedger,
    this.supplierPayments,
    this.reports,
    this.backup,
    this.restore,
    this.exporter,
  );

  Future<void> close() => db.close();
}

Future<Harness> newHarness({String? scheme}) async {
  final db = openLocalDatabase(); // in-memory, Drift schema, guard installed
  final storeId = await ensureLocalStore(db);
  final config = await bootstrapConfig(db, storeId);
  if (scheme != null) {
    await config.setString(ConfigKeys.gstScheme, scheme);
  }
  final folder = ExportFolder(config: config);
  return Harness(
    db,
    storeId,
    config,
    ProductRepository(db, storeId: storeId),
    StockService(db, storeId: storeId),
    BillingService(db, storeId: storeId, config: config),
    CustomerRepository(db, storeId: storeId),
    BatchRepository(db, storeId: storeId),
    KhataRepository(db, storeId: storeId),
    LedgerRepository(db, storeId: storeId),
    PaymentService(db, storeId: storeId),
    CollectionsRepository(db, storeId: storeId),
    LicenceRepository(db, storeId: storeId),
    SupplierRepository(db, storeId: storeId),
    SupplierLedgerRepository(db, storeId: storeId),
    SupplierPaymentService(db, storeId: storeId),
    ReportsRepository(db, storeId: storeId),
    BackupService(db, config: config, storeId: storeId, folder: folder),
    RestoreService(
        folder: folder,
        backup:
            BackupService(db, config: config, storeId: storeId, folder: folder),
        databasePath: null),
    ReportExporter(folder),
  );
}

/// Wrap a screen with the store's [AppScope] + a localized [MaterialApp]. The
/// screen is the home route. Pass [locale] to force a language (e.g. `hi`) and
/// [theme] to render under the real design system. Pass [localeController] when
/// the screen under test switches the language at runtime.
Widget wrapScreen(
  Harness h,
  Widget child, {
  Locale? locale,
  ThemeData? theme,
  LocaleController? localeController,
}) =>
    _scope(
      h,
      _maybeLocaleScope(
        localeController,
        MaterialApp(
          locale: locale,
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: child,
        ),
      ),
    );

Widget _maybeLocaleScope(LocaleController? controller, Widget child) =>
    controller == null
        ? child
        : LocaleScope(controller: controller, child: child);

/// Like [wrapScreen] but the screen is *pushed* over a trivial launcher, so a
/// screen that calls `Navigator.pop` on save has a route to return to.
Widget wrapPushed(Harness h, Widget child,
        {Locale? locale, ThemeData? theme}) =>
    _scope(
      h,
      MaterialApp(
        locale: locale,
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: _Launcher(child: child),
      ),
    );

Widget _scope(Harness h, Widget child) => AppScope(
      db: h.db,
      storeId: h.storeId,
      config: h.config,
      products: h.products,
      stock: h.stock,
      billing: h.billing,
      customers: h.customers,
      batches: h.batches,
      khata: h.khata,
      ledger: h.ledger,
      payments: h.payments,
      collections: h.collections,
      licences: h.licences,
      suppliers: h.suppliers,
      supplierLedger: h.supplierLedger,
      supplierPayments: h.supplierPayments,
      reports: h.reports,
      backup: h.backup,
      restore: h.restore,
      exporter: h.exporter,
      child: child,
    );

class _Launcher extends StatefulWidget {
  const _Launcher({required this.child});
  final Widget child;

  @override
  State<_Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<_Launcher> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => widget.child));
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox());
}
