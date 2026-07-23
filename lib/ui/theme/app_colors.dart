import 'package:flutter/material.dart';

/// Raw palette for Krishi Khata — a deliberate, agri-grounded set of tones, not
/// Material's default seed output.
///
/// The mood is a *bahi-khata on a shopkeeper's workbench*: warm parchment
/// surfaces, a deep crop-green brand, harvest-ochre accents, and high-contrast
/// ink so numbers read at a glance under a bare bulb on a cheap laptop.
///
/// These are private tones; screens never reach for them directly. They are
/// assembled into a [ColorScheme] and the [KhataColors] semantic set in
/// `app_theme.dart` / `khata_colors.dart`, which is what the UI reads.
abstract final class AppColors {
  // --- Brand: crop / field green -------------------------------------------
  static const Color green900 = Color(0xFF14361F); // near-black green (ink)
  static const Color green800 = Color(0xFF1E4D30); // app bar / header
  static const Color green700 = Color(0xFF265C3A);
  static const Color green600 = Color(0xFF2E6B45); // primary
  static const Color green400 = Color(0xFF5E9E74);
  static const Color green200 = Color(0xFFAED8BC);
  static const Color green100 = Color(0xFFCDE7D4); // primary container
  static const Color green050 = Color(0xFFE6F2EA);

  // --- Accent: harvest ochre / terracotta ----------------------------------
  static const Color ochre700 = Color(0xFF7E440F);
  static const Color ochre600 = Color(0xFF9A5B1E); // secondary
  static const Color ochre400 = Color(0xFFC98A46);
  static const Color ochre100 = Color(0xFFF4E2C9); // secondary container
  static const Color ochre050 = Color(0xFFFBF1DF);

  // --- Warm neutrals: parchment & ink --------------------------------------
  static const Color parchment = Color(0xFFF4EFE4); // scaffold background
  static const Color parchmentDim = Color(0xFFEDE6D6); // subtle fill
  static const Color paper = Color(0xFFFFFFFF); // cards / rows
  static const Color paperMuted = Color(0xFFFBF7EE);
  static const Color ink = Color(0xFF241F17); // primary text
  static const Color inkMuted = Color(0xFF6A6151); // secondary text
  static const Color inkFaint = Color(0xFF938A78); // hints / disabled
  static const Color hairline = Color(0xFFE3DBC9); // dividers
  static const Color border = Color(0xFFCcC3B0); // input borders

  // --- Semantic: money & stock ---------------------------------------------
  // Owed (udhaar the farmer owes the shop) — the number a shopkeeper watches.
  static const Color owed = Color(0xFFB42318);
  static const Color owedContainer = Color(0xFFFBE9E7);
  static const Color onOwedContainer = Color(0xFF7A150E);
  // Received (payments / money in).
  static const Color received = Color(0xFF1B7A3D);
  static const Color receivedContainer = Color(0xFFE3F3E8);
  static const Color onReceivedContainer = Color(0xFF0E3F20);
  // Low stock (at/under reorder level).
  static const Color lowStock = Color(0xFFB45309);
  static const Color lowStockContainer = Color(0xFFFBEAD3);
  // Near expiry.
  static const Color nearExpiry = Color(0xFFC2410C);
  static const Color nearExpiryContainer = Color(0xFFFBE7D8);
  // Overdue (long-standing udhaar).
  static const Color overdue = Color(0xFF8C1D18);

  // ==========================================================================
  // Dark theme — a warm charcoal-green workbench at night.
  // ==========================================================================
  static const Color dGreen200 = Color(0xFF8ECBA3); // primary (on dark)
  static const Color dGreen100 = Color(0xFFAEDCBE);
  static const Color dPrimaryContainer = Color(0xFF244A31);
  static const Color dOnPrimaryContainer = Color(0xFFCDE7D4);
  static const Color dOchre200 = Color(0xFFE1B27C); // secondary (on dark)
  static const Color dSecondaryContainer = Color(0xFF553414);

  static const Color dBackground = Color(0xFF15140F); // scaffold
  static const Color dSurface = Color(0xFF1D1C15);
  static const Color dPaper = Color(0xFF262418); // cards / rows
  static const Color dInk = Color(0xFFEDE7D8);
  static const Color dInkMuted = Color(0xFFB7AF9C);
  static const Color dHairline = Color(0xFF3A3729);
  static const Color dBorder = Color(0xFF4A4636);

  static const Color dOwed = Color(0xFFF2A69C);
  static const Color dOwedContainer = Color(0xFF4C1712);
  static const Color dOnOwedContainer = Color(0xFFFBD9D3);
  static const Color dReceived = Color(0xFF8CD6A5);
  static const Color dReceivedContainer = Color(0xFF12351F);
  static const Color dOnReceivedContainer = Color(0xFFCDEBD6);
  static const Color dLowStock = Color(0xFFE7B15C);
  static const Color dLowStockContainer = Color(0xFF3E2C10);
  static const Color dNearExpiry = Color(0xFFF0A47A);
  static const Color dNearExpiryContainer = Color(0xFF41220F);
  static const Color dOverdue = Color(0xFFF2A79E);
}
