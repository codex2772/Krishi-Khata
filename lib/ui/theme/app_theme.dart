import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'app_dimens.dart';
import 'app_typography.dart';
import 'khata_colors.dart';

/// The Krishi Khata design system, assembled into light/dark [ThemeData].
///
/// Deliberate palette (not a Material seed), compact desktop-POS density, a
/// branded green app bar, parchment surfaces with white rows, visible focus
/// rings for keyboard-first use, and the [KhataColors] semantic set installed
/// as a theme extension.
abstract final class AppTheme {
  static ThemeData light() => _build(_lightScheme, KhataColors.light);
  static ThemeData dark() => _build(_darkScheme, KhataColors.dark);

  // --- Colour schemes -------------------------------------------------------
  static const ColorScheme _lightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: AppColors.green600,
    onPrimary: Colors.white,
    primaryContainer: AppColors.green100,
    onPrimaryContainer: AppColors.green900,
    secondary: AppColors.ochre600,
    onSecondary: Colors.white,
    secondaryContainer: AppColors.ochre100,
    onSecondaryContainer: AppColors.ochre700,
    tertiary: AppColors.green800,
    onTertiary: Colors.white,
    error: AppColors.owed,
    onError: Colors.white,
    errorContainer: AppColors.owedContainer,
    onErrorContainer: AppColors.onOwedContainer,
    surface: AppColors.paperMuted,
    onSurface: AppColors.ink,
    surfaceContainerLowest: AppColors.paper,
    surfaceContainerLow: AppColors.paperMuted,
    surfaceContainer: AppColors.parchmentDim,
    surfaceContainerHigh: AppColors.parchmentDim,
    onSurfaceVariant: AppColors.inkMuted,
    outline: AppColors.border,
    outlineVariant: AppColors.hairline,
    inverseSurface: AppColors.green900,
    onInverseSurface: Color(0xFFF0EFE7),
    shadow: Color(0x33000000),
    scrim: Color(0x66000000),
  );

  static const ColorScheme _darkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: AppColors.dGreen200,
    onPrimary: AppColors.green900,
    primaryContainer: AppColors.dPrimaryContainer,
    onPrimaryContainer: AppColors.dOnPrimaryContainer,
    secondary: AppColors.dOchre200,
    onSecondary: Color(0xFF2A1808),
    secondaryContainer: AppColors.dSecondaryContainer,
    onSecondaryContainer: AppColors.ochre100,
    tertiary: AppColors.dGreen100,
    onTertiary: AppColors.green900,
    error: AppColors.dOwed,
    onError: Color(0xFF3A0F0A),
    errorContainer: AppColors.dOwedContainer,
    onErrorContainer: AppColors.dOnOwedContainer,
    surface: AppColors.dSurface,
    onSurface: AppColors.dInk,
    surfaceContainerLowest: AppColors.dBackground,
    surfaceContainerLow: AppColors.dSurface,
    surfaceContainer: AppColors.dPaper,
    surfaceContainerHigh: AppColors.dPaper,
    onSurfaceVariant: AppColors.dInkMuted,
    outline: AppColors.dBorder,
    outlineVariant: AppColors.dHairline,
    inverseSurface: Color(0xFFEDE7D8),
    onInverseSurface: Color(0xFF262418),
    shadow: Color(0x66000000),
    scrim: Color(0x99000000),
  );

  // --- Assembly -------------------------------------------------------------
  static ThemeData _build(ColorScheme scheme, KhataColors khata) {
    final isLight = scheme.brightness == Brightness.light;
    final text =
        AppTypography.textTheme(scheme.onSurface, scheme.onSurfaceVariant);
    final scaffoldBg = isLight ? AppColors.parchment : AppColors.dBackground;
    final cardColor = isLight ? AppColors.paper : AppColors.dPaper;

    OutlineInputBorder inputBorder(Color c, [double w = 1]) =>
        OutlineInputBorder(
          borderRadius:
              const BorderRadius.all(Radius.circular(AppDimens.radiusS)),
          borderSide: BorderSide(color: c, width: w),
        );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: scheme.brightness,
      scaffoldBackgroundColor: scaffoldBg,
      canvasColor: scaffoldBg,
      textTheme: text,
      // Compact everything — this is a spreadsheet-grade tool.
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      // Flat, immediate, spreadsheet feel — no Material ripple.
      splashFactory: NoSplash.splashFactory,
      dividerColor: scheme.outlineVariant,
      extensions: <ThemeExtension<dynamic>>[khata],

      appBarTheme: AppBarTheme(
        backgroundColor: khata.brandHeader,
        foregroundColor: khata.onBrandHeader,
        elevation: 0,
        scrolledUnderElevation: 2,
        shadowColor: scheme.shadow,
        surfaceTintColor: Colors.transparent,
        toolbarHeight: AppDimens.appBarHeight,
        centerTitle: false,
        titleTextStyle: text.titleMedium?.copyWith(
            color: khata.onBrandHeader,
            fontWeight: FontWeight.w700,
            fontSize: 15.5),
        titleSpacing: AppDimens.m,
        iconTheme: IconThemeData(color: khata.onBrandHeader, size: 19),
        actionsIconTheme: IconThemeData(color: khata.onBrandHeader, size: 19),
      ),

      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppDimens.cardRadius,
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
      ),

      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),

      listTileTheme: ListTileThemeData(
        dense: true,
        minVerticalPadding: AppDimens.s,
        horizontalTitleGap: AppDimens.m,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppDimens.m),
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: text.titleSmall,
        subtitleTextStyle: text.bodySmall,
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isLight ? AppColors.paper : AppColors.dSurface,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
            horizontal: AppDimens.m, vertical: AppDimens.s),
        border: inputBorder(scheme.outline),
        enabledBorder: inputBorder(scheme.outline),
        focusedBorder: inputBorder(scheme.primary, AppDimens.focusRingWidth),
        errorBorder: inputBorder(scheme.error),
        focusedErrorBorder: inputBorder(scheme.error, AppDimens.focusRingWidth),
        labelStyle: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        floatingLabelStyle: text.labelLarge?.copyWith(color: scheme.primary),
        hintStyle: text.bodyMedium?.copyWith(color: AppColors.inkFaint),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixStyle: text.bodySmall,
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, AppDimens.controlHeight),
          padding: const EdgeInsets.symmetric(horizontal: AppDimens.l),
          textStyle: text.labelLarge,
          elevation: 0,
          shadowColor: Colors.transparent,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppDimens.radiusS)),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, AppDimens.controlHeight),
          padding: const EdgeInsets.symmetric(horizontal: AppDimens.m),
          textStyle: text.labelLarge,
          foregroundColor: scheme.primary,
          side: BorderSide(color: scheme.outline),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppDimens.radiusS)),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, AppDimens.controlHeight),
          padding: const EdgeInsets.symmetric(horizontal: AppDimens.m),
          textStyle: text.labelLarge,
          foregroundColor: scheme.primary,
        ),
      ),

      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: WidgetStatePropertyAll(text.labelLarge),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
          shape: const WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(AppDimens.radiusS)),
          )),
          backgroundColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.selected)
                  ? scheme.primaryContainer
                  : null),
          foregroundColor: WidgetStateProperty.resolveWith((s) =>
              s.contains(WidgetState.selected)
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant),
        ),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: isLight ? AppColors.parchmentDim : AppColors.dSurface,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: scheme.outlineVariant),
        labelStyle: text.labelMedium!,
        secondaryLabelStyle: text.labelMedium!,
        padding:
            const EdgeInsets.symmetric(horizontal: AppDimens.s, vertical: 2),
        shape: const RoundedRectangleBorder(borderRadius: AppDimens.pillRadius),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 2,
        highlightElevation: 4,
        extendedTextStyle: text.labelLarge,
      ),

      dropdownMenuTheme: DropdownMenuThemeData(
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: isLight ? AppColors.paper : AppColors.dSurface,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
              horizontal: AppDimens.m, vertical: AppDimens.s),
          border: inputBorder(scheme.outline),
          enabledBorder: inputBorder(scheme.outline),
          focusedBorder: inputBorder(scheme.primary, AppDimens.focusRingWidth),
        ),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle:
            text.bodyMedium?.copyWith(color: scheme.onInverseSurface),
        shape: const RoundedRectangleBorder(borderRadius: AppDimens.cardRadius),
        elevation: 3,
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shape: const RoundedRectangleBorder(borderRadius: AppDimens.cardRadius),
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium,
      ),

      scrollbarTheme: const ScrollbarThemeData(
        thumbVisibility: WidgetStatePropertyAll(true),
        thickness: WidgetStatePropertyAll(8),
        radius: Radius.circular(AppDimens.radiusS),
      ),

      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: AppDimens.pillRadius,
        ),
        textStyle: text.labelSmall?.copyWith(color: scheme.onInverseSurface),
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? scheme.onPrimary : null),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? scheme.primary : null),
      ),
    );
  }
}
