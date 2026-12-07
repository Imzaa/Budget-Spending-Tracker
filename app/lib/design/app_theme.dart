import 'package:material_ui/material_ui.dart';

abstract final class AppColors {
  static const ink = Color(0xFF19251F);
  static const canvas = Color(0xFFF6F7F2);
  static const lime = Color(0xFFC4F279);
  static const green = Color(0xFF497643);
  static const muted = Color(0xFF768078);
  static const line = Color(0xFFE5E9E1);
  static const lavender = Color(0xFFECE6FA);
  static const peach = Color(0xFFFFE9DA);
}

ThemeData buildAppTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.green,
        brightness: Brightness.light,
      ).copyWith(
        primary: AppColors.ink,
        onPrimary: Colors.white,
        secondary: AppColors.green,
        onSecondary: Colors.white,
        secondaryContainer: AppColors.lime,
        onSecondaryContainer: AppColors.ink,
        tertiaryContainer: AppColors.lavender,
        onTertiaryContainer: const Color(0xFF584475),
        surface: Colors.white,
        onSurface: AppColors.ink,
        onSurfaceVariant: AppColors.muted,
        surfaceContainerLow: AppColors.canvas,
        surfaceContainer: const Color(0xFFEEF1E9),
        surfaceContainerHighest: const Color(0xFFE6EBDD),
        outline: const Color(0xFFB6C0B2),
        outlineVariant: AppColors.line,
        error: const Color(0xFFBA4A4A),
      );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Manrope',
  );
  final text = base.textTheme
      .copyWith(
        headlineLarge: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 38,
          fontWeight: FontWeight.w800,
          letterSpacing: -1.6,
          height: 1.15,
        ),
        headlineMedium: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 30,
          fontWeight: FontWeight.w800,
          letterSpacing: -1.1,
          height: 1.2,
        ),
        headlineSmall: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 25,
          fontWeight: FontWeight.w800,
          letterSpacing: -.8,
        ),
        titleLarge: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 21,
          fontWeight: FontWeight.w800,
          letterSpacing: -.5,
        ),
        titleMedium: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 16,
          fontWeight: FontWeight.w700,
          letterSpacing: -.3,
        ),
        titleSmall: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
        bodyLarge: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 15,
          fontWeight: FontWeight.w500,
          height: 1.6,
        ),
        bodyMedium: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 13,
          fontWeight: FontWeight.w500,
          height: 1.55,
        ),
        bodySmall: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 11,
          fontWeight: FontWeight.w500,
          height: 1.5,
          color: AppColors.muted,
        ),
        labelLarge: const TextStyle(
          fontFamily: 'Manrope',
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      )
      .apply(bodyColor: AppColors.ink, displayColor: AppColors.ink);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(17));
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.canvas,
    textTheme: text,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.canvas,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 76,
      titleSpacing: 24,
      titleTextStyle: TextStyle(
        fontFamily: 'Manrope',
        fontSize: 25,
        fontWeight: FontWeight.w800,
        color: AppColors.ink,
        letterSpacing: -.9,
      ),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: AppColors.line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 50),
        shape: shape,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: shape,
        side: const BorderSide(color: AppColors.line),
        textStyle: text.labelLarge,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(textStyle: text.labelLarge),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: const Color(0xFFF9FAF6),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 19),
      labelStyle: const TextStyle(color: AppColors.muted, fontSize: 13),
      prefixIconColor: AppColors.muted,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppColors.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppColors.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: AppColors.green, width: 1.5),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 5),
      iconColor: AppColors.green,
      titleTextStyle: TextStyle(
        fontFamily: 'Manrope',
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: AppColors.ink,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: 'Manrope',
        fontSize: 11,
        color: AppColors.muted,
        height: 1.5,
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: Colors.white,
      selectedColor: AppColors.lime,
      side: const BorderSide(color: AppColors.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      labelStyle: text.labelMedium?.copyWith(fontWeight: FontWeight.w700),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
    ),
    dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: AppColors.green,
      linearTrackColor: AppColors.line,
      borderRadius: BorderRadius.circular(12),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: AppColors.ink,
      unselectedLabelColor: AppColors.muted,
      labelStyle: text.labelLarge,
      dividerColor: AppColors.line,
      indicatorSize: TabBarIndicatorSize.tab,
      indicator: const UnderlineTabIndicator(
        borderSide: BorderSide(color: AppColors.green, width: 3),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.ink,
      shape: shape,
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: AppColors.lime,
      foregroundColor: AppColors.ink,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
  );
}
