import 'package:drift/drift.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../domain/supplier_ledger.dart';

/// Records a payment made TO a supplier: a `supplier_payments` document plus a
/// negative `supplier_ledger_entries` row that reduces the derived payable by
/// exactly the amount paid.
///
/// Mirrors `PaymentService` on the khata side, including the transaction: the
/// document and its ledger effect can never be half-written.
class SupplierPaymentService {
  SupplierPaymentService(
    this._db, {
    required this.storeId,
    this.actor = const SingleUserActor(),
  });

  final AppDatabase _db;
  final String storeId;

  /// Who paid the distributor.
  final Actor actor;

  Future<String> recordPayment({
    required String supplierId,
    required int amountPaise,
    required String method,
    String? note,
    String? date,
  }) async {
    requirePermission(actor, Perm.supplierPay);
    if (amountPaise <= 0) {
      throw ArgumentError('A payment must be greater than zero.');
    }
    final paymentId = Ids.newId();
    final entryDate = date ?? todayDate();

    await _db.transaction(() async {
      final now = nowIso();
      await _db
          .into(_db.supplierPayments)
          .insert(SupplierPaymentsCompanion.insert(
            id: paymentId,
            storeId: storeId,
            supplierId: supplierId,
            paymentDate: entryDate,
            amountPaise: amountPaise,
            method: method,
            createdAt: now,
            updatedAt: now,
            note: Value(note),
            staffId: Value(actor.staffId),
          ));

      // Negative, per the CHECK constraint on type='payment'.
      await _db
          .into(_db.supplierLedgerEntries)
          .insert(SupplierLedgerEntriesCompanion.insert(
            id: Ids.newId(),
            storeId: storeId,
            supplierId: supplierId,
            entryDate: entryDate,
            type: SupplierLedgerType.payment,
            amountPaise: -amountPaise,
            sourceType: SupplierLedgerSource.payment,
            createdAt: now,
            sourceId: Value(paymentId),
            note: Value(note),
            staffId: Value(actor.staffId),
          ));
    });

    return paymentId;
  }
}
