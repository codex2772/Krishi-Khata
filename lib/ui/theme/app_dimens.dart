import 'package:flutter/material.dart';

/// Layout tokens tuned for a **desktop POS / spreadsheet**, not a phone app.
///
/// Krishi Khata is driven hundreds of times a day on cheap laptops, so the
/// scale is deliberately tight: small paddings, short rows, more lines visible
/// per screen. Screens use these instead of scattering magic numbers.
abstract final class AppDimens {
  // Spacing scale (4-pt base, compacted).
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;

  // Screen padding — tighter than Material's default 16.
  static const EdgeInsets screenPad = EdgeInsets.all(m);
  static const EdgeInsets rowPad =
      EdgeInsets.symmetric(horizontal: m, vertical: s);
  static const EdgeInsets fieldPad =
      EdgeInsets.symmetric(horizontal: m, vertical: s);

  // Corner radii — small and utilitarian.
  static const double radiusS = 6;
  static const double radiusM = 10;
  static const double radiusL = 14;

  static const BorderRadius cardRadius =
      BorderRadius.all(Radius.circular(radiusM));
  static const BorderRadius pillRadius =
      BorderRadius.all(Radius.circular(radiusS));

  // Dense control heights.
  static const double appBarHeight = 46;
  static const double rowMinHeight = 44;
  static const double controlHeight = 38;

  // Data-grid rhythm (matches the HTML visual target).
  /// Tall enough for a **two-line** column title, which Devanagari headers
  /// routinely need at 1366x768 (see `KGridHeader`).
  static const double gridHeaderHeight = 38;
  static const double gridRowHeight = 44;

  // A focus ring that's actually visible when tabbing (keyboard-first tool).
  static const double focusRingWidth = 2;
}
