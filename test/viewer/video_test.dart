import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/viewer/format.dart';
import 'package:ogram/viewer/viewer_page.dart';
import 'package:ogram/viewer/video_view.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../helpers.dart';
import 'fake_video_platform.dart';
import 'viewer_fixtures.dart';

void main() {
  late FakeVideoPlatform player;
  setUp(() => VideoPlayerPlatform.instance = player = FakeVideoPlatform());

  final v1 = phoneVideo('v1', at(1));
  final v2 = phoneVideo('v2', at(2));
  final v3 = phoneVideo('v3', at(3));

  Future<void> open(WidgetTester tester, List<TimelineEntry> all) async {
    await pumpApp(tester, services: viewerServices(all));
    await tester.tap(tileOf(all.first));
    await tester.pumpAndSettle();
  }

  test('durations', () {
    expect(formatDuration(const Duration(seconds: 65)), '1:05');
    expect(formatDuration(const Duration(seconds: 3723)), '1:02:03');
    expect(formatDuration(Duration.zero), '0:00');
  });

  testWidgets('a video plays from its content URI', (tester) async {
    await open(tester, [v1]);
    expect(player.created, ['content://media/external/video/media/v1']);
    expect(player.played, isEmpty); // never autoplays
    await tester.tap(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    expect(player.played, hasLength(1));
    expect(find.byTooltip('Pause'), findsOneWidget);
  });

  testWidgets('the seek bar shows the length', (tester) async {
    await open(tester, [v1]);
    expect(find.text('0:00 / 1:05'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
  });

  testWidgets('only the page on screen has a player', (tester) async {
    await open(tester, [v1, v2, v3]);
    expect(player.alive, 1);
    for (var i = 0; i < 2; i++) {
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
      await tester.pumpAndSettle();
      await settlePlayers(tester);
      expect(find.byType(VideoView), findsOneWidget);
      expect(player.alive, 1);
    }
    expect(player.created.last, 'content://media/external/video/media/v3');
  });

  testWidgets('leaving the viewer disposes the player', (tester) async {
    await open(tester, [v1]);
    await tester.tap(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await settlePlayers(tester);
    expect(find.byType(ViewerPage), findsNothing);
    expect(player.alive, 0);
  });

  testWidgets('a video gone from the phone says so', (tester) async {
    final s = viewerServices([v1]);
    fakePhone(s).detailsById.remove('v1');
    await pumpApp(tester, services: s);
    await tester.tap(tileOf(v1));
    await tester.pumpAndSettle();
    expect(
      find.text('This picture is no longer on the phone.'),
      findsOneWidget,
    );
    expect(player.created, isEmpty);
  });

  testWidgets('Play pressed while the video loads plays it once ready', (
    tester,
  ) async {
    player.holdLoading = true;
    await open(tester, [v1]);
    await tester.tap(find.byTooltip('Play'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('On this phone'), findsOneWidget); // the controls stay
    expect(player.played, isEmpty);
    player.finishLoading();
    await tester.pumpAndSettle();
    expect(player.played, hasLength(1));
    expect(find.byTooltip('Pause'), findsOneWidget);
  });

  testWidgets('a video the phone cannot play says so', (tester) async {
    player.failCreate = true;
    await open(tester, [v1]);
    expect(find.text('This video cannot be played.'), findsOneWidget);
    expect(find.byTooltip('Play'), findsNothing);
  });

  testWidgets('an error reading the phone says the video cannot be played', (
    tester,
  ) async {
    final s = viewerServices([v1]);
    fakePhone(s).failing.add('v1');
    await pumpApp(tester, services: s);
    await tester.tap(tileOf(v1));
    await tester.pumpAndSettle();
    expect(find.text('This video cannot be played.'), findsOneWidget);
    expect(find.text('This picture is no longer on the phone.'), findsNothing);
  });

  testWidgets('a tap hides the video controls with the rest', (tester) async {
    await open(tester, [v1]);
    await tester.tap(find.byKey(const ValueKey('page:phone:v1')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Play'), findsNothing);
  });

  for (final a in themes) {
    testWidgets('a video in ${a.name}', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, appearance: a, services: viewerServices([v1]));
      await tester.tap(tileOf(v1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}
