import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// «Apple Fitness» design tokens of the Fitness Formula brand: pure black screens, dense graphite cards without
/// glass, the bright blue Exercise accent and the colors of the activity rings. The only palette of the app.
abstract final class AF {
  // Surfaces.
  static const bg = Color(0xFF000000);
  static const card = Color(0xFF1C1C1E);

  /// Element inside a card, inactive button.
  static const card2 = Color(0xFF2C2C2E);
  static const sep = Color(0xFF38383A);

  // Text.
  static const text = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFF8E8E93);

  /// Placeholders and chevrons.
  static const textTertiary = Color(0xFF5A5A5E);

  /// Feature text of a plan that is not selected (#EBEBF5 at 80%).
  static const textMuted = Color(0xCCEBEBF5);

  // Accent and metrics.
  /// «Exercise»: primary buttons, links, selected elements. Text and icons on it are black ([onAccent]).
  static const exercise = Color(0xFF1FACD8);
  static const exerciseDeep = Color(0xFF0E5E80);
  static const onAccent = Color(0xFF000000);
  static const move = Color(0xFFFFFFFF);
  static const stand = Color(0xFF8EDDF8);
  static const warning = Color(0xFFFF9F0A);
  static const danger = Color(0xFFFF453A);

  // iOS system colors for icon squares in lists.
  static const indigo = Color(0xFF5E5CE6);
  static const blue = Color(0xFF0A84FF);
  static const pink = Color(0xFFFF375F);
  static const purple = Color(0xFFBF5AF2);
  static const green = Color(0xFF30D158);
  static const yellow = Color(0xFFFFD60A);
  static const gray = Color(0xFF8E8E93);

  /// Translucent backing of an icon or chip in the color [c] (12–15%).
  static Color tint(Color c, [double alpha = 0.15]) => c.withValues(alpha: alpha);

  /// Avatar with initials: #1FACD8 → #0E5E80 at 135°.
  static const avatarGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [exercise, exerciseDeep],
  );

  // Geometry.
  /// Content inset from the screen edges.
  static const side = 16.0;

  /// Space between blocks of a screen.
  static const gap = 24.0;
  static const radiusHero = 24.0;
  static const radiusCard = 22.0;
  static const radiusList = 18.0;
  static const radiusIcon = 8.0;

  // Typography (system font: SF Pro on iOS).
  static const largeTitle = TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.6, color: text);
  static const overline = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.2,
    color: textSecondary,
  );
  static const sectionTitle = TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: text);
  static const cardTitle = TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: text);
  static const rowTitle = TextStyle(fontSize: 16, color: text);
  static const rowValue = TextStyle(fontSize: 15, color: textSecondary);
  static const caption = TextStyle(fontSize: 13, color: textSecondary);
  static const link = TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: exercise);

  // Floating tab bar; screens under it reserve [tabBarReserve] plus the bottom safe area.
  static const tabBarHeight = 62.0;
  static const tabBarBottom = 8.0;
  static const tabBarReserve = tabBarHeight + tabBarBottom + 16;
}

ThemeData buildDarkTheme() {
  const scheme = ColorScheme.dark(
    primary: AF.exercise,
    onPrimary: AF.onAccent,
    secondary: AF.stand,
    onSecondary: AF.onAccent,
    surface: AF.card,
    onSurface: AF.text,
    surfaceContainerHighest: AF.card2,
    outline: AF.sep,
    outlineVariant: AF.sep,
    error: AF.danger,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: Brightness.dark);
  final text = base.textTheme.apply(bodyColor: AF.text, displayColor: AF.text);
  final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(99));
  return base.copyWith(
    scaffoldBackgroundColor: AF.bg,
    canvasColor: AF.bg,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.white.withValues(alpha: 0.06),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.iOS: CupertinoPageTransitionsBuilder()},
    ),
    textTheme: text.copyWith(
      displaySmall: text.displaySmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.8),
      headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.6),
      titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyMedium: text.bodyMedium?.copyWith(color: AF.text),
      bodySmall: text.bodySmall?.copyWith(color: AF.textSecondary),
      labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AF.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: AF.text),
      iconTheme: IconThemeData(color: AF.exercise),
    ),
    cardTheme: CardThemeData(
      color: AF.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AF.radiusList)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AF.card,
      hintStyle: const TextStyle(color: AF.textTertiary),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AF.exercise, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AF.danger, width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AF.danger, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      labelStyle: const TextStyle(color: AF.textSecondary),
      floatingLabelStyle: const TextStyle(color: AF.exercise),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AF.exercise,
        foregroundColor: AF.onAccent,
        disabledBackgroundColor: AF.card2,
        disabledForegroundColor: AF.textTertiary,
        minimumSize: const Size.fromHeight(52),
        shape: pill,
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        foregroundColor: AF.text,
        backgroundColor: AF.card2,
        side: BorderSide.none,
        shape: pill,
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AF.exercise,
        minimumSize: const Size(44, 44),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AF.card2,
      contentTextStyle: const TextStyle(color: AF.text),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AF.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AF.radiusCard)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: AF.card2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AF.exercise),
    dividerTheme: const DividerThemeData(color: AF.sep, space: 1, thickness: 1),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AF.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AF.radiusHero))),
    ),
  );
}
