import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/phone/phone_library.dart';
import 'package:ogram/photos/allow_row.dart';
import 'package:ogram/services.dart';
import 'package:ogram/theme/appearance.dart';
import 'package:ogram/trash/trash_page.dart';

import '../helpers.dart';

final now = DateTime.now();

TrashedAsset trashed(String id, Duration left, {Kind kind = Kind.image}) =>
    TrashedAsset(id: id, name: '$id.jpg', kind: kind, expires: now.add(left));

Future<FakePhoneLibrary> openTrash(
  WidgetTester tester,
  List<TrashedAsset> items, {
  PhoneAccess access = PhoneAccess.granted,
  Appearance? appearance,
  double textScale = 1,
}) async {
  final phone = FakePhoneLibrary(access: access)..trashedList = items;
  final s = Services.fake(
    core: FakeCore(),
    phone: phone,
    appearance: appearance ?? Appearance.dark,
  );
  await pumpApp(tester, services: s, textScale: textScale);
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => const TrashPage()));
  await tester.pumpAndSettle();
  return phone;
}

Finder tileOf(String id) => find.byKey(ValueKey('trash:$id'));

void main() {
  final t1 = trashed('t1', const Duration(days: 29, hours: 23));
  final t2 = trashed('t2', const Duration(hours: 30));
  final t3 = trashed('t3', const Duration(hours: 3), kind: Kind.video);

  testWidgets('the trash lists Android\'s trash, latest deletion first, with '
      'the days left', (tester) async {
    await openTrash(tester, [t1, t2, t3]);
    expect(find.text('Trash'), findsOneWidget);
    expect(find.text('30 days'), findsOneWidget);
    expect(find.text('1 day'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    final x1 = tester.getTopLeft(tileOf('t1')).dx;
    final x2 = tester.getTopLeft(tileOf('t2')).dx;
    expect(x1 < x2, isTrue);
    expect(
      find.descendant(
        of: tileOf('t3'),
        matching: find.byIcon(Icons.play_arrow),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a screen reader hears what is left in words', (tester) async {
    final handle = tester.ensureSemantics();
    await openTrash(tester, [t1, t3]);
    expect(find.bySemanticsLabel('t1.jpg, 30 days left'), findsOneWidget);
    expect(
      find.bySemanticsLabel('t3.jpg, Video, deleted for good today'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('empty, it says so', (tester) async {
    await openTrash(tester, []);
    expect(
      find.text('Nothing in the trash. Deleted pictures stay here 30 days.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Empty trash'), findsNothing);
  });

  testWidgets('a tap selects; Restore and Delete forever act on the '
      'selection', (tester) async {
    final phone = await openTrash(tester, [t1, t2, t3]);
    await tester.tap(tileOf('t1'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(
      find.descendant(
        of: tileOf('t1'),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.restore_from_trash), findsOneWidget);
    expect(find.byIcon(Icons.delete_forever), findsOneWidget);
    await tester.tap(find.byTooltip('Restore'));
    await tester.pumpAndSettle();
    expect(phone.trashRequests, ['restore:t1']);
    expect(tileOf('t1'), findsNothing);
    expect(find.text('1 selected'), findsNothing);

    await tester.tap(tileOf('t2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete forever'));
    await tester.pumpAndSettle();
    expect(phone.trashRequests, ['restore:t1', 'delete:t2']);
    expect(tileOf('t2'), findsNothing);
    expect(tileOf('t3'), findsOneWidget);
  });

  testWidgets('Empty trash asks Android for all of them', (tester) async {
    final phone = await openTrash(tester, [t1, t2, t3]);
    await tester.tap(find.byTooltip('Empty trash'));
    await tester.pumpAndSettle();
    expect(phone.trashRequests, ['delete:t1,t2,t3']);
    expect(
      find.text('Nothing in the trash. Deleted pictures stay here 30 days.'),
      findsOneWidget,
    );
  });

  testWidgets('declined, nothing changes', (tester) async {
    final phone = await openTrash(tester, [t1, t2]);
    phone.answer = TrashAnswer.declined;
    await tester.tap(tileOf('t1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Restore'));
    await tester.pumpAndSettle();
    expect(tileOf('t1'), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
  });

  testWidgets('back ends a selection before it leaves', (tester) async {
    await openTrash(tester, [t1]);
    await tester.tap(tileOf('t1'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TrashPage), findsOneWidget);
    expect(find.text('1 selected'), findsNothing);
  });

  testWidgets('without access it asks for it', (tester) async {
    await openTrash(tester, [t1], access: PhoneAccess.denied);
    expect(find.byType(AllowRow), findsOneWidget);
    expect(tileOf('t1'), findsNothing);
  });

  for (final a in themes) {
    testWidgets('the Trash in ${a.name} with large text', (tester) async {
      await openTrash(tester, [t1, t2, t3], appearance: a, textScale: 2);
      await tester.tap(tileOf('t1'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final handle = tester.ensureSemantics();
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}
