import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'bootstrap.dart';
import 'core/config/env.dart';
import 'data/local/database.dart';
import 'data/local/local_database.dart';
import 'data/sync/powersync_service.dart';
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
  // configured we use the PowerSync-backed local DB (and connect after auth,
  // in a later slice); otherwise a plain local SQLite DB. Either way, this
  // slice runs entirely against local Drift — no dependency on sync being live.
  final AppDatabase db;
  if (Env.isConfigured) {
    await Supabase.initialize(
      url: Env.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: Env.supabaseAnonKey,
    );
    final sync = PowerSyncService(powerSyncUrl: Env.powerSyncUrl);
    await sync.initialize();
    db = sync.db;
  } else {
    final dir = await getApplicationSupportDirectory();
    db = openLocalDatabase(file: File(p.join(dir.path, 'krishi_khata.db')));
  }

  final storeId = await ensureLocalStore(db);
  final config = await bootstrapConfig(db, storeId);

  runApp(KrishiKhataApp(
    db: db,
    storeId: storeId,
    config: config,
    products: ProductRepository(db, storeId: storeId),
    stock: StockService(db, storeId: storeId),
    billing: BillingService(db, storeId: storeId, config: config),
    customers: CustomerRepository(db, storeId: storeId),
    batches: BatchRepository(db, storeId: storeId),
    khata: KhataRepository(db, storeId: storeId),
    ledger: LedgerRepository(db, storeId: storeId),
    payments: PaymentService(db, storeId: storeId),
  ));
}
