import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/phone_library.dart';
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

  testWidgets('a length the player and the phone nearly agree on is the '
      "player's", (tester) async {
    player.length = const Duration(seconds: 64, milliseconds: 500);
    await open(tester, [v1]); // the phone says 65 s
    expect(find.text('0:00 / 1:04'), findsOneWidget);
  });

  // A player that cannot tell a video's length (a video without an index,
  // such as a fragmented MP4) reports zero, or less; Android's "unknown"
  // (C.TIME_UNSET, in milliseconds) wraps to 1 ms on its way to a Duration.
  // A video whose track header is wrong gets a length far too short: 0.3 s
  // for a 53 min video plays all of it, the time read 0:00 / 0:00 and the bar
  // stayed at its start.
  for (final unknown in [
    Duration.zero,
    const Duration(milliseconds: -1),
    const Duration(milliseconds: 1),
    const Duration(milliseconds: 300),
  ]) {
    group(
      'when the player cannot tell the length (${unknown.inMilliseconds} ms)',
      () {
        setUp(() => player.length = unknown);

        Future<void> openLong(WidgetTester tester, {int? seconds}) async {
          final s = viewerServices([v1]);
          fakePhone(s).detailsById['v1'] = seconds == null
              ? const PhoneDetails(
                  uri: 'content://media/external/video/media/v1',
                  mime: 'video/mp4',
                  width: 1920,
                  height: 1080,
                  folderPath: 'DCIM/Camera',
                )
              : video(id: 'v1', seconds: seconds);
          await pumpApp(tester, services: s);
          await tester.tap(tileOf(v1));
          await tester.pumpAndSettle();
        }

        testWidgets('the time counts with the length the phone knows', (
          tester,
        ) async {
          await openLong(tester, seconds: 3190);
          await tester.tap(find.byTooltip('Play'));
          await tester.pumpAndSettle();
          player.position = const Duration(minutes: 2, seconds: 5);
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('2:05 / 53:10'), findsOneWidget);
          final bar = tester.widget<Slider>(find.byType(Slider));
          expect(bar.max, 3190000);
          expect(bar.value, 125000);
        });

        testWidgets('dragging the bar moves in the video', (tester) async {
          await openLong(tester, seconds: 3190);
          final bar = tester.widget<Slider>(find.byType(Slider));
          bar.onChanged!(1800000);
          await tester.pump(const Duration(seconds: 1));
          expect(player.seeks.last, const Duration(minutes: 30));
          expect(find.text('30:00 / 53:10'), findsOneWidget);
        });

        testWidgets('play after pause goes on where it was', (tester) async {
          await openLong(tester, seconds: 3190);
          await tester.tap(find.byTooltip('Play'));
          await tester.pumpAndSettle();
          player.position = const Duration(minutes: 10);
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(find.byTooltip('Pause'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Play'));
          await tester.pumpAndSettle();
          expect(player.seeks, isEmpty);
        });

        testWidgets('with no length anywhere the time shows without a bar', (
          tester,
        ) async {
          await openLong(tester);
          await tester.tap(find.byTooltip('Play'));
          await tester.pumpAndSettle();
          player.position = const Duration(seconds: 42);
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('0:42'), findsOneWidget);
          expect(find.byType(Slider), findsNothing);
        });

        testWidgets('with no length, the end shows where it ended', (
          tester,
        ) async {
          await openLong(tester);
          await tester.tap(find.byTooltip('Play'));
          await tester.pumpAndSettle();
          player.position = const Duration(minutes: 53, seconds: 9);
          await tester.pump(const Duration(seconds: 1));
          player.complete();
          await tester.pump(const Duration(seconds: 1));
          expect(find.text('53:09'), findsOneWidget);
        });
      },
    );
  }
}
