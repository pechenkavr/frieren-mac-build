import 'package:flutter/material.dart';

/// Monochrome Obsidian OLED (#000000 / #FFFFFF) theme with refined Titanium/Champagne/Crimson
/// architectural state accents (zero cheap neon or blue slop).
@immutable
class FrierenThemeTokens extends ThemeExtension<FrierenThemeTokens> {
  final Color staffGold; // Warm Champagne Titanium for connecting / scanning
  final Color rubyGem;
  final Color manaViolet; // Stark Pure White (#FFFFFF) primary accent
  final Color shieldTeal; // Crisp Platinum White (#F2F2F6) for active shield surfaces
  final Color livePulse; // Restrained surgical green LED dot ONLY for tiny live indicators
  final Color mimicCrimson; // Editorial Swiss Crimson for errors
  final Color cardBorder;
  final Color subtleSurface;
  final Color mutedText;
  final List<Color> heroGradient;

  const FrierenThemeTokens({
    required this.staffGold,
    required this.rubyGem,
    required this.manaViolet,
    required this.shieldTeal,
    required this.livePulse,
    required this.mimicCrimson,
    required this.cardBorder,
    required this.subtleSurface,
    required this.mutedText,
    required this.heroGradient,
  });

  /// Single unified Dark OLED Monochrome palette.
  static const dark = FrierenThemeTokens(
    staffGold: Color(0xFFD6C7B2), // Champagne Titanium
    rubyGem: Color(0xFFE53945),
    manaViolet: Color(0xFFFFFFFF), // Stark White
    shieldTeal: Color(0xFFFFFFFF), // Stark Platinum White when connected
    livePulse: Color(0xFF47C983), // Restrained sage-emerald ONLY for tiny 6px status dots
    mimicCrimson: Color(0xFFE53945), // Swiss Crimson
    cardBorder: Color(0xFF2B2B2B),
    subtleSurface: Color(0xFF141414),
    mutedText: Color(0xFF949494),
    heroGradient: [Color(0xFF0E0E0E), Color(0xFF000000)],
  );

  @override
  FrierenThemeTokens copyWith({
    Color? staffGold,
    Color? rubyGem,
    Color? manaViolet,
    Color? shieldTeal,
    Color? livePulse,
    Color? mimicCrimson,
    Color? cardBorder,
    Color? subtleSurface,
    Color? mutedText,
    List<Color>? heroGradient,
  }) {
    return FrierenThemeTokens(
      staffGold: staffGold ?? this.staffGold,
      rubyGem: rubyGem ?? this.rubyGem,
      manaViolet: manaViolet ?? this.manaViolet,
      shieldTeal: shieldTeal ?? this.shieldTeal,
      livePulse: livePulse ?? this.livePulse,
      mimicCrimson: mimicCrimson ?? this.mimicCrimson,
      cardBorder: cardBorder ?? this.cardBorder,
      subtleSurface: subtleSurface ?? this.subtleSurface,
      mutedText: mutedText ?? this.mutedText,
      heroGradient: heroGradient ?? this.heroGradient,
    );
  }

  @override
  FrierenThemeTokens lerp(ThemeExtension<FrierenThemeTokens>? other, double t) {
    if (other is! FrierenThemeTokens) return this;
    return FrierenThemeTokens(
      staffGold: Color.lerp(staffGold, other.staffGold, t)!,
      rubyGem: Color.lerp(rubyGem, other.rubyGem, t)!,
      manaViolet: Color.lerp(manaViolet, other.manaViolet, t)!,
      shieldTeal: Color.lerp(shieldTeal, other.shieldTeal, t)!,
      livePulse: Color.lerp(livePulse, other.livePulse, t)!,
      mimicCrimson: Color.lerp(mimicCrimson, other.mimicCrimson, t)!,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t)!,
      subtleSurface: Color.lerp(subtleSurface, other.subtleSurface, t)!,
      mutedText: Color.lerp(mutedText, other.mutedText, t)!,
      heroGradient: [
        Color.lerp(heroGradient[0], other.heroGradient[0], t)!,
        Color.lerp(heroGradient[1], other.heroGradient[1], t)!,
      ],
    );
  }
}

