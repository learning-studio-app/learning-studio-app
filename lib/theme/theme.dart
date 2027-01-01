import 'package:material_ui/material_ui.dart';

/// Colour tokens of UX §9.2.
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.paper,
    required this.surface,
    required this.sunken,
    required this.rule,
    required this.ruleStrong,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.accent,
    required this.onAccent,
    required this.accentTint,
    required this.mark,
    required this.markTint,
    required this.success,
    required this.sevMinor,
    required this.sevModerate,
    required this.sevSevere,
    required this.stretch,
  });

  final Color paper, surface, sunken, rule, ruleStrong, ink, ink2, ink3;
  final Color accent, onAccent, accentTint, mark, markTint, success;
  final Color sevMinor, sevModerate, sevSevere, stretch;

  static const light = AppColors(
    paper: Color(0xFFFAF8F3),
    surface: Color(0xFFFFFFFF),
    sunken: Color(0xFFF1EEE6),
    rule: Color(0xFFDDD8CC),
    ruleStrong: Color(0xFF8C877B),
    ink: Color(0xFF1A1916),
    ink2: Color(0xFF45423B),
    ink3: Color(0xFF66625A),
    accent: Color(0xFF0B5D54),
    onAccent: Color(0xFFFFFFFF),
    accentTint: Color(0xFFDCEDE9),
    mark: Color(0xFF8A5200),
    markTint: Color(0xFFF6E9D2),
    success: Color(0xFF1E6B3A),
    sevMinor: Color(0xFF6B5E2E),
    sevModerate: Color(0xFF9A4A0A),
    sevSevere: Color(0xFFA1241F),
    stretch: Color(0xFF3B4BA0),
  );

  static const dark = AppColors(
    paper: Color(0xFF15171A),
    surface: Color(0xFF1B1E22),
    sunken: Color(0xFF101214),
    rule: Color(0xFF2E3338),
    ruleStrong: Color(0xFF737A82),
    ink: Color(0xFFE8E5DE),
    ink2: Color(0xFFC4C0B7),
    ink3: Color(0xFF9A968D),
    accent: Color(0xFF6FC7B4),
    onAccent: Color(0xFF0A1F1C),
    accentTint: Color(0xFF17332F),
    mark: Color(0xFFE0B15A),
    markTint: Color(0xFF33290F),
    success: Color(0xFF7FCB95),
    sevMinor: Color(0xFFCDBB72),
    sevModerate: Color(0xFFF0A063),
    sevSevere: Color(0xFFF28B82),
    stretch: Color(0xFFA5B4FF),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

const serifFamily = 'Noto Serif';
const uiFamily = 'IBM Plex Sans';
const monoFamily = 'JuliaMono';
const mathFamily = 'STIX Two Math';

const serifFallback = [mathFamily, monoFamily];
const uiFallback = [serifFamily, mathFamily, monoFamily];

/// Variable fonts ignore [FontWeight] alone, so the weight axis is set too.
TextStyle weighted(TextStyle style, FontWeight weight) => style.copyWith(
  fontWeight: weight,
  fontVariations: style.fontFamily == monoFamily
      ? null
      : [FontVariation('wght', weight.value.toDouble())],
);

TextStyle _style(
  String family,
  double size,
  double line,
  FontWeight weight,
  Color color,
) => weighted(
  TextStyle(
    fontFamily: family,
    fontFamilyFallback: switch (family) {
      serifFamily => serifFallback,
      uiFamily => uiFallback,
      _ => const [mathFamily],
    },
    fontSize: size,
    height: line / size,
    color: color,
    letterSpacing: 0,
    leadingDistribution: TextLeadingDistribution.even,
  ),
  weight,
);

/// Text styles of UX §9.1 for one window class and reading size.
class AppText {
  AppText(
    this.c, {
    required this.compact,
    required int readingStep,
    this.panel = false,
  }) : r =
           (panel
               ? 16
               : compact
               ? 17
               : 18) +
           const [-2.0, -1.0, 0.0, 2.0, 4.0][readingStep.clamp(0, 4)];

  final AppColors c;
  final bool compact;
  final double r;

  /// In the teacher panel everything is sans, cards included.
  final bool panel;
  String get _reading => panel ? uiFamily : serifFamily;

  TextStyle get display => _style(
    serifFamily,
    compact ? 24 : 28,
    compact ? 30 : 34,
    FontWeight.w600,
    c.ink,
  );
  TextStyle get stepTitle => _style(
    serifFamily,
    compact ? 22 : 24,
    compact ? 28 : 30,
    FontWeight.w600,
    c.ink,
  );
  TextStyle get heading =>
      _style(_reading, r + 2, (r + 2) * 1.35, FontWeight.w600, c.ink);
  TextStyle get body => _style(_reading, r, r * 1.6, FontWeight.w400, c.ink);
  TextStyle get bodySmall =>
      _style(_reading, r - 1, (r - 1) * 1.5, FontWeight.w400, c.ink);
  TextStyle get label => _style(uiFamily, 14, 20, FontWeight.w500, c.ink);
  TextStyle get small => _style(uiFamily, 12, 16, FontWeight.w500, c.ink3);
  TextStyle get button => _style(uiFamily, 15, 20, FontWeight.w600, c.ink);
  TextStyle get meta => _style(monoFamily, 12, 16, FontWeight.w400, c.ink3);
  TextStyle get code => _style(
    monoFamily,
    compact ? 13 : 14,
    compact ? 20 : 22,
    FontWeight.w400,
    c.ink,
  );
}

ThemeData buildTheme(Brightness brightness) {
  final c = brightness == Brightness.light ? AppColors.light : AppColors.dark;
  final base = _style(uiFamily, 14, 20, FontWeight.w500, c.ink);
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: color, width: width),
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    extensions: [c],
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.onAccent,
      secondary: c.accent,
      onSecondary: c.onAccent,
      error: c.sevSevere,
      onError: c.paper,
      surface: c.paper,
      onSurface: c.ink,
      onSurfaceVariant: c.ink2,
      outline: c.ruleStrong,
      outlineVariant: c.rule,
      surfaceTint: Colors.transparent,
      primaryContainer: c.accentTint,
      onPrimaryContainer: c.ink,
      secondaryContainer: c.accentTint,
      onSecondaryContainer: c.ink,
      surfaceContainerHighest: c.sunken,
      surfaceContainerHigh: c.surface,
      surfaceContainer: c.surface,
      surfaceContainerLow: c.surface,
    ),
    scaffoldBackgroundColor: c.paper,
    canvasColor: c.paper,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    splashColor: Colors.transparent,
    hoverColor: c.sunken,
    dividerTheme: DividerThemeData(color: c.rule, space: 1, thickness: 1),
    fontFamily: uiFamily,
    textTheme: TextTheme(
      bodyLarge: base,
      bodyMedium: base,
      bodySmall: base,
      labelLarge: base,
      labelMedium: base,
      titleMedium: base,
      titleLarge: weighted(base.copyWith(fontSize: 18), FontWeight.w600),
    ),
    iconTheme: IconThemeData(color: c.ink2, size: 24),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.accent,
      selectionColor: c.accentTint,
      selectionHandleColor: c.accent,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: c.surface,
      hintStyle: base.copyWith(color: c.ink3),
      labelStyle: base.copyWith(color: c.ink3),
      counterStyle: base.copyWith(color: c.ink3, fontSize: 12),
      contentPadding: const EdgeInsets.all(12),
      border: border(c.ruleStrong),
      enabledBorder: border(c.ruleStrong),
      focusedBorder: border(c.accent, 2),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.accent,
      linearTrackColor: c.rule,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: c.ink,
        borderRadius: BorderRadius.circular(4),
      ),
      textStyle: base.copyWith(color: c.paper, fontSize: 12),
      waitDuration: const Duration(milliseconds: 400),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.ink,
      contentTextStyle: base.copyWith(color: c.paper),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: c.rule),
        borderRadius: BorderRadius.circular(4),
      ),
    ),
  );
}
