import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/theme/appearance.dart';
import 'package:ogram/theme/ogram_theme.dart';
import 'package:ogram/theme/palette.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _lum(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Color over(Color top, Color bottom) => Color.alphaBlend(top, bottom);

void main() {
  test('the palettes are the mockups\'', () {
    expect(Palette.light.page, const Color(0xFFF9FAFB));
    expect(Palette.light.accent, const Color(0xFF1D6FE0));
    expect(Palette.light.bar, const Color(0xEBFFFFFF));
    expect(Palette.light.badge, const Color(0xA8111827));
    expect(Palette.dark.page, const Color(0xFF0F0133));
    expect(Palette.dark.raised, const Color(0xFF1A044C));
    expect(Palette.dark.line, const Color(0xFF2D1B6B));
    expect(Palette.dark.muted, const Color(0xFFA7A3C9));
    expect(Palette.dark.bar, const Color(0xE61A044C));
    expect(Palette.dark.barLine, const Color(0x8C6B4FD8));
    expect(Palette.dark.onAccent, const Color(0xFF0F0133));
    expect(Palette.oled.page, const Color(0xFF000000));
    expect(Palette.oled.raised, const Color(0xFF0E0820));
    expect(Palette.oled.muted, const Color(0xFF9A96BD));
    expect(Palette.oled.bar, const Color(0xF00E0820));
    expect(Palette.oled.badge, const Color(0xB8000000));
  });

  for (final p in Palette.all) {
    test('contrast in ${p.name}', () {
      for (final ground in [p.page, p.raised]) {
        expect(
          contrast(p.ink, ground),
          greaterThanOrEqualTo(4.5),
          reason: 'ink',
        );
        expect(
          contrast(p.muted, ground),
          greaterThanOrEqualTo(4.5),
          reason: 'muted text',
        );
      }
      final bar = over(p.bar, p.page);
      expect(
        contrast(p.accent, bar),
        greaterThanOrEqualTo(3),
        reason: 'active tab',
      );
      expect(
        contrast(p.muted, bar),
        greaterThanOrEqualTo(3),
        reason: 'inactive tab',
      );
      final badge = over(p.badge, const Color(0xFF808080));
      expect(
        contrast(const Color(0xFFFFFFFF), badge),
        greaterThanOrEqualTo(3),
        reason: 'badge glyph',
      );
      expect(
        contrast(p.onAccent, p.accent),
        greaterThanOrEqualTo(4.5),
        reason: 'text on accent',
      );
    });
  }

  test('the lockup follows the theme', () {
    expect(
      lockupAsset(Palette.light),
      'assets/brand/ogram-lockup-dark-text-600w.png',
    );
    expect(
      lockupAsset(Palette.dark),
      'assets/brand/ogram-lockup-light-text-600w.png',
    );
    expect(
      lockupAsset(Palette.oled),
      'assets/brand/ogram-lockup-light-text-600w.png',
    );
  });

  test('the theme carries the palette, Poppins and a 64 dp bar', () {
    final t = ogramTheme(Palette.oled);
    expect(t.extension<Palette>(), Palette.oled);
    expect(t.scaffoldBackgroundColor, Palette.oled.page);
    expect(t.textTheme.bodyMedium!.fontFamily, 'Poppins');
    expect(t.textTheme.bodyMedium!.fontSize, 14);
    expect(t.navigationBarTheme.height, 64);
    expect(t.brightness, Brightness.dark);
    expect(ogramTheme(Palette.light).brightness, Brightness.light);
  });

  test('the appearance is saved', () async {
    SharedPreferences.setMockInitialValues({});
    final a = await AppearanceSetting.load();
    expect(a.value, Appearance.system);
    await a.set(Appearance.oled);
    final again = await AppearanceSetting.load();
    expect(again.value, Appearance.oled);
  });

  test('system follows the platform, and never picks OLED', () {
    expect(paletteFor(Appearance.system, Brightness.dark), Palette.dark);
    expect(paletteFor(Appearance.system, Brightness.light), Palette.light);
    expect(paletteFor(Appearance.oled, Brightness.light), Palette.oled);
    expect(paletteFor(Appearance.light, Brightness.dark), Palette.light);
  });
}
