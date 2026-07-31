import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'bootstrap.dart';
import 'core/auth/session_controller.dart';
import 'core/config/env.dart';
import 'core/config/locale_controller.dart';
import 'core/platform/export_folder.dart';
import 'data/local/database.dart';
import 'data/local/local_database.dart';
import 'data/sync/powersync_service.dart';
import 'features/backup/data/backup_service.dart';
import 'features/reports/data/report_exporter.dart';
import 'features/reports/data/reports_repository.dart';
import 'features/billing/data/batch_repository.dart';
import 'features/billing/data/billing_service.dart';
import 'features/billing/data/customer_repository.dart';
import 'features/inventory/data/product_repository.dart';
import 'features/inventory/data/stock_service.dart';
import 'features/khata/data/khata_repository.dart';
import 'features/khata/data/ledger_repository.dart';
import 'features/khata/data/payment_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Offline-first: the app always has a working local DB. When the backend is
  // configured we use the PowerSync-backed local DB; otherwise a plain local
  // SQLite DB. Either way the app runs entirely against local Drift — nothing
  // here depends on sync being live.
  //
  // Sync is NOT started at boot. PowerSync's connector authenticates from the
  // Supabase session, so connecting before sign-in leaves it permanently idle.
  // SessionController.signIn is what calls connect().
  final AppDatabase db;
  final SessionController session;
  if (Env.isConfigured) {
    await Supabase.initialize(
      url: Env.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: Env.supabaseAnonKey,
    );
    final sync = PowerSyncService(powerSyncUrl: Env.powerSyncUrl);
    await sync.initialize();
    db = sync.db;
    session = SessionController(auth: SupabaseAuthenticator(), sync: sync);
  } else {
    final dir = await getApplicationSupportDirectory();
    db = openLocalDatabase(file: File(p.join(dir.path, 'krishi_khata.db')));
    session = SessionController.localOnly();
  }

  final storeId = await ensureLocalStore(db);
  final config = await bootstrapConfig(db, storeId);
  final localeController = await LocaleController.load(config);

  // Backups land in Documents/Krishi Khata Backups unless Settings overrides
  // the folder. Deliberately independent of sync and sign-in: this is the
  // safety net for a shop that never connects (docs/DECISIONS.md §9).
  final exportFolder = ExportFolder(
    config: config,
    defaultFolder: () async {
      final docs = await getApplicationDocumentsDirectory();
      return Directory(p.join(docs.path, 'Krishi Khata Backups'));
    },
  );
  final backup =
      BackupService(db, config: config, storeId: storeId, folder: exportFolder);

  runApp(KrishiKhataApp(
    db: db,
    storeId: storeId,
    config: config,
    session: session,
    localeController: localeController,
    products: ProductRepository(db, storeId: storeId),
    stock: StockService(db, storeId: storeId),
    billing: BillingService(db, storeId: storeId, config: config),
    customers: CustomerRepository(db, storeId: storeId),
    batches: BatchRepository(db, storeId: storeId),
    khata: KhataRepository(db, storeId: storeId),
    ledger: LedgerRepository(db, storeId: storeId),
    payments: PaymentService(db, storeId: storeId),
    reports: ReportsRepository(db, storeId: storeId),
    backup: backup,
    exporter: ReportExporter(exportFolder),
  ));
}
