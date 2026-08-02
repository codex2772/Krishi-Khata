import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishi_khata/app_scope.dart';
import 'package:krishi_khata/core/auth/staff_session.dart';
import 'package:krishi_khata/core/platform/export_folder.dart';
import 'package:krishi_khata/features/staff/data/role_repository.dart';
import 'package:krishi_khata/features/staff/data/staff_advance_repository.dart';
import 'package:krishi_khata/features/staff/data/staff_repository.dart';
import 'package:krishi_khata/features/backup/data/backup_service.dart';
import 'package:krishi_khata/features/backup/data/restore_service.dart';
import 'package:krishi_khata/features/reports/data/report_exporter.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_ledger_repository.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_payment_service.dart';
import 'package:krishi_khata/features/suppliers/data/supplier_repository.dart';
import 'package:krishi_khata/features/reports/data/reports_repository.dart';
import 'package:krishi_khata/bootstrap.dart';
import 'package:krishi_khata/core/config/config_service.dart';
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
import 'package:krishi_khata/features/khata/data/payment_service.dart';
import 'package:krishi_khata/features/inventory/ui/inventory_screen.dart';
import 'package:krishi_khata/l10n/app_localizations.dart';

class _Ctx {
  final AppDatabase db;
  final String storeId;
  final ProductRepository products;
  final StockService stock;
  final ConfigService config;
  _Ctx(this.db, this.storeId, this.products, this.stock, this.config);
}

Future<_Ctx> _setup() async {
  final db = openLocalDatabase(); // in-memory, Drift schema, no PowerSync
  final storeId = await ensureLocalStore(db);
  final config = await bootstrapConfig(db, storeId);
  return _Ctx(db, storeId, ProductRepository(db, storeId: storeId),
      StockService(db, storeId: storeId), config);
}

Widget _wrap(_Ctx c, Widget child) => AppScope(
      db: c.db,
      storeId: c.storeId,
      config: c.config,
      products: c.products,
      stock: c.stock,
      billing: BillingService(c.db, storeId: c.storeId, config: c.config),
      customers: CustomerRepository(c.db, storeId: c.storeId),
      batches: BatchRepository(c.db, storeId: c.storeId),
      khata: KhataRepository(c.db, storeId: c.storeId),
      ledger: LedgerRepository(c.db, storeId: c.storeId),
      payments: PaymentService(c.db, storeId: c.storeId),
      collections: CollectionsRepository(c.db, storeId: c.storeId),
      licences: LicenceRepository(c.db, storeId: c.storeId),
      suppliers: SupplierRepository(c.db, storeId: c.storeId),
      supplierLedger: SupplierLedgerRepository(c.db, storeId: c.storeId),
      supplierPayments: SupplierPaymentService(c.db, storeId: c.storeId),
      reports: ReportsRepository(c.db, storeId: c.storeId),
      backup: BackupService(c.db,
          config: c.config,
          storeId: c.storeId,
          folder: ExportFolder(config: c.config)),
      restore: RestoreService(
          folder: ExportFolder(config: c.config),
          backup: BackupService(c.db,
              config: c.config,
              storeId: c.storeId,
              folder: ExportFolder(config: c.config)),
          databasePath: null),
      exporter: ReportExporter(ExportFolder(config: c.config)),
      staff: StaffRepository(c.db, storeId: c.storeId),
      roles: RoleRepository(c.db, storeId: c.storeId),
      staffAdvances: StaffAdvanceRepository(c.db, storeId: c.storeId),
      // No staff seeded: single-user mode, nothing gated — exactly the
      // behaviour this test asserted before staff existed.
      staffSession: StaffSession.singleUser(),
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );

void main() {
  testWidgets('Inventory renders DERIVED stock and filters by search',
      (tester) async {
    final c = await _setup();
    final pid = await c.products.create(const ProductDraft(
      name: 'Urea 50kg',
      category: 'fertilizer',
      gstRateBp: 500,
      unit: 'kg',
      reorderLevelMilli: 20000,
    ));
    await c.stock.recordStockIn(lines: [
      StockInLine(
        productId: pid,
        batchNumber: 'B1',
        qtyMilli: 100000,
        purchasePricePaise: 60000,
      ),
    ]);

    await tester.pumpWidget(_wrap(c, const InventoryScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Urea 50kg'), findsOneWidget);
    expect(find.text('100 kg'), findsOneWidget); // Σ qty_delta, derived

    await tester.enterText(find.byType(TextField).first, 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('Urea 50kg'), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'ure');
    await tester.pumpAndSettle();
    expect(find.text('Urea 50kg'), findsOneWidget);

    await c.db.close();
  });

  testWidgets('barcode-wedge submit opens the matching product',
      (tester) async {
    final c = await _setup();
    await c.products.create(const ProductDraft(
      name: 'DAP 50kg',
      category: 'fertilizer',
      gstRateBp: 500,
      unit: 'kg',
      barcode: '8901234567890',
    ));

    await tester.pumpWidget(_wrap(c, const InventoryScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '8901234567890');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    // Scanning the barcode opened the product's edit form.
    expect(find.text('Edit product'), findsOneWidget);
    expect(find.text('DAP 50kg'), findsWidgets);

    await c.db.close();
  });

  testWidgets('Stock-in flow updates DERIVED stock on Inventory',
      (tester) async {
    final c = await _setup();
    await c.products.create(const ProductDraft(
      name: 'DAP 50kg',
      category: 'fertilizer',
      gstRateBp: 500,
      unit: 'kg',
    ));

    await tester.pumpWidget(_wrap(c, const InventoryScreen()));
    await tester.pumpAndSettle();
    expect(find.text('0 kg'), findsOneWidget); // nothing in yet

    // Open Stock-in.
    await tester.tap(find.byIcon(Icons.add_box_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Stock in (purchase)'), findsOneWidget);
    // Let the async product-load for the picker complete.
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    // Open the product picker (tap its inner text field) and select.
    await tester.tap(find.descendant(
      of: find.byKey(const Key('product-picker')),
      matching: find.byType(TextField),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DAP 50kg').last);
    await tester.pumpAndSettle();

    // Enter batch / qty / price and add the line.
    await tester.enterText(find.byKey(const Key('batch')), 'B-100');
    await tester.enterText(find.byKey(const Key('qty')), '50');
    await tester.enterText(find.byKey(const Key('price')), '1350');
    await tester.tap(find.text('Add line'));
    await tester.pumpAndSettle();

    // Save — returns to Inventory.
    await tester.tap(find.byKey(const Key('save-stock-in')));
    await tester.pumpAndSettle();

    expect(find.text('50 kg'), findsOneWidget); // derived stock reflects it

    await c.db.close();
  });
}
