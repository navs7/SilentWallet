import 'package:flutter/material.dart';

/// The app's typeface: Inter, bundled in assets/fonts (works fully offline).
const kFontFamily = 'Inter';

/// Digits of equal width, so amounts and totals line up in tidy columns.
const kTabularFigures = [FontFeature.tabularFigures()];

/// A cleaner, modern type scale: Inter with calm weights (regular body,
/// medium labels, semibold titles) and tight tracking on large text.
TextTheme _typography(TextTheme t) {
  TextStyle? s(TextStyle? x, FontWeight w, double letterSpacing) =>
      x?.copyWith(fontWeight: w, letterSpacing: letterSpacing);
  return t.copyWith(
    headlineLarge: s(t.headlineLarge, FontWeight.w600, -0.6),
    headlineMedium: s(t.headlineMedium, FontWeight.w600, -0.5),
    headlineSmall: s(t.headlineSmall, FontWeight.w600, -0.4),
    titleLarge: s(t.titleLarge, FontWeight.w600, -0.3),
    titleMedium: s(t.titleMedium, FontWeight.w600, -0.15),
    titleSmall: s(t.titleSmall, FontWeight.w600, -0.05),
    bodyLarge: s(t.bodyLarge, FontWeight.w400, -0.1),
    bodyMedium: s(t.bodyMedium, FontWeight.w400, -0.05),
    bodySmall: s(t.bodySmall, FontWeight.w400, 0),
    labelLarge: s(t.labelLarge, FontWeight.w500, -0.05),
    labelMedium: s(t.labelMedium, FontWeight.w500, 0),
    labelSmall: s(t.labelSmall, FontWeight.w500, 0.1),
  );
}

/// One colour choice offered on the More page.
class Palette {
  final String name;
  final Color brand, deep, accent, bg, line;
  final Color darkBrand, darkDeep, darkBg, darkCard, darkLine;
  const Palette(
    this.name, {
    required this.brand,
    required this.deep,
    required this.accent,
    required this.bg,
    required this.line,
    required this.darkBrand,
    required this.darkDeep,
    required this.darkBg,
    required this.darkCard,
    required this.darkLine,
  });
}

const kDefaultPalette = 'green';

const palettes = <String, Palette>{
  'green': Palette(
    'Green',
    brand: Color(0xFF2E7D6B),
    deep: Color(0xFF0F4A3E),
    accent: Color(0xFF8EE6C8),
    bg: Color(0xFFF6F8F6),
    line: Color(0xFFE8ECE9),
    darkBrand: Color(0xFF7FD4BC),
    darkDeep: Color(0xFF123F35),
    darkBg: Color(0xFF0F1513),
    darkCard: Color(0xFF18201D),
    darkLine: Color(0xFF242E2A),
  ),
  'indigo': Palette(
    'Indigo',
    brand: Color(0xFF3B55C9),
    deep: Color(0xFF232F6E),
    accent: Color(0xFFA9B8FF),
    bg: Color(0xFFF6F7FB),
    line: Color(0xFFE8EAF3),
    darkBrand: Color(0xFFA9B8FF),
    darkDeep: Color(0xFF242E66),
    darkBg: Color(0xFF10121B),
    darkCard: Color(0xFF191C29),
    darkLine: Color(0xFF262B3C),
  ),
  'charcoal': Palette(
    'Charcoal',
    brand: Color(0xFF262C36),
    deep: Color(0xFF262C36),
    accent: Color(0xFFE3E7EE),
    bg: Color(0xFFF6F6F7),
    line: Color(0xFFE9EAEC),
    darkBrand: Color(0xFFD5DAE3),
    darkDeep: Color(0xFF2A303B),
    darkBg: Color(0xFF111215),
    darkCard: Color(0xFF1A1C20),
    darkLine: Color(0xFF282B31),
  ),
  'terracotta': Palette(
    'Terracotta',
    brand: Color(0xFFB0502A),
    deep: Color(0xFF6D2F17),
    accent: Color(0xFFFFC3A3),
    bg: Color(0xFFFAF7F5),
    line: Color(0xFFF0E8E4),
    darkBrand: Color(0xFFFFB394),
    darkDeep: Color(0xFF5A2815),
    darkBg: Color(0xFF181210),
    darkCard: Color(0xFF231B18),
    darkLine: Color(0xFF332824),
  ),
  'plum': Palette(
    'Plum',
    brand: Color(0xFF7B3F78),
    deep: Color(0xFF4A2349),
    accent: Color(0xFFE9B8E6),
    bg: Color(0xFFF9F6F9),
    line: Color(0xFFEEE7EE),
    darkBrand: Color(0xFFE3AEE0),
    darkDeep: Color(0xFF432042),
    darkBg: Color(0xFF161116),
    darkCard: Color(0xFF201A20),
    darkLine: Color(0xFF2F262F),
  ),
};

