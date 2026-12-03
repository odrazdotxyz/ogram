import 'package:flutter/material.dart';

/// The colours of one theme, from the approved mockups (themes-v2.html).
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.name,
    required this.brightness,
    required this.page,
    required this.raised,
    required this.line,
    required this.ink,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.bar,
    required this.barLine,
    required this.badge,
    required this.error,
  });

  final String name;
  final Brightness brightness;
  final Color page,
      raised,
      line,
      ink,
      muted,
      accent,
      onAccent,
      bar,
      barLine,
      badge;

  /// Error text: 4.5:1 or more on page and raised.
  final Color error;

  static const light = Palette(
    name: 'Light',
    brightness: Brightness.light,
    page: Color(0xFFF9FAFB),
    raised: Color(0xFFFFFFFF),
    line: Color(0xFFE5E7EB),
    ink: Color(0xFF111827),
    muted: Color(0xFF6B7280),
    accent: Color(0xFF1D6FE0),
    onAccent: Color(0xFFFFFFFF),
    bar: Color(0xEBFFFFFF), // white at 92 %
    barLine: Color(0xFFD9DCE3),
    badge: Color(0xA8111827), // ink at 66 %
    error: Color(0xFFDC2626),
  );

  static const dark = Palette(
    name: 'Dark',
    brightness: Brightness.dark,
    page: Color(0xFF0F0133),
    raised: Color(0xFF1A044C),
    line: Color(0xFF2D1B6B),
    ink: Color(0xFFF9FAFB),
    muted: Color(0xFFA7A3C9),
    accent: Color(0xFF4A9CFF),
    onAccent: Color(0xFF0F0133),
    bar: Color(0xE61A044C), // at 90 %
    barLine: Color(0x8C6B4FD8), // purple at 55 %
    badge: Color(0xB80F0133), // at 72 %
    error: Color(0xFFFCA5A5),
  );

  static const oled = Palette(
    name: 'OLED',
    brightness: Brightness.dark,
    page: Color(0xFF000000),
    raised: Color(0xFF0E0820),
    line: Color(0xFF1D1538),
    ink: Color(0xFFF9FAFB),
    muted: Color(0xFF9A96BD),
    accent: Color(0xFF4A9CFF),
    onAccent: Color(0xFF000000),
    bar: Color(0xF00E0820), // at 94 %
    barLine: Color(0x736B4FD8), // purple at 45 %
    badge: Color(0xB8000000), // black at 72 %
    error: Color(0xFFFCA5A5),
  );

  static const all = [light, dark, oled];

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) =>
      t < 0.5 || other == null ? this : other;
}
