import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/library/folder_page.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/photos/photo_tile.dart';
import 'package:ogram/services.dart';

import '../helpers.dart';
import '../photos/fixtures.dart';

final t = DateTime.now().subtract(const Duration(hours: 1));

Future<Services> openFolder(
  WidgetTester tester,
  List<TimelineEntry> entries,
  FolderPage page,
) async {
  final s = Services.fake(
    core: FakeCore()
      ..timelineResult = Timeline(entries: entries, partial: false),
    phone: FakePhoneLibrary(),
  );
  await pumpApp(tester, services: s);
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => page));
  await tester.pumpAndSettle();
  return s;
}

void main() {
  final p1 = phoneOnly('p1', t);
  final p2 = phoneOnly('p2', t.subtract(const Duration(minutes: 1)));

  testWidgets('a folder page selects with its own bar', (tester) async {
    final s = await openFolder(tester, [p1, p2], FolderPage.phone('Camera'));
    await tester.longPress(find.byKey(ValueKey(PhotoTile.keyOf(p1))));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byTooltip('Delete'), findsOneWidget);
    expect(
      s.selection.active,
      isFalse,
      reason: "its own, not the Photos tab's",
    );
    await tester.tap(find.byTooltip('Clear selection'));
    await tester.pumpAndSettle();
    expect(find.text('Camera'), findsOneWidget);
  });
}
