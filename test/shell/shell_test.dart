import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/theme/ogram_theme.dart';
import 'package:ogram/theme/palette.dart';

import '../helpers.dart';

void main() {
  for (final a in themes) {
    group(a.name, () {
      testWidgets('bottom bar option A', (tester) async {
        await pumpApp(tester, appearance: a);
        final p = paletteFor(a, Brightness.light);
        expect(tester.getSize(find.byType(NavigationBar)).height, 64);
        for (final label in ['Photos', 'Library', 'Archive']) {
          expect(
            find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text(label),
            ),
            findsOneWidget,
          );
        }
        final photosLabel = tester.widget<Text>(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('Photos'),
          ),
        );
        final style = DefaultTextStyle.of(
          tester.element(find.text('Photos').last),
        ).style.merge(photosLabel.style);
        expect(style.color, p.accent);
        expect(
          Theme.of(
            tester.element(find.byType(NavigationBar)),
          ).extension<Palette>(),
          p,
        );
      });

      testWidgets('every control has a label and a 48 dp target', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpApp(tester, appearance: a);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });

      testWidgets('large text does not overflow', (tester) async {
        await pumpApp(tester, appearance: a, textScale: 2.0);
        for (final tab in ['Library', 'Archive', 'Photos']) {
          await tester.tap(
            find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text(tab),
            ),
          );
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('the top bar has the lockup and the gear', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester);
    expect(find.bySemanticsLabel('ogram'), findsWidgets);
    expect(find.bySemanticsLabel('Settings'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsWidgets);
    handle.dispose();
  });

  testWidgets('tabs keep their state', (tester) async {
    await pumpApp(tester);
    State tabState() =>
        tester.state(find.byKey(const Key('tab-Photos'), skipOffstage: false));
    final before = tabState();
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(find.textContaining('later version'), findsOneWidget);
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
    expect(
      identical(tabState(), before),
      isTrue,
      reason: 'the Photos tab was rebuilt from scratch',
    );
  });
}