/// The colours Material's scheme has no slot for.
class AppColors extends ThemeExtension<AppColors> {
  final Color hero; // the big summary card; text on it is white
  final Color accent; // meter and share bar on that card
  final Color income;
  final Color warning; // a budget that is almost used
  const AppColors({
    required this.hero,
    required this.accent,
    required this.income,
    required this.warning,
  });

  /// Budget states on the hero card, which is dark in every theme.
  static const heroWarning = Color(0xFFFFD27F);
  static const heroOver = Color(0xFFFFB4AB);

  static const fallback = AppColors(
    hero: Color(0xFF0F4A3E),
    accent: Color(0xFF8EE6C8),
    income: Color(0xFF12805C),
    warning: Color(0xFF8A5A00),
  );

  static AppColors of(BuildContext context) =>
      Theme.of(context).extension<AppColors>() ?? fallback;

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) => other == null
      ? this
      : AppColors(
          hero: Color.lerp(hero, other.hero, t)!,
          accent: Color.lerp(accent, other.accent, t)!,
          income: Color.lerp(income, other.income, t)!,
          warning: Color.lerp(warning, other.warning, t)!,
        );
}

ColorScheme _scheme(Brightness b, Palette p) {
  final dark = b == Brightness.dark;
  final brand = dark ? p.darkBrand : p.brand;
  final bg = dark ? p.darkBg : p.bg;
  final card = dark ? p.darkCard : Colors.white;
  final line = dark ? p.darkLine : p.line;
  final ink = dark ? const Color(0xFFE8EFEC) : const Color(0xFF16201D);
  final muted = dark ? const Color(0xFF8FA099) : const Color(0xFF5F6D67);
  final tint = Color.alphaBlend(brand.withValues(alpha: 0.16), card);
  return ColorScheme.fromSeed(seedColor: p.brand, brightness: b).copyWith(
    primary: brand,
    onPrimary: dark ? bg : Colors.white,
    primaryContainer: tint,
    onPrimaryContainer: ink,
    secondaryContainer: tint,
    onSecondaryContainer: ink,
    surface: bg,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: card,
    surfaceContainerLow: card,
    surfaceContainer: card,
    surfaceContainerHigh: dark ? line : card,
    surfaceContainerHighest: line,
    outlineVariant: line,
  );
}

/// Compact Material 3 theme used across the app.
ThemeData buildTheme(Brightness b, [String palette = kDefaultPalette]) {
  final p = palettes[palette] ?? palettes[kDefaultPalette]!;
  final dark = b == Brightness.dark;
  final scheme = _scheme(b, p);
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    extensions: [
      AppColors(
        hero: dark ? p.darkDeep : p.deep,
        accent: p.accent,
        income: dark ? const Color(0xFF63D6A6) : AppColors.fallback.income,
        warning: dark ? const Color(0xFFF2C063) : AppColors.fallback.warning,
      ),
    ],
    fontFamily: kFontFamily,
    visualDensity: VisualDensity.compact,
    appBarTheme: const AppBarTheme(
      toolbarHeight: 46,
      titleTextStyle: TextStyle(
        fontFamily: kFontFamily,
        fontSize: 18,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
    ),
    listTileTheme: const ListTileThemeData(
      dense: true,
      minVerticalPadding: 2,
      contentPadding: EdgeInsets.symmetric(horizontal: 12),
    ),
    cardTheme: CardThemeData(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
    ),
    inputDecorationTheme: const InputDecorationTheme(isDense: true),
    // every menu: the same rounded, outlined card
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black.withValues(alpha: dark ? 0.6 : 0.22),
      elevation: 8,
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      iconColor: scheme.onSurfaceVariant,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    dividerTheme: const DividerThemeData(space: 12),
  );
  return base.copyWith(
    textTheme: _typography(base.textTheme),
    // a title style with no colour paints white, invisible on the light theme
    appBarTheme: base.appBarTheme.copyWith(
      titleTextStyle: base.appBarTheme.titleTextStyle!.copyWith(
        color: base.colorScheme.onSurface,
      ),
    ),
  );
}

/// Slightly smaller text overall (on top of the user's system font size).
Widget compactText(BuildContext context, Widget? child) {
  final mq = MediaQuery.of(context);
  return MediaQuery(
    data: mq.copyWith(
      textScaler: TextScaler.linear(mq.textScaler.scale(1) * 0.92),
    ),
    child: child!,
  );
}
