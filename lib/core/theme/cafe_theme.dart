import 'package:flutter/material.dart';

/// The colors of the app: coffee, cream, caramel and a leafy green.
///
/// Each button color has an edge, a darker tone for the side that shows below.
abstract final class CafeColors {
  /// Text and outlines.
  static const coffee = Color(0xFF5A3A28);
  static const paper = Color(0xFFFFF9EA);

  static const cream = Color(0xFFFFF3D6);
  static const creamEdge = Color(0xFFD9BC8A);
  static const caramel = Color(0xFFEDB55F);
  static const caramelEdge = Color(0xFFC2883A);

  /// Dark enough for white text.
  static const leaf = Color(0xFF4C733A);
  static const leafEdge = Color(0xFF34522A);
}

ThemeData buildCafeTheme() {
  final colors = ColorScheme.fromSeed(seedColor: CafeColors.leaf).copyWith(
    primary: CafeColors.leaf,
    onPrimary: Colors.white,
    primaryContainer: const Color(0xFFD5E3BE),
    onPrimaryContainer: const Color(0xFF2C4420),
    secondaryContainer: const Color(0xFFF8D79D),
    onSecondaryContainer: CafeColors.coffee,
    surface: CafeColors.paper,
    onSurface: CafeColors.coffee,
    onSurfaceVariant: const Color(0xFF755443),
    outline: const Color(0xFF9A7B66),
    outlineVariant: CafeColors.creamEdge,
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: CafeColors.paper,
    surfaceContainerLow: CafeColors.paper,
    surfaceContainer: CafeColors.paper,
    surfaceContainerHigh: CafeColors.paper,
    surfaceContainerHighest: CafeColors.cream,
  );
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'ShortStack',
    colorScheme: colors,
    scaffoldBackgroundColor: Colors.transparent,
    iconTheme: const IconThemeData(color: CafeColors.coffee),
    appBarTheme: const AppBarTheme(
      scrolledUnderElevation: 0,
      shape: Border(bottom: _outline),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: _inputBorder(CafeColors.coffee, 2),
      enabledBorder: _inputBorder(CafeColors.coffee, 2),
      focusedBorder: _inputBorder(CafeColors.leaf, 3),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: CafeColors.paper,
      shape: _shape(24),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: CafeColors.paper,
      shape: _shape(18),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: CafeColors.paper,
      shape: RoundedRectangleBorder(
        side: _outline,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: CafeColors.cream,
      selectedColor: CafeColors.caramel,
      checkmarkColor: CafeColors.coffee,
      side: const BorderSide(color: CafeColors.coffee, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(_buttonShape),
        side: WidgetStateProperty.resolveWith(_buttonSide),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(_buttonShape),
        side: WidgetStateProperty.resolveWith(_buttonSide),
        backgroundColor: const WidgetStatePropertyAll(CafeColors.cream),
        foregroundColor: const WidgetStatePropertyAll(CafeColors.coffee),
      ),
    ),
    textButtonTheme: const TextButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(CafeColors.coffee),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: CafeColors.coffee,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => CafeColors.coffee.withValues(
          alpha: states.contains(WidgetState.dragged) ? 0.7 : 0.35,
        ),
      ),
    ),
  );
  return base.copyWith(
    textTheme: _bold(base.textTheme),
    primaryTextTheme: _bold(base.primaryTextTheme),
  );
}

const _outline = BorderSide(color: CafeColors.coffee, width: 2.5);

final _buttonShape =
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));

BorderSide _buttonSide(Set<WidgetState> states) => BorderSide(
      color: CafeColors.coffee.withValues(
        alpha: states.contains(WidgetState.disabled) ? 0.3 : 1,
      ),
      width: 2,
    );

RoundedRectangleBorder _shape(double radius) => RoundedRectangleBorder(
      side: _outline,
      borderRadius: BorderRadius.circular(radius),
    );

OutlineInputBorder _inputBorder(Color color, double width) =>
    OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color, width: width),
    );

TextTheme _bold(TextTheme theme) {
  TextStyle? bold(TextStyle? style) =>
      style?.copyWith(fontWeight: FontWeight.bold);
  return TextTheme(
    displayLarge: bold(theme.displayLarge),
    displayMedium: bold(theme.displayMedium),
    displaySmall: bold(theme.displaySmall),
    headlineLarge: bold(theme.headlineLarge),
    headlineMedium: bold(theme.headlineMedium),
    headlineSmall: bold(theme.headlineSmall),
    titleLarge: bold(theme.titleLarge),
    titleMedium: bold(theme.titleMedium),
    titleSmall: bold(theme.titleSmall),
    bodyLarge: bold(theme.bodyLarge),
    bodyMedium: bold(theme.bodyMedium),
    bodySmall: bold(theme.bodySmall),
    labelLarge: bold(theme.labelLarge),
    labelMedium: bold(theme.labelMedium),
    labelSmall: bold(theme.labelSmall),
  );
}