class FrierenTheme {
  static ThemeData dark() {
    const tokens = FrierenThemeTokens.dark;
    const scaffoldBg = Color(0xFF000000);
    const barBg = Color(0xFF060606);
    const cardBg = Color(0xFF0D0D0D);
    const fgPrimary = Color(0xFFFFFFFF);
    const fgSecondary = Color(0xFFC8C8C8);

    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFFFFFFF),
      onPrimary: Color(0xFF000000),
      secondary: Color(0xFFD6C7B2),
      onSecondary: Color(0xFF000000),
      tertiary: Color(0xFFFFFFFF),
      onTertiary: Color(0xFF000000),
      error: Color(0xFFE53945),
      onError: Colors.white,
      surface: cardBg,
      onSurface: fgPrimary,
      surfaceContainerHighest: Color(0xFF141414),
      surfaceContainerHigh: cardBg,
      surfaceContainer: cardBg,
      surfaceContainerLow: barBg,
      outline: Color(0xFF2B2B2B),
      outlineVariant: Color(0xFF2B2B2B),
    );

    final borderShape14 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
    );
    final popupShape14 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.26)),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      canvasColor: cardBg,
      cardColor: cardBg,
      hoverColor: fgPrimary.withValues(alpha: 0.08),
      splashColor: fgPrimary.withValues(alpha: 0.12),
      highlightColor: fgPrimary.withValues(alpha: 0.06),
      focusColor: Colors.transparent,
      extensions: const [tokens],
      dividerColor: tokens.cardBorder,
      dividerTheme: DividerThemeData(
        color: tokens.cardBorder,
        thickness: 1,
        space: 1,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: barBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: fgPrimary,
          fontSize: 16.5,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
        iconTheme: IconThemeData(color: fgPrimary, size: 20),
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: borderShape14,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: tokens.mutedText,
          hoverColor: fgPrimary.withValues(alpha: 0.12),
          highlightColor: fgPrimary.withValues(alpha: 0.16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      expansionTileTheme: ExpansionTileThemeData(
        iconColor: tokens.mutedText,
        collapsedIconColor: tokens.mutedText,
        shape: const Border(),
        collapsedShape: const Border(),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineWidth: const WidgetStatePropertyAll(0),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const Color(0xFF000000);
          }
          return tokens.mutedText;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return fgPrimary;
          }
          return tokens.subtleSurface;
        }),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: popupShape14,
        titleTextStyle: const TextStyle(
          color: fgPrimary,
          fontSize: 15.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
        contentTextStyle: const TextStyle(
          color: fgSecondary,
          fontSize: 13,
          height: 1.45,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: const Color(0xFF101010),
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shadowColor: Colors.black.withValues(alpha: 0.85),
        shape: popupShape14,
        menuPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        textStyle: const TextStyle(
          color: fgPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: const WidgetStatePropertyAll(Color(0xFF101010)),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(8),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          ),
          side: WidgetStatePropertyAll(
            BorderSide(color: Colors.white.withValues(alpha: 0.26)),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: MenuItemButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: const WidgetStatePropertyAll(Color(0xFF101010)),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(8),
          side: WidgetStatePropertyAll(
            BorderSide(color: Colors.white.withValues(alpha: 0.26)),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF141414),
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
        ),
        elevation: 4,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF141414),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
        ),
        textStyle: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          backgroundColor: fgPrimary,
          foregroundColor: const Color(0xFF000000),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          minimumSize: const Size(0, 38),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: fgPrimary,
          backgroundColor: const Color(0xCC0D0D0D),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          minimumSize: const Size(0, 38),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: fgPrimary,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: const Size(0, 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: tokens.cardBorder)),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return fgPrimary.withValues(alpha: 0.16);
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return fgPrimary;
            }
            return fgSecondary;
          }),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: tokens.cardBorder,
        indicatorColor: fgPrimary,
        labelColor: fgPrimary,
        unselectedLabelColor: tokens.mutedText,
        labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        unselectedLabelStyle:
            const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.subtleSurface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: tokens.cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: tokens.cardBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: fgPrimary, width: 1.4),
        ),
      ),
    );
  }
}
