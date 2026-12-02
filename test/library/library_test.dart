import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/photos/photo_tile.dart';
import 'package:ogram/services.dart';

import '../helpers.dart';
import '../photos/fixtures.dart';

final t = DateTime.now().subtract(const Duration(hours: 1));

Services libraryServices({bool connected = true}) {
  final core = FakeCore()
    ..timelineResult = Timeline(
      entries: [
        both('p1', '/Photos/Trips/a.jpg', t, favorite: true),
        serverOnly('/Photos/Trips/b.jpg', t),
        serverOnly('/Photos/2026/c.jpg', t),
        TimelineEntry(
          state: EntryState.phone,
          phone: asset('p2', t, folder: 'Screenshots'),
        ),
      ],
      partial: false,
    )
    ..photos = const PhotosFolder(folder: '/Photos', chosen: true)
    ..folders = {
      '/Photos': const [
        Folder(name: '2026', path: '/Photos/2026'),
        Folder(name: 'Trips', path: '/Photos/Trips'),
      ],
    }
    ..trash = [
      TrashItem(
        id: 'x',
        name: 'x.jpg',
        folder: 'Camera',
        sha256: '',
        size: 1,
        taken: t,
        deleted: t,
        kind: Kind.image,
      ),
    ];
  if (connected) {
    core.connected = const Server(
      adapter: 'opencloud',
      url: 'https://cloud.example.org',
      label: '',
      method: 'oidc',
      driveId: 'd',
      ownerId: 'o',
    );
  }
  final phone = FakePhoneLibrary(
    assets: [
      asset('p1', t),
      asset('p2', t, folder: 'Screenshots'),
    ],
  );
  return Services.fake(core: core, phone: phone);
}

Future<void> openLibrary(
  WidgetTester tester,
  Services s, {
  double textScale = 1,
}) async {
  await pumpApp(tester, services: s, textScale: textScale);
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Library'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'cards, then the phone\'s and the server\'s folders with counts',
    (tester) async {
      await openLibrary(tester, libraryServices());
      expect(find.text('Favorites'), findsOneWidget);
      expect(find.text('1 picture'), findsOneWidget); // one favorite
      expect(find.text('Trash'), findsOneWidget);
      expect(find.text('1 item · 30 days'), findsOneWidget);
      expect(find.text('On this phone'), findsOneWidget);
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('Screenshots'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Trips'), 200);
      expect(find.text('On your server'), findsOneWidget);
      expect(find.text('cloud.example.org'), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Trips'),
            matching: find.byType(ListTile),
          ),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('2026'),
            matching: find.byType(ListTile),
          ),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('without a server: a row to connect one, and no +', (
    tester,
  ) async {
    await openLibrary(tester, libraryServices(connected: false));
    await tester.scrollUntilVisible(find.text('Connect a server'), 200);
    expect(find.text('Connect a server'), findsOneWidget);
    expect(find.byTooltip('New folder'), findsNothing);
  });

  testWidgets('a new server folder', (tester) async {
    final s = libraryServices();
    await openLibrary(tester, s);
    await tester.tap(find.byTooltip('New folder'));
    await tester.pumpAndSettle();
    final create = find.widgetWithText(TextButton, 'Create');
    expect(
      tester.widget<TextButton>(create).onPressed,
      isNull,
      reason: 'an empty name',
    );
    await tester.enterText(find.byType(TextField), 'a/b');
    await tester.pump();
    expect(find.text('A name without /'), findsOneWidget);
    expect(tester.widget<TextButton>(create).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'Alps');
    await tester.pump();
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect((s.core as FakeCore).calls, contains('mkdir:/Photos:Alps'));
  });

  testWidgets('a folder that exists says so', (tester) async {
    final s = libraryServices();
    await openLibrary(tester, s);
    await tester.tap(find.byTooltip('New folder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Trips');
    await tester.pump();
    (s.core as FakeCore).failWith = 'exists';
    await tester.tap(find.widgetWithText(TextButton, 'Create'));
    await tester.pumpAndSettle();
    expect(find.text('A file of that name is there already'), findsOneWidget);
  });

  testWidgets('a folder page shows its pictures', (tester) async {
    await openLibrary(tester, libraryServices());
    await tester.scrollUntilVisible(find.text('Trips'), 200);
    await tester.tap(find.text('Trips'));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoTile), findsNWidgets(2));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Screenshots'), -200);
    await tester.tap(find.text('Screenshots'));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoTile), findsOneWidget);
  });

  for (final a in themes) {
    testWidgets('Library in ${a.name} with large text', (tester) async {
      final base = libraryServices();
      final s = Services.fake(
        appearance: a,
        core: base.core,
        phone: base.phone,
      );
      await openLibrary(tester, s, textScale: 2.0);
      expect(tester.takeException(), isNull);
      final handle = tester.ensureSemantics();
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}
