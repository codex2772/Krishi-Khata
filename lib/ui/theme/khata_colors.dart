import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Semantic colours for the domain, carried on the theme as a [ThemeExtension]
/// so they follow light/dark automatically and are read the same way everywhere:
///
/// ```dart
/// final k = KhataColors.of(context);
/// Text(amount, style: TextStyle(color: k.owed));
/// ```
///
/// These are *meaning*, not decoration — `owed`, `received`, `lowStock`,
/// `nearExpiry`, `overdue` must each be legible at a glance and never swapped
/// for a generic primary/error tint.
///
/// [of] falls back to a scheme-derived set when the extension isn't installed
/// (e.g. a bare test `MaterialApp` with no theme), so widgets that reference
/// semantic colours never throw a null.
@immutable
class KhataColors extends ThemeExtension<KhataColors> {
  const KhataColors({
    required this.owed,
    required this.owedContainer,
    required this.onOwedContainer,
    required this.received,
    required this.receivedContainer,
    required this.onReceivedContainer,
    required this.lowStock,
    required this.lowStockContainer,
    required this.nearExpiry,
    required this.nearExpiryContainer,
    required this.overdue,
    required this.brandHeader,
    required this.onBrandHeader,
  });

  /// Udhaar the farmer owes the shop (a charge / debit / positive outstanding).
  final Color owed;
  final Color owedContainer;
  final Color onOwedContainer;

  /// Money received — payments and credit entries.
  final Color received;
  final Color receivedContainer;
  final Color onReceivedContainer;

  /// Stock at or below its reorder level.
  final Color lowStock;
  final Color lowStockContainer;

  /// A batch approaching its expiry date.
  final Color nearExpiry;
  final Color nearExpiryContainer;

  /// Long-standing / overdue udhaar — the loudest state.
  final Color overdue;

  /// The deep brand bar at the top of every screen, and text/icons on it.
  final Color brandHeader;
  final Color onBrandHeader;

  static const KhataColors light = KhataColors(
    owed: AppColors.owed,
    owedContainer: AppColors.owedContainer,
    onOwedContainer: AppColors.onOwedContainer,
    received: AppColors.received,
    receivedContainer: AppColors.receivedContainer,
    onReceivedContainer: AppColors.onReceivedContainer,
    lowStock: AppColors.lowStock,
    lowStockContainer: AppColors.lowStockContainer,
    nearExpiry: AppColors.nearExpiry,
    nearExpiryContainer: AppColors.nearExpiryContainer,
    overdue: AppColors.overdue,
    brandHeader: AppColors.green800,
    onBrandHeader: Colors.white,
  );

  static const KhataColors dark = KhataColors(
    owed: AppColors.dOwed,
    owedContainer: AppColors.dOwedContainer,
    onOwedContainer: AppColors.dOnOwedContainer,
    received: AppColors.dReceived,
    receivedContainer: AppColors.dReceivedContainer,
    onReceivedContainer: AppColors.dOnReceivedContainer,
    lowStock: AppColors.dLowStock,
    lowStockContainer: AppColors.dLowStockContainer,
    nearExpiry: AppColors.dNearExpiry,
    nearExpiryContainer: AppColors.dNearExpiryContainer,
    overdue: AppColors.dOverdue,
    brandHeader: AppColors.dPaper,
    onBrandHeader: AppColors.dInk,
  );

  /// The semantic set for [context]. Uses the installed extension when present;
  /// otherwise derives a sane set from the active [ColorScheme] so screens that
  /// use semantic colours also render correctly under a plain Material theme.
  static KhataColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<KhataColors>() ?? _fallback(theme.colorScheme);
  }

  static KhataColors _fallback(ColorScheme s) {
    final base = s.brightness == Brightness.dark ? dark : light;
    // Anchor the two money colours to the scheme so a themeless surface still
    // gets a red "owed" and a green "received".
    return base.copyWith(
        owed: s.error, brandHeader: s.primary, onBrandHeader: s.onPrimary);
  }

  @override
  KhataColors copyWith({
    Color? owed,
    Color? owedContainer,
    Color? onOwedContainer,
    Color? received,
    Color? receivedContainer,
    Color? onReceivedContainer,
    Color? lowStock,
    Color? lowStockContainer,
    Color? nearExpiry,
    Color? nearExpiryContainer,
    Color? overdue,
    Color? brandHeader,
    Color? onBrandHeader,
  }) {
    return KhataColors(
      owed: owed ?? this.owed,
      owedContainer: owedContainer ?? this.owedContainer,
      onOwedContainer: onOwedContainer ?? this.onOwedContainer,
      received: received ?? this.received,
      receivedContainer: receivedContainer ?? this.receivedContainer,
      onReceivedContainer: onReceivedContainer ?? this.onReceivedContainer,
      lowStock: lowStock ?? this.lowStock,
      lowStockContainer: lowStockContainer ?? this.lowStockContainer,
      nearExpiry: nearExpiry ?? this.nearExpiry,
      nearExpiryContainer: nearExpiryContainer ?? this.nearExpiryContainer,
      overdue: overdue ?? this.overdue,
      brandHeader: brandHeader ?? this.brandHeader,
      onBrandHeader: onBrandHeader ?? this.onBrandHeader,
    );
  }

  @override
  KhataColors lerp(ThemeExtension<KhataColors>? other, double t) {
    if (other is! KhataColors) return this;
    return KhataColors(
      owed: Color.lerp(owed, other.owed, t)!,
      owedContainer: Color.lerp(owedContainer, other.owedContainer, t)!,
      onOwedContainer: Color.lerp(onOwedContainer, other.onOwedContainer, t)!,
      received: Color.lerp(received, other.received, t)!,
      receivedContainer:
          Color.lerp(receivedContainer, other.receivedContainer, t)!,
      onReceivedContainer:
          Color.lerp(onReceivedContainer, other.onReceivedContainer, t)!,
      lowStock: Color.lerp(lowStock, other.lowStock, t)!,
      lowStockContainer:
          Color.lerp(lowStockContainer, other.lowStockContainer, t)!,
      nearExpiry: Color.lerp(nearExpiry, other.nearExpiry, t)!,
      nearExpiryContainer:
          Color.lerp(nearExpiryContainer, other.nearExpiryContainer, t)!,
      overdue: Color.lerp(overdue, other.overdue, t)!,
      brandHeader: Color.lerp(brandHeader, other.brandHeader, t)!,
      onBrandHeader: Color.lerp(onBrandHeader, other.onBrandHeader, t)!,
    );
  }
}
