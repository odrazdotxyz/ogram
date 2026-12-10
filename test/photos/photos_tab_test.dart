import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/phone/phone_library.dart';
import 'package:ogram/photos/photo_tile.dart';
import 'package:ogram/photos/timeline_model.dart';
import 'package:ogram/services.dart';

import '../helpers.dart';
import 'fixtures.dart';

final t = DateTime.now().subtract(const Duration(hours: 1));

Services services({
  List<TimelineEntry> entries = const [],
  bool partial = false,
  PhoneAccess access = PhoneAccess.granted,
}) {
  final core = FakeCore()
    ..timelineResult = Timeline(entries: entries, partial: partial);
  return Services.fake(
    core: core,
    phone: FakePhoneLibrary(
      access: access,
      grantOnRequest: PhoneAccess.granted,
    ),
  );
}

void main() {
  tileReuse();
  testWidgets('badges have their own shape and label', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(
      tester,
      services: services(
        entries: [
          phoneOnly('p', t),
          serverOnly('/s.jpg', t, favorite: true),
          both('b', '/b.jpg', t),
          archivedOnly('r', t),
        ],
      ),
    );
    expect(find.byType(PhotoTile), findsNWidgets(4));
    for (final label in [
      'On this phone',
      'On the server',
      'On phone and server',
      'Archived',
    ]) {
      expect(
        find.bySemanticsLabel(RegExp(label)),
        findsOneWidget,
        reason: label,
      );
    }
    expect(find.byIcon(Icons.phone_android), findsOneWidget);
    expect(find.byIcon(Icons.cloud_outlined), findsOneWidget);
    expect(find.byIcon(Icons.cloud_done), findsOneWidget);
    expect(find.byIcon(Icons.inventory_2), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Favorite')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a video\'s tile has a play mark and says it is a video', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpApp(
      tester,
      services: services(
        entries: [
          phoneOnly('p', t),
          TimelineEntry(
            state: EntryState.phone,
            phone: asset('pv', t, kind: Kind.video),
          ),
          TimelineEntry(
            state: EntryState.server,
            server: file('/sv.mp4', t, kind: Kind.video),
          ),
          TimelineEntry(
            state: EntryState.archived,
            archive: archived('av', t, kind: Kind.video),
          ),
        ],
      ),
    );
    expect(find.byType(PhotoTile), findsNWidgets(4));
    expect(find.byIcon(Icons.play_arrow), findsNWidgets(3));
    expect(find.bySemanticsLabel(RegExp('Video')), findsNWidgets(3));
    expect(find.bySemanticsLabel(RegExp('^p.jpg, ')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the filter pill shows Phone, Server and favorites', (
    tester,
  ) async {
    await pumpApp(
      tester,
      services: services(
        entries: [phoneOnly('p', t), serverOnly('/s.jpg', t, favorite: true)],
      ),
    );
    expect(find.text('2 photos'), findsOneWidget);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Server').last);
    await tester.pumpAndSettle();
    expect(find.text('1 photo'), findsOneWidget);
    expect(find.byType(PhotoTile), findsOneWidget);
  });

  group('selection', () {
    final p1 = phoneOnly('p1', t);
    final p2 = phoneOnly('p2', t.subtract(const Duration(minutes: 1)));
    final s1 = serverOnly('/s1.jpg', t.subtract(const Duration(minutes: 2)));
    final r1 = archivedOnly('r1', t.subtract(const Duration(minutes: 3)));

    Finder tile(TimelineEntry e) => find.byKey(ValueKey(PhotoTile.keyOf(e)));
    Finder check(TimelineEntry e) =>
        find.descendant(of: tile(e), matching: find.byIcon(Icons.check_circle));

    Future<Services> open(WidgetTester tester) async {
      final s = services(entries: [p1, p2, s1, r1]);
      await pumpApp(tester, services: s);
      return s;
    }

    testWidgets('a long-press starts a selection', (tester) async {
      await open(tester);
      await tester.longPress(tile(p1));
      await tester.pumpAndSettle();
      expect(check(p1), findsOneWidget);
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byTooltip('Delete'), findsOneWidget);
    });

    testWidgets('a tap toggles while selecting, and opens nothing', (
      tester,
    ) async {
      await open(tester);
      await tester.longPress(tile(p1));
      await tester.pumpAndSettle();
      await tester.tap(tile(p2));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.text('On this phone'), findsNothing); // no viewer
      await tester.tap(tile(p1));
      await tester.pumpAndSettle();
      expect(check(p1), findsNothing);
      expect(find.text('1 selected'), findsOneWidget);
    });

    testWidgets('a selected tile has a check and nothing else', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await tester.longPress(tile(p1));
      await tester.pumpAndSettle();
      for (final type in [Opacity, ColorFiltered]) {
        expect(
          find.descendant(of: tile(p1), matching: find.byType(type)),
          findsNothing,
        );
      }
      final boxes = tester.widgetList<DecoratedBox>(
        find.descendant(of: tile(p1), matching: find.byType(DecoratedBox)),
      );
      for (final b in boxes) {
        final d = b.decoration;
        expect(
          d is BoxDecoration &&
              d.shape == BoxShape.rectangle &&
              d.border != null,
          isFalse,
        );
      }
      expect(find.bySemanticsLabel(RegExp('p1.jpg.*Selected')), findsOneWidget);
      expect(check(p2), findsNothing);
      handle.dispose();
    });

    testWidgets('the close button ends the selection', (tester) async {
      await open(tester);
      await tester.longPress(tile(p1));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Clear selection'));
      await tester.pumpAndSettle();
      expect(check(p1), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    testWidgets('Android back ends the selection, not the app', (tester) async {
      await open(tester);
      await tester.longPress(tile(p1));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(check(p1), findsNothing);
      expect(find.byType(PhotoTile), findsWidgets);
    });

    testWidgets('changing the filter ends the selection', (tester) async {
      await open(tester);
      await tester.longPress(tile(p1));
      await tester.pumpAndSettle();
      final s = Services.of(tester.element(find.byType(PhotoTile).first));
      s.timeline.show = Show.phone;
      await tester.pumpAndSettle();
      expect(s.selection.active, isFalse);
    });

    testWidgets('a refresh drops selected pictures that are gone', (
      tester,
    ) async {
      final s = await open(tester);
      await tester.longPress(tile(p1));
      await tester.pumpAndSettle();
      await tester.tap(tile(p2));
      await tester.pumpAndSettle();
      (s.core as FakeCore).timelineResult = Timeline(
        entries: [p2, s1, r1],
        partial: false,
      );
      await s.timeline.refresh();
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      (s.core as FakeCore).timelineResult = Timeline(
        entries: [s1, r1],
        partial: false,
      );
      await s.timeline.refresh();
      await tester.pumpAndSettle();
      expect(s.selection.active, isFalse);
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    testWidgets('an archive-only tile cannot be selected', (tester) async {
      final s = await open(tester);
      await tester.longPress(tile(r1));
      await tester.pumpAndSettle();
      expect(s.selection.active, isFalse);
    });

    testWidgets('Delete in the Phone view trashes the selected phone copies', (
      tester,
    ) async {
      final s = services(entries: [p1, p2, s1]);
      (s.phone as FakePhoneLibrary).assetList = [p1.phone!, p2.phone!];
      await pumpApp(tester, services: s);
      s.timeline.show = Show.phone;
      await tester.pumpAndSettle();
      await tester.longPress(tile(p1));
      await tester.pumpAndSettle();
      await tester.tap(tile(p2));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect((s.phone as FakePhoneLibrary).trashRequests, ['trash:p1,p2']);
      expect(s.selection.active, isFalse);
      expect(find.text('Moved 2 pictures to the trash'), findsOneWidget);
    });

    testWidgets("Delete in the Server view asks about the server's trash", (
      tester,
    ) async {
      final s = await open(tester);
      s.timeline.show = Show.server;
      await tester.pumpAndSettle();
      await tester.longPress(tile(s1));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(
        find.text("Move this picture to your server's trash?"),
        findsOneWidget,
      );
      await tester.tap(find.text('Move to trash'));
      await tester.pumpAndSettle();
      expect((s.core as FakeCore).deletedServer, ['/s1.jpg@e']);
    });

    for (final a in themes) {
      testWidgets('selecting in ${a.name}', (tester) async {
        final base = services(entries: [p1, p2, s1]);
        final st = Services.fake(
          appearance: a,
          core: base.core,
          phone: base.phone,
        );
        await pumpApp(tester, services: st, textScale: 2.0);
        await tester.longPress(tile(p1));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final handle = tester.ensureSemantics();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }
  });

  testWidgets('offline: the phone\'s pictures and a banner', (tester) async {
    await pumpApp(
      tester,
      services: services(entries: [phoneOnly('p', t)], partial: true),
    );
    expect(find.text('Server not reachable'), findsOneWidget);
    expect(find.byType(PhotoTile), findsOneWidget);
  });

  testWidgets('an error keeps the grid and shows the banner', (tester) async {
    final s = services(entries: [phoneOnly('p', t)]);
    await pumpApp(tester, services: s);
    (s.core as FakeCore).failWith = 'offline';
    await s.timeline.refresh();
    await tester.pumpAndSettle();
    expect(find.byType(PhotoTile), findsOneWidget);
    expect(find.text('Server not reachable'), findsOneWidget);
  });

  testWidgets(
    'permission denied: a row to allow access, the server still shown',
    (tester) async {
      final s = services(
        entries: [serverOnly('/s.jpg', t)],
        access: PhoneAccess.denied,
      );
      await pumpApp(tester, services: s);
      expect(find.text('Allow access to your photos'), findsOneWidget);
      expect(find.byType(PhotoTile), findsOneWidget);
      await tester.tap(find.text('Allow access to your photos'));
      await tester.pumpAndSettle();
      expect((s.phone as FakePhoneLibrary).requests, 1);
      expect(find.text('Allow access to your photos'), findsNothing);
    },
  );

  testWidgets('limited access says so', (tester) async {
    await pumpApp(
      tester,
      services: services(
        entries: [phoneOnly('p', t)],
        access: PhoneAccess.limited,
      ),
    );
    expect(find.text('Showing the photos you allowed'), findsOneWidget);
  });

  testWidgets('a big library builds lazily', (tester) async {
    final day = DateTime.now();
    final entries = [
      for (var i = 0; i < 20000; i++)
        phoneOnly('a$i', day.subtract(Duration(minutes: i))),
    ];
    final s = services(entries: entries);
    await pumpApp(tester, services: s);
    expect(find.byType(PhotoTile).evaluate().length, lessThan(200));
    expect((s.core as FakeCore).timelineCalls, hasLength(1));
  });

  for (final a in themes) {
    testWidgets('Photos in ${a.name} with large text', (tester) async {
      final s = services(
        entries: [phoneOnly('p', t), serverOnly('/s.jpg', t)],
        partial: true,
      );
      final st = Services.fake(appearance: a, core: s.core, phone: s.phone);
      await pumpApp(tester, services: st, textScale: 2.0);
      expect(tester.takeException(), isNull);
      final handle = tester.ensureSemantics();
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}

Future<Uint8List> pngBytes(Color c) async {
  final recorder = ui.PictureRecorder();
  Canvas(
    recorder,
  ).drawRect(const Rect.fromLTWH(0, 0, 4, 4), Paint()..color = c);
  final img = await recorder.endRecording().toImage(4, 4);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void tileReuse() {
  testWidgets('a tile never shows another picture while its own loads', (
    tester,
  ) async {
    final red = (await tester.runAsync(
      () => pngBytes(const Color(0xFFFF0000)),
    ))!;
    final core = FakeCore()
      ..timelineResult = Timeline(entries: [phoneOnly('a', t)], partial: false);
    final phone = FakePhoneLibrary()..thumbnails = {'a': red};
    final s = Services.fake(core: core, phone: phone);
    await pumpApp(tester, services: s);
    expect(
      find.descendant(of: find.byType(PhotoTile), matching: find.byType(Image)),
      findsOneWidget,
      reason: 'a\'s thumbnail is shown',
    );
    // A newer server picture arrives: it takes the first place, and its
    // thumbnail is slow.
    final gate = Completer<void>();
    core.thumbnailDelay = gate.future;
    core.timelineResult = Timeline(
      entries: [
        serverOnly('/new.jpg', t.add(const Duration(minutes: 5))),
        phoneOnly('a', t),
      ],
      partial: false,
    );
    await s.timeline.refresh();
    await tester.pump();
    final first = find.byType(PhotoTile).first;
    expect(tester.widget<PhotoTile>(first).entry.server?.path, '/new.jpg');
    final img = find.descendant(of: first, matching: find.byType(Image));
    expect(
      img,
      findsNothing,
      reason:
          'the server picture\'s tile shows a.jpg while its own thumbnail loads',
    );
    gate.complete();
    await tester.pumpAndSettle();
  });
}
