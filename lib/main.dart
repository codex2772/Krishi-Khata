import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'bootstrap.dart';
import 'core/auth/session_controller.dart';
import 'core/auth/staff_session.dart';
import 'core/config/env.dart';
import 'core/config/locale_controller.dart';
import 'core/platform/export_folder.dart';
import 'data/local/database.dart';
import 'data/local/local_database.dart';
import 'data/sync/powersync_service.dart';
import 'features/backup/data/backup_service.dart';
import 'features/backup/data/restore_service.dart';
import 'features/suppliers/data/supplier_ledger_repository.dart';
import 'features/suppliers/data/supplier_payment_service.dart';
import 'features/suppliers/data/supplier_repository.dart';
import 'features/reports/data/report_exporter.dart';
import 'features/reports/data/reports_repository.dart';
import 'features/staff/data/staff_advance_repository.dart';
import 'features/staff/data/staff_repository.dart';
import 'features/billing/data/batch_repository.dart';
import 'features/billing/data/billing_service.dart';
import 'features/billing/data/customer_repository.dart';
import 'features/inventory/data/product_repository.dart';
import 'features/inventory/data/stock_service.dart';
import 'features/khata/data/khata_repository.dart';
import 'features/khata/data/collections_repository.dart';
import 'features/licences/data/licence_repository.dart';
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
  final supportDir = await getApplicationSupportDirectory();
  final databasePath = p.join(supportDir.path, 'krishi_khata.db');

  // A staged restore is applied HERE — before anything opens the database.
  // Overwriting the file underneath an open connection is how you corrupt it,
  // so the swap only ever happens at this one moment (RestoreService docs).
  final restoreApplied = await RestoreService.applyPendingRestore(databasePath);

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
    db = openLocalDatabase(file: File(databasePath));
    session = SessionController.localOnly();
  }

  final storeId = await ensureLocalStore(db);
  final config = await bootstrapConfig(db, storeId);
  final localeController = await LocaleController.load(config);

  // Staff + roles. `bootstrapRoles` seeds the placeholder matrix but creates no
  // staff, so a shop that has never opened the Staff screen still runs exactly
  // as before: `staffSession.isConfigured` is false, every permission answers
  // true, and rows carry a null `staff_id`.
  final staff = StaffRepository(db, storeId: storeId);
  final roles = await bootstrapRoles(db, storeId);
  final staffSession = StaffSession(staff: staff, roles: roles);
  await staffSession.load();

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
  final restore = RestoreService(
    folder: exportFolder,
    backup: backup,
    databasePath: databasePath,
  );
  if (restoreApplied.applied) {
    // Not fatal, just worth a trace: the copy of the pre-restore data is the
    // user's way back if the restore was a mistake.
    debugPrint('Restored from ${restoreApplied.restoredFrom}; '
        'previous data saved at ${restoreApplied.preRestoreBackupPath}');
  }

  runApp(KrishiKhataApp(
    db: db,
    storeId: storeId,
    config: config,
    session: session,
    localeController: localeController,
    products: ProductRepository(db, storeId: storeId),
    // Every service that appends to a ledger takes the staff session as its
    // Actor, so the permission check and the attribution both happen at the
    // write — not in the widget that called it.
    stock: StockService(db, storeId: storeId, actor: staffSession),
    billing: BillingService(
        db, storeId: storeId, config: config, actor: staffSession),
    customers: CustomerRepository(db, storeId: storeId),
    batches: BatchRepository(db, storeId: storeId),
    khata: KhataRepository(db, storeId: storeId),
    ledger: LedgerRepository(db, storeId: storeId, actor: staffSession),
    payments: PaymentService(db, storeId: storeId, actor: staffSession),
    collections: CollectionsRepository(db, storeId: storeId),
    licences: LicenceRepository(db, storeId: storeId),
    suppliers: SupplierRepository(db, storeId: storeId),
    supplierLedger:
        SupplierLedgerRepository(db, storeId: storeId, actor: staffSession),
    supplierPayments:
        SupplierPaymentService(db, storeId: storeId, actor: staffSession),
    reports: ReportsRepository(db, storeId: storeId),
    backup: backup,
    restore: restore,
    exporter: ReportExporter(exportFolder),
    staff: staff,
    roles: roles,
    staffAdvances:
        StaffAdvanceRepository(db, storeId: storeId, actor: staffSession),
    staffSession: staffSession,
  ));
}
