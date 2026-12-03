import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/theme/appearance.dart';
import 'package:ogram/theme/palette.dart';
import 'package:ogram/viewer/format.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../helpers.dart';
import '../photos/fixtures.dart';
import 'fake_video_platform.dart';
import 'viewer_fixtures.dart';

void main() {
  setUp(() => VideoPlayerPlatform.instance = FakeVideoPlatform());

  final p1 = phoneOnly('p1', at(1));
  final b1 = both('b1', '/Photos/2026/b1.jpg', at(2));
  final b2 = TimelineEntry(
    state: EntryState.both,
    phone: asset('b2', at(3)),
    server: file('/Photos/b2.jpg', at(3)),
  );
  final v1 = phoneVideo('v1', at(4));

  Future<void> openInfo(WidgetTester tester, TimelineEntry e) async {
    await tester.tap(tileOf(e));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Info'));
    await tester.pumpAndSettle();
  }

  Finder row(String label) => find.byKey(ValueKey('info:$label'));

  String valueOf(WidgetTester tester, String label) => tester
      .widget<SelectableText>(
        find.descendant(of: row(label), matching: find.byType(SelectableText)),
      )
      .data!;

  test('formatters', () {
    expect(formatTaken(DateTime(2026, 12, 3, 14, 5)), 'Thu 3 Dec 2026, 14:05');
    expect(formatTaken(null), 'Unknown');
    expect(formatSize(3200000), '3.2 MB');
    expect(formatSize(800000), '800 KB');
    expect(formatSize(512), '512 B');
    expect(formatSize(2500000000), '2.5 GB');
  });

  testWidgets('Info shows a phone picture\'s facts', (tester) async {
    final s = viewerServices([p1]);
    fakePhone(s).detailsById['p1'] = picture(width: 4032, height: 3024);
    await pumpApp(tester, services: s);
    await openInfo(tester, p1);
    expect(valueOf(tester, 'Taken'), formatTaken(at(1)));
    expect(valueOf(tester, 'Size'), '10 B');
    expect(valueOf(tester, 'Dimensions'), '4032 × 3024');
    expect(valueOf(tester, 'Phone folder'), 'DCIM/Camera');
    expect(row('Server'), findsNothing);
    expect(row('Duration'), findsNothing);
  });

  testWidgets('Info shows the server copy when there is one', (tester) async {
    await pumpApp(tester, services: viewerServices([b1, b2]));
    await openInfo(tester, b1);
    expect(valueOf(tester, 'Server'), '/Photos/2026/b1.jpg');
    expect(valueOf(tester, 'Backup'), 'Backed up');
    await tester.tapAt(const Offset(200, 40)); // closes the sheet
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openInfo(tester, b2);
    expect(valueOf(tester, 'Backup'), 'Backed up (matched by name and size)');
  });

  testWidgets('dimensions follow the orientation', (tester) async {
    final s = viewerServices([p1]);
    fakePhone(s).detailsById['p1'] = picture(width: 3024, height: 4032);
    await pumpApp(tester, services: s);
    await openInfo(tester, p1);
    expect(valueOf(tester, 'Dimensions'), '3024 × 4032');
  });

  testWidgets('a video\'s Info has its duration', (tester) async {
    await pumpApp(tester, services: viewerServices([v1]));
    await openInfo(tester, v1);
    expect(valueOf(tester, 'Duration'), '1:05');
  });

  testWidgets('swiping up opens Info, the Info button too', (tester) async {
    await pumpApp(tester, services: viewerServices([p1]));
    await tester.tap(tileOf(p1));
    await tester.pumpAndSettle();
    await tester.drag(pageOf(p1), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(row('Taken'), findsOneWidget);
  });

  testWidgets('Share hands the picture to the system', (tester) async {
    final s = viewerServices([p1]);
    await pumpApp(tester, services: s);
    await tester.tap(tileOf(p1));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Share'));
    await tester.pumpAndSettle();
    expect(fakePhone(s).shared, ['p1']);
    expect(find.text('This picture could not be shared.'), findsNothing);
    fakePhone(s).shareWorks = false;
    await tester.tap(find.byTooltip('Share'));
    await tester.pump();
    expect(find.text('This picture could not be shared.'), findsOneWidget);
  });

  testWidgets('the Info sheet follows the theme', (tester) async {
    final s = viewerServices([p1]);
    await pumpApp(tester, appearance: Appearance.dark, services: s);
    await openInfo(tester, p1);
    await s.appearance.set(Appearance.light);
    await tester.pumpAndSettle();
    final sheet = tester.widget<Material>(
      find.ancestor(of: row('Taken'), matching: find.byType(Material)).first,
    );
    expect(sheet.color, Palette.light.raised);
  });

  for (final a in themes) {
    testWidgets('Info in ${a.name} with large text', (tester) async {
      final s = viewerServices([b1]);
      await pumpApp(tester, appearance: a, services: s, textScale: 2.0);
      await openInfo(tester, b1);
      expect(tester.takeException(), isNull);
      expect(row('Taken'), findsOneWidget);
      await tester.scrollUntilVisible(
        row('Backup'),
        100,
        scrollable: find
            .descendant(
              of: find.byType(DraggableScrollableSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(row('Backup'), findsOneWidget);
    });
  }
}
