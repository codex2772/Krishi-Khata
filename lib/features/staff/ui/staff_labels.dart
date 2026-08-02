import '../../../core/auth/permissions.dart';
import '../../../features/staff/data/staff_repository.dart';
import '../../../l10n/app_localizations.dart';

/// Localized labels for the role/permission vocabulary (CLAUDE.md §9 — no
/// display string is ever the raw stored value).
///
/// A role or permission the code does not recognise falls back to its stored
/// key rather than to an empty cell: the matrix is data a shop can extend, and
/// showing "biller_night_shift" is far better than showing nothing.
String roleLabel(AppLocalizations l10n, String role) => switch (role) {
      StaffRole.owner => l10n.roleOwner,
      StaffRole.biller => l10n.roleBiller,
      StaffRole.viewer => l10n.roleViewer,
      _ => role,
    };

String? roleHint(AppLocalizations l10n, String role) => switch (role) {
      StaffRole.owner => l10n.roleOwnerHint,
      StaffRole.biller => l10n.roleBillerHint,
      StaffRole.viewer => l10n.roleViewerHint,
      _ => null,
    };

String permissionLabel(AppLocalizations l10n, String permission) =>
    switch (permission) {
      Perm.saleRecord => l10n.permSaleRecord,
      Perm.stockIn => l10n.permStockIn,
      Perm.stockAdjust => l10n.permStockAdjust,
      Perm.stockWriteOff => l10n.permStockWriteOff,
      Perm.khataView => l10n.permKhataView,
      Perm.khataOpening => l10n.permKhataOpening,
      Perm.paymentRecord => l10n.permPaymentRecord,
      Perm.ledgerReverse => l10n.permLedgerReverse,
      Perm.customerManage => l10n.permCustomerManage,
      Perm.productManage => l10n.permProductManage,
      Perm.supplierPay => l10n.permSupplierPay,
      Perm.reportsView => l10n.permReportsView,
      Perm.settingsManage => l10n.permSettingsManage,
      Perm.backupRestore => l10n.permBackupRestore,
      Perm.staffManage => l10n.permStaffManage,
      Perm.staffAdvanceManage => l10n.permStaffAdvanceManage,
      _ => permission,
    };

/// Why a local sign-in was refused, said the way a person standing at a counter
/// needs to hear it. "Switched off" and "wrong PIN" are very different problems
/// and collapsing them into one message wastes the shopkeeper's afternoon.
String signInFailureMessage(AppLocalizations l10n, StaffSignInFailure failure) =>
    switch (failure) {
      StaffSignInFailure.wrongPin => l10n.wrongPin,
      StaffSignInFailure.inactive => l10n.staffSignInInactive,
      StaffSignInFailure.notFound => l10n.staffSignInNotFound,
    };
