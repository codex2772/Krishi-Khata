import 'package:flutter/widgets.dart';

import 'core/auth/staff_session.dart';
import 'core/config/config_service.dart';
import 'data/local/database.dart';
import 'features/billing/data/batch_repository.dart';
import 'features/billing/data/billing_service.dart';
import 'features/billing/data/customer_repository.dart';
import 'features/inventory/data/product_repository.dart';
import 'features/inventory/data/stock_service.dart';
import 'features/backup/data/backup_service.dart';
import 'features/backup/data/restore_service.dart';
import 'features/khata/data/khata_repository.dart';
import 'features/khata/data/collections_repository.dart';
import 'features/licences/data/licence_repository.dart';
import 'features/khata/data/ledger_repository.dart';
import 'features/khata/data/payment_service.dart';
import 'features/suppliers/data/supplier_ledger_repository.dart';
import 'features/suppliers/data/supplier_payment_service.dart';
import 'features/suppliers/data/supplier_repository.dart';
import 'features/reports/data/report_exporter.dart';
import 'features/reports/data/reports_repository.dart';
import 'features/staff/data/role_repository.dart';
import 'features/staff/data/staff_advance_repository.dart';
import 'features/staff/data/staff_repository.dart';

/// Dependency holder for the current store, exposed to the widget tree. Keeps
/// screens free of global singletons and trivially testable (wrap with a test
/// [AppScope] over an in-memory DB).
class AppScope extends InheritedWidget {
  const AppScope({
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
    required super.child,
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

  /// The fourth append-only ledger: salary advances (advances only, not payroll).
  final StaffAdvanceRepository staffAdvances;

  /// Who is at the counter and what they may do. Screens read
  /// `AppScope.of(context).staffSession.can(Perm.x)` to gate their controls;
  /// services take the same object as their [Actor] so the check also happens
  /// at the write, not only in the widget.
  final StaffSession staffSession;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope found in context');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      db != oldWidget.db ||
      storeId != oldWidget.storeId ||
      staffSession != oldWidget.staffSession;
}
