import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/phone/phone_library.dart';
import 'package:ogram/photos/photo_tile.dart';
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
