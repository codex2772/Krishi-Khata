import 'package:drift/drift.dart';

import '../../../core/auth/permissions.dart';
import '../../../core/ids/id_generator.dart';
import '../../../core/util/time.dart';
import '../../../data/local/database.dart';
import '../../billing/domain/billing.dart';

/// Records customer payments (collections). A payment is a `payments` document
/// AND a CREDIT `ledger_entries` row written together in one transaction — the
/// document is the record, the ledger is the truth (CLAUDE.md §4). Payment is
/// against the account, not matched line-by-line to invoices — matching how
/// these shops actually settle udhaar.
class PaymentService {
  PaymentService(
    this._db, {
    required this.storeId,
    this.actor = const SingleUserActor(),
  });

  final AppDatabase _db;
  final String storeId;

  /// Who is taking the money. Recording a payment is the one thing a biller is
  /// deliberately not trusted with — the person at the counter should not be
  /// able to mark an udhaar settled — so this method is permission-gated both
  /// here and in the `payments` / `ledger_entries` RLS policies.
  final Actor actor;

  /// Record a payment of [amountPaise] (> 0) by [method]. Appends a credit
  /// ledger entry (negative amount, per the CHECK constraint) that reduces the
  /// customer's derived outstanding by exactly [amountPaise]. Returns payment id.
  Future<String> recordPayment({
    required String customerId,
    required int amountPaise,
    required String method,
    String? note,
    String? date,
  }) async {
    requirePermission(actor, Perm.paymentRecord);
    if (amountPaise <= 0) {
      throw ArgumentError('A payment must be greater than zero.');
    }
    final paymentId = Ids.newId();
    final entryDate = date ?? todayDate();

    await _db.transaction(() async {
      final now = nowIso();
      await _db.into(_db.payments).insert(PaymentsCompanion.insert(
            id: paymentId,
            storeId: storeId,
            customerId: customerId,
            paymentDate: entryDate,
            amountPaise: amountPaise, // the document stores the positive amount
            method: method,
            createdAt: now,
            updatedAt: now,
            note: Value(note),
            staffId: Value(actor.staffId),
          ));

      await _db.into(_db.ledgerEntries).insert(LedgerEntriesCompanion.insert(
            id: Ids.newId(),
            storeId: storeId,
            customerId: customerId,
            entryDate: entryDate,
            type: LedgerEntryType.credit,
            amountPaise: -amountPaise, // negative: reduces what's owed
            sourceType: LedgerSource.payment,
            createdAt: now,
            sourceId: Value(paymentId),
            note: Value(note),
            staffId: Value(actor.staffId),
          ));
    });

    return paymentId;
  }
}
