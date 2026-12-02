import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/app.dart';
import 'package:ogram/services.dart';
import 'package:ogram/theme/appearance.dart';

/// The three themes every screen is tested in.
const themes = [Appearance.light, Appearance.dark, Appearance.oled];

/// Pumps the app with fake services in a phone-sized window (390 × 844).
Future<Services> pumpApp(
  WidgetTester tester, {
  Appearance appearance = Appearance.dark,
  Services? services,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(390, 844) * 3;
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final s = services ?? Services.fake(appearance: appearance);
  await tester.pumpWidget(OgramApp(services: s));
  await tester.pumpAndSettle();
  return s;
}
