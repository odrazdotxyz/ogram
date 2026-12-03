import 'package:flutter/material.dart';

import 'appearance.dart';
import 'palette.dart';

/// The lockup for the theme: dark text on Light, light text on Dark and OLED.
String lockupAsset(Palette p) => p.brightness == Brightness.light
    ? 'assets/brand/ogram-lockup-dark-text-600w.png'
    : 'assets/brand/ogram-lockup-light-text-600w.png';

/// The palette for an appearance: System follows the platform (Dark when it is
/// dark; OLED only when chosen).
Palette paletteFor(Appearance a, Brightness platform) => switch (a) {
  Appearance.light => Palette.light,
  Appearance.dark => Palette.dark,
  Appearance.oled => Palette.oled,
  Appearance.system =>
    platform == Brightness.dark ? Palette.dark : Palette.light,
};

/// The app's ThemeData for a palette: Poppins, 14 sp body text, the 64 dp
/// bottom bar of option A.
ThemeData ogramTheme(Palette p) {
  final scheme = ColorScheme(
    brightness: p.brightness,
    primary: p.accent,
    onPrimary: p.onAccent,
    secondary: p.accent,
    onSecondary: p.onAccent,
    error: const Color(0xFFDC2626),
    onError: const Color(0xFFFFFFFF),
    surface: p.page,
    onSurface: p.ink,
    surfaceContainerLowest: p.page,
    surfaceContainerLow: p.raised,
    surfaceContainer: p.raised,
    surfaceContainerHigh: p.raised,
    surfaceContainerHighest: p.raised,
    onSurfaceVariant: p.muted,
    outline: p.line,
    outlineVariant: p.line,
  );
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: 'Poppins',
  );
  final text = base.textTheme
      .apply(fontFamily: 'Poppins', bodyColor: p.ink, displayColor: p.ink)
      .copyWith(
        bodyMedium: base.textTheme.bodyMedium!.copyWith(
          fontSize: 14,
          fontFamily: 'Poppins',
          color: p.ink,
        ),
      );
  return base.copyWith(
    scaffoldBackgroundColor: p.page,
    textTheme: text,
    dividerColor: p.line,
    iconTheme: IconThemeData(color: p.ink, size: 24),
    appBarTheme: AppBarTheme(
      backgroundColor: p.page,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 64,
      backgroundColor: p.bar,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? p.accent : p.muted,
          size: 24,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontFamily: 'Poppins',
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w400,
          color: s.contains(WidgetState.selected) ? p.accent : p.muted,
        ),
      ),
    ),
    extensions: [p],
  );
}
