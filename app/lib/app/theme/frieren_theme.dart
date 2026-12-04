import 'package:flutter/material.dart';

/// Refined, utilitarian Light & Dark themes inspired by Happ + Sousou no Frieren.
@immutable
class FrierenThemeTokens extends ThemeExtension<FrierenThemeTokens> {
  final Color staffGold;
  final Color rubyGem;
  final Color manaViolet;
  final Color shieldTeal;
  final Color mimicCrimson;
  final Color cardBorder;
  final Color subtleSurface;
  final Color mutedText;
  final List<Color> heroGradient;

  const FrierenThemeTokens({
    required this.staffGold,
    required this.rubyGem,
    required this.manaViolet,
    required this.shieldTeal,
    required this.mimicCrimson,
    required this.cardBorder,
    required this.subtleSurface,
    required this.mutedText,
    required this.heroGradient,
  });

  static const light = FrierenThemeTokens(
    staffGold: Color(0xFFB88028),
    rubyGem: Color(0xFFC93B54),
    manaViolet: Color(0xFF4D62D6),
    shieldTeal: Color(0xFF0D9488),
    mimicCrimson: Color(0xFFDC3545),
    cardBorder: Color(0xFFDFE3EC),
    subtleSurface: Color(0xFFEEF1F6),
    mutedText: Color(0xFF5E687A),
    heroGradient: [Color(0xFFFFFFFF), Color(0xFFF6F8FB)],
  );

  static const dark = FrierenThemeTokens(
    staffGold: Color(0xFFE5B567),
    rubyGem: Color(0xFFF25F74),
    manaViolet: Color(0xFF7C93FF),
    shieldTeal: Color(0xFF2DD4BF),
    mimicCrimson: Color(0xFFF25F74),
    cardBorder: Color(0xFF242A36),
    subtleSurface: Color(0xFF181C24),
    mutedText: Color(0xFF8C95A6),
    heroGradient: [Color(0xFF13161D), Color(0xFF161A23)],
  );

  @override
  FrierenThemeTokens copyWith({
    Color? staffGold,
    Color? rubyGem,
    Color? manaViolet,
    Color? shieldTeal,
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
  static ThemeData light() => _build(
        brightness: Brightness.light,
        tokens: FrierenThemeTokens.light,
        scaffoldBg: const Color(0xFFF3F5F8),
        barBg: const Color(0xFFFFFFFF),
        cardBg: const Color(0xFFFFFFFF),
        fgPrimary: const Color(0xFF14171F),
        fgSecondary: const Color(0xFF475164),
        navIndicatorAlpha: 0.12,
      );

  static ThemeData dark() => _build(
        brightness: Brightness.dark,
        tokens: FrierenThemeTokens.dark,
        scaffoldBg: const Color(0xFF0B0D11),
        barBg: const Color(0xFF11141B),
        cardBg: const Color(0xFF13161D),
        fgPrimary: const Color(0xFFEAECEF),
        fgSecondary: const Color(0xFFB4BCCB),
        navIndicatorAlpha: 0.16,
      );

  static ThemeData _build({
    required Brightness brightness,
    required FrierenThemeTokens tokens,
    required Color scaffoldBg,
    required Color barBg,
    required Color cardBg,
    required Color fgPrimary,
    required Color fgSecondary,
    required double navIndicatorAlpha,
  }) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: tokens.manaViolet,
      brightness: brightness,
      primary: tokens.manaViolet,
      onPrimary: isDark ? const Color(0xFF0D111A) : Colors.white,
      secondary: tokens.staffGold,
      tertiary: tokens.shieldTeal,
      error: tokens.mimicCrimson,
      surface: cardBg,
      onSurface: fgPrimary,
      surfaceContainerHighest: tokens.subtleSurface,
      surfaceContainerHigh: cardBg,
      surfaceContainer: cardBg,
      surfaceContainerLow: barBg,
      outline: tokens.cardBorder,
      outlineVariant: tokens.cardBorder,
    );

    final borderShape10 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: tokens.cardBorder),
    );
    final borderShape12 = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: tokens.cardBorder),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      canvasColor: cardBg,
      cardColor: cardBg,
      hoverColor: tokens.manaViolet.withValues(alpha: isDark ? 0.08 : 0.05),
      extensions: [tokens],
      dividerColor: tokens.cardBorder,
      dividerTheme: DividerThemeData(
        color: tokens.cardBorder,
        thickness: 1,
        space: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: barBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: fgPrimary,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
        iconTheme: IconThemeData(color: fgPrimary, size: 20),
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: borderShape12,
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: tokens.mutedText,
          hoverColor: tokens.manaViolet.withValues(alpha: isDark ? 0.14 : 0.10),
          highlightColor: tokens.manaViolet.withValues(alpha: 0.20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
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
            return Colors.white;
          }
          return tokens.mutedText;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tokens.manaViolet;
          }
          return tokens.subtleSurface;
        }),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: borderShape12,
        titleTextStyle: TextStyle(
          color: fgPrimary,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: TextStyle(
          color: fgSecondary,
          fontSize: 13,
          height: 1.4,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.55 : 0.12),
        shape: borderShape10,
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
        textStyle: TextStyle(
          color: fgPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(cardBg),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(4),
          side: WidgetStatePropertyAll(BorderSide(color: tokens.cardBorder)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          side: BorderSide(color: tokens.cardBorder),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? tokens.subtleSurface : const Color(0xFF1A1F2B),
        contentTextStyle: const TextStyle(
          color: Color(0xFFEAECEF),
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: isDark ? tokens.cardBorder : const Color(0xFF2B3242),
          ),
        ),
        elevation: 2,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark ? tokens.subtleSurface : const Color(0xFF1A1F2B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: tokens.cardBorder),
        ),
        textStyle: const TextStyle(
          color: Color(0xFFEAECEF),
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          minimumSize: const Size(0, 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          minimumSize: const Size(0, 36),
          side: BorderSide(color: tokens.cardBorder),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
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
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: tokens.cardBorder)),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return tokens.manaViolet.withValues(alpha: isDark ? 0.20 : 0.12);
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return tokens.manaViolet;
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
        indicatorColor: tokens.manaViolet,
        labelColor: fgPrimary,
        unselectedLabelColor: tokens.mutedText,
        labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        unselectedLabelStyle:
            const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: barBg,
        surfaceTintColor: Colors.transparent,
        height: 64,
        indicatorColor: tokens.manaViolet.withValues(alpha: navIndicatorAlpha),
        labelTextStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: barBg,
        indicatorColor: tokens.manaViolet.withValues(alpha: navIndicatorAlpha),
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
          borderSide: BorderSide(color: tokens.manaViolet),
        ),
      ),
    );
  }
}
