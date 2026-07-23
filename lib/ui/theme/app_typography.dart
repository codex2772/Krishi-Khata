import 'package:flutter/material.dart';

/// Fonts for Krishi Khata.
///
/// Hindi is a launch language, so text must render Devanagari well on every
/// target. [primary] names the bundled UI face; [fallback] is the Devanagari
/// chain the engine uses for glyphs the primary face lacks (or when nothing is
/// bundled yet) — covering Windows (Nirmala UI), macOS (Kohinoor / Sangam) and
/// Linux (Noto).
///
/// To bundle Noto Sans + Noto Sans Devanagari (recommended, see
/// `assets/fonts/README.md`): drop the `.ttf` files in `assets/fonts/`,
/// uncomment the `fonts:` block in `pubspec.yaml`, and set [primary] to
/// `'Noto Sans'`. Everything else (scale, weights, tabular figures, Devanagari
/// line-heights) is already wired and needs no change.
abstract final class AppFonts {
  /// Bundled UI family, or `null` to use the platform default. Devanagari still
  /// resolves through [fallback] either way. (Kept nullable by design — the app
  /// must build with no bundled font.)
  // ignore: unnecessary_nullable_for_final_variable_declarations
  static const String? primary = 'Noto Sans';

  /// Devanagari-capable faces, best-first per platform.
  static const List<String> fallback = <String>[
    'Noto Sans Devanagari',
    'Nirmala UI', // Windows (the desktop target)
    'Kohinoor Devanagari', // macOS
    'Devanagari Sangam MN', // macOS
    'Noto Sans', // Linux / fallback
  ];
}

/// Type scale + numeric styling for the app.
abstract final class AppTypography {
  /// Lining, fixed-width digits so money and quantity columns align vertically
  /// (a ₹ column must never jitter as digits change). Applied to every numeric
  /// TextStyle via [numeric].
  static const List<FontFeature> tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
    FontFeature.slashedZero(),
  ];

  /// Devanagari sits taller than Latin and clips at Material's default ~1.2
  /// line height. These give matras headroom while staying compact enough for a
  /// dense POS.
  static const double _hTight = 1.28; // titles / single-line labels
  static const double _hBody = 1.40; // running text, Hindi-safe

  /// The app text theme. Colours come from the scheme; sizes/weights/heights
  /// are tuned here.
  static TextTheme textTheme(Color onSurface, Color onSurfaceVariant) {
    TextStyle t(double size, FontWeight w, double h,
            {double spacing = 0, Color? color}) =>
        TextStyle(
          fontFamily: AppFonts.primary,
          fontFamilyFallback: AppFonts.fallback,
          fontSize: size,
          fontWeight: w,
          height: h,
          letterSpacing: spacing,
          color: color ?? onSurface,
        );

    return TextTheme(
      // Display / headline — reserved for hero numbers (outstanding totals).
      displaySmall: t(30, FontWeight.w700, _hTight, spacing: -0.5),
      headlineMedium: t(24, FontWeight.w700, _hTight, spacing: -0.3),
      headlineSmall: t(20, FontWeight.w700, _hTight, spacing: -0.2),
      // Titles — screen sections, row headings.
      titleLarge: t(18, FontWeight.w700, _hTight, spacing: -0.1),
      titleMedium: t(15, FontWeight.w600, _hTight),
      titleSmall: t(13.5, FontWeight.w600, _hTight),
      // Body.
      bodyLarge: t(15, FontWeight.w400, _hBody, color: onSurface),
      bodyMedium: t(13.5, FontWeight.w400, _hBody, color: onSurface),
      bodySmall: t(12, FontWeight.w400, _hBody, color: onSurfaceVariant),
      // Labels — buttons, chips, field labels, keyboard hints.
      labelLarge: t(13.5, FontWeight.w600, _hTight, spacing: 0.1),
      labelMedium: t(12, FontWeight.w600, _hTight, spacing: 0.2,
          color: onSurfaceVariant),
      labelSmall: t(11, FontWeight.w600, _hTight, spacing: 0.4,
          color: onSurfaceVariant),
    );
  }

  /// Add fixed-width digit rendering to any style — use for every amount and
  /// quantity so columns stay aligned.
  static TextStyle numeric(TextStyle? base) =>
      (base ?? const TextStyle()).copyWith(
        fontFeatures: tabularFigures,
        fontFamilyFallback: AppFonts.fallback,
      );
}
