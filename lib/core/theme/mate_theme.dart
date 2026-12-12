import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/servers/server_providers.dart';

/// Exact MATE Dashboard design tokens converted from `static/css/redesign.css`.
@immutable
class MateColors extends ThemeExtension<MateColors> {
  const MateColors({
    required this.bgPage,
    required this.bgSurface,
    required this.bgSurface2,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentSoft,
    required this.accent2,
    required this.danger,
    required this.dangerSoft,
  });

  final Color bgPage;
  final Color bgSurface;
  final Color bgSurface2;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color accent;
  final Color accentSoft;
  final Color accent2;
  final Color danger;
  final Color dangerSoft;

  static const light = MateColors(
    bgPage: Color(0xFFFBF7F2),
    bgSurface: Color(0xFFFEFCF9),
    bgSurface2: Color(0xFFF7F1E9),
    border: Color(0xFFE6E0D9),
    borderStrong: Color(0xFFD3CDC4),
    textPrimary: Color(0xFF2F241E),
    textSecondary: Color(0xFF73665F),
    textTertiary: Color(0xFFA09690),
    accent: Color(0xFF468DE5),
    accentSoft: Color(0xFFD9EAFF),
    accent2: Color(0xFF2E9E52),
    danger: Color(0xFFCB4644),
    dangerSoft: Color(0xFFFFDEDB),
  );

  static const dark = MateColors(
    bgPage: Color(0xFF0D1012),
    bgSurface: Color(0xFF16191B),
    bgSurface2: Color(0xFF202327),
    border: Color(0xFF2A2E33),
    borderStrong: Color(0xFF3B4047),
    textPrimary: Color(0xFFECEFF2),
    textSecondary: Color(0xFFA3A8AE),
    textTertiary: Color(0xFF6A6F74),
    accent: Color(0xFF5FA7FF),
    accentSoft: Color(0xFF1D3451),
    accent2: Color(0xFF5AC576),
    danger: Color(0xFFEF6661),
    dangerSoft: Color(0xFF4D2623),
  );

  @override
  MateColors copyWith({
    Color? bgPage,
    Color? bgSurface,
    Color? bgSurface2,
    Color? border,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? accent,
    Color? accentSoft,
    Color? accent2,
    Color? danger,
    Color? dangerSoft,
  }) {
    return MateColors(
      bgPage: bgPage ?? this.bgPage,
      bgSurface: bgSurface ?? this.bgSurface,
      bgSurface2: bgSurface2 ?? this.bgSurface2,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      accent2: accent2 ?? this.accent2,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
    );
  }

  @override
  MateColors lerp(ThemeExtension<MateColors>? other, double t) {
    if (other is! MateColors) return this;
    return MateColors(
      bgPage: Color.lerp(bgPage, other.bgPage, t)!,
      bgSurface: Color.lerp(bgSurface, other.bgSurface, t)!,
      bgSurface2: Color.lerp(bgSurface2, other.bgSurface2, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accent2: Color.lerp(accent2, other.accent2, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
    );
  }
}

extension MateThemeContext on BuildContext {
  MateColors get mate => Theme.of(this).extension<MateColors>()!;
}

class MateTheme {
  static ThemeData light() => _build(Brightness.light, MateColors.light);
  static ThemeData dark() => _build(Brightness.dark, MateColors.dark);

  static ThemeData _build(Brightness brightness, MateColors c) {
    final isDark = brightness == Brightness.dark;
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: Colors.white,
      primaryContainer: c.accentSoft,
      onPrimaryContainer: isDark ? c.textPrimary : const Color(0xFF133A6E),
      secondary: c.accent2,
      onSecondary: Colors.white,
      secondaryContainer: c.bgSurface2,
      onSecondaryContainer: c.textPrimary,
      error: c.danger,
      onError: Colors.white,
      errorContainer: c.dangerSoft,
      onErrorContainer: isDark ? const Color(0xFFFFD6D4) : const Color(0xFF7D1D1B),
      surface: c.bgPage,
      onSurface: c.textPrimary,
      onSurfaceVariant: c.textSecondary,
      outline: c.borderStrong,
      outlineVariant: c.border,
      surfaceContainerLowest: c.bgSurface,
      surfaceContainerLow: isDark ? c.bgSurface : c.bgSurface2,
      surfaceContainer: c.bgSurface,
      surfaceContainerHigh: c.bgSurface2,
      surfaceContainerHighest: c.bgSurface2,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: c.bgPage,
      dividerColor: c.border,
      extensions: [c],
      cardTheme: CardThemeData(
        color: c.bgSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: c.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.bgSurface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c.accent, width: 1.6),
        ),
        hintStyle: TextStyle(color: c.textTertiary),
        labelStyle: TextStyle(color: c.textSecondary),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.textPrimary,
          side: BorderSide(color: c.borderStrong),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: c.textSecondary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark ? c.bgSurface2 : c.textPrimary,
          borderRadius: BorderRadius.circular(8),
          border: isDark ? Border.all(color: c.borderStrong) : null,
        ),
        textStyle: TextStyle(
          color: isDark ? c.textPrimary : Colors.white,
          fontSize: 12,
        ),
      ),
    );
  }
}

final initialThemeModeProvider = Provider<ThemeMode>((ref) => ThemeMode.system);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final initial = ref.read(initialThemeModeProvider);
    Future.microtask(_load);
    return initial;
  }

  Future<void> _load() async {
    final saved = await ref.read(localSettingsProvider).getThemeMode();
    if (state != saved) {
      state = saved;
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = mode;
    await ref.read(localSettingsProvider).setThemeMode(mode);
  }

  Future<void> cycle() async {
    final next = switch (state) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    await setThemeMode(next);
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);
