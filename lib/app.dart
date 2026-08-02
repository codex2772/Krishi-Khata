import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';

import 'app_scope.dart';
import 'core/auth/session_controller.dart';
import 'core/auth/staff_session.dart';
import 'core/config/config_service.dart';
import 'core/config/locale_controller.dart';
import 'data/local/database.dart';
import 'features/auth/ui/sign_in_screen.dart';
import 'features/staff/ui/staff_lock_screen.dart';
import 'features/billing/data/batch_repository.dart';
import 'features/billing/data/billing_service.dart';
import 'features/billing/data/customer_repository.dart';
import 'features/inventory/data/product_repository.dart';
import 'features/inventory/data/stock_service.dart';
import 'features/khata/data/khata_repository.dart';
import 'features/khata/data/collections_repository.dart';
import 'features/licences/data/licence_repository.dart';
import 'features/khata/data/ledger_repository.dart';
import 'features/backup/data/backup_service.dart';
import 'features/backup/data/restore_service.dart';
import 'features/khata/data/payment_service.dart';
import 'features/suppliers/data/supplier_ledger_repository.dart';
import 'features/suppliers/data/supplier_payment_service.dart';
import 'features/suppliers/data/supplier_repository.dart';
import 'features/reports/data/report_exporter.dart';
import 'features/reports/data/reports_repository.dart';
import 'features/staff/data/role_repository.dart';
import 'features/staff/data/staff_advance_repository.dart';
import 'features/staff/data/staff_repository.dart';
import 'l10n/app_localizations.dart';
import 'ui/shell/app_shell.dart';
import 'ui/theme/app_theme.dart';

/// Root app widget. The local Drift DB is the source of truth; sync is an
/// optional layer on top that only engages after an explicit sign-in.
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
    required this.collections,
    required this.licences,
    required this.suppliers,
    required this.supplierLedger,
    required this.supplierPayments,
    required this.reports,
    required this.backup,
    required this.restore,
    required this.exporter,
    required this.staff,
    required this.roles,
    required this.staffAdvances,
    required this.staffSession,
    required this.session,
    required this.localeController,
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
  final CollectionsRepository collections;
  final LicenceRepository licences;
  final SupplierRepository suppliers;
  final SupplierLedgerRepository supplierLedger;
  final SupplierPaymentService supplierPayments;
  final ReportsRepository reports;
  final BackupService backup;
  final RestoreService restore;
  final ReportExporter exporter;
  final StaffRepository staff;
  final RoleRepository roles;
  final StaffAdvanceRepository staffAdvances;
  final StaffSession staffSession;
  final SessionController session;
  final LocaleController localeController;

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
      collections: collections,
      licences: licences,
      suppliers: suppliers,
      supplierLedger: supplierLedger,
      supplierPayments: supplierPayments,
      reports: reports,
      backup: backup,
      restore: restore,
      exporter: exporter,
      staff: staff,
      roles: roles,
      staffAdvances: staffAdvances,
      staffSession: staffSession,
      child: _BackupOnExit(
        backup: backup,
        child: LocaleScope(
          controller: localeController,
          // Rebuild the whole MaterialApp when the language changes, so the
          // Settings toggle switches the UI immediately.
          child: AnimatedBuilder(
            animation: localeController,
            builder: (context, _) => MaterialApp(
              onGenerateTitle: (ctx) => AppLocalizations.of(ctx).appTitle,
              locale: localeController.locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              // The pilot is a daylight counter tool; ship the tuned light
              // theme by default (dark is available for later opt-in).
              themeMode: ThemeMode.light,
              home: _Home(session: session, staffSession: staffSession),
            ),
          ),
        ),
      ),
    );
  }
}

/// Runs a backup when the user closes the window.
///
/// The most likely moment for a shop to lose data is the one nobody plans for,
/// so the safety net is automatic rather than a button someone remembers. The
/// close is never blocked: a failed backup must not trap the user in the app.
class _BackupOnExit extends StatefulWidget {
  const _BackupOnExit({required this.backup, required this.child});

  final BackupService backup;
  final Widget child;

  @override
  State<_BackupOnExit> createState() => _BackupOnExitState();
}

class _BackupOnExitState extends State<_BackupOnExit> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onExitRequested: _onExitRequested);
  }

  Future<AppExitResponse> _onExitRequested() async {
    try {
      if (await widget.backup.runsOnExit) {
        await widget.backup.backupNow();
      }
    } catch (_) {
      // Never block shutdown on a backup failure — the manual button and the
      // dashboard's last-backup line are how a persistent problem surfaces.
    }
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Chooses between the cloud sign-in gate, the staff lock, and the app.
///
/// The order matters and reflects what each gate is for. The CLOUD gate
/// ([SessionController.needsSignIn]) is about sync and is dismissible — with no
/// backend configured it never appears and the app boots straight into the shell
/// on local SQLite. The STAFF lock is about attribution and permissions on a
/// shared laptop, is not dismissible, and only exists once a shop has actually
/// added staff.
class _Home extends StatelessWidget {
  const _Home({required this.session, required this.staffSession});

  final SessionController session;
  final StaffSession staffSession;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([session, staffSession]),
      builder: (context, _) {
        if (session.needsSignIn) return SignInScreen(session: session);
        if (staffSession.isLocked) {
          return StaffLockScreen(session: staffSession);
        }
        return AppShell(session: session, staffSession: staffSession);
      },
    );
  }
}
