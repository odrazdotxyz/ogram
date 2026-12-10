import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/delete/delete_flow.dart';
import 'package:ogram/delete/delete_plan.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/phone/phone_library.dart';
import 'package:ogram/photos/photos_tab.dart';
import 'package:ogram/services.dart';

import '../helpers.dart';
import '../photos/fixtures.dart';

final t = DateTime.now().subtract(const Duration(hours: 1));

void main() {
  final p1 = phoneOnly('p1', t);
  final p2 = phoneOnly('p2', t);
  final s1 = serverOnly('/s1.jpg', t);
  final s2 = serverOnly('/s2.jpg', t);
  final b1 = both('b1', '/b1.jpg', t);

  late Services s;
  FakePhoneLibrary phone() => s.phone as FakePhoneLibrary;
  FakeCore core() => s.core as FakeCore;

  Future<void> app(WidgetTester tester, List<TimelineEntry> entries) async {
    s = Services.fake(
      core: FakeCore()
        ..timelineResult = Timeline(entries: entries, partial: false),
      phone: FakePhoneLibrary(assets: [for (final e in entries) ?e.phone]),
    );
    await pumpApp(tester, services: s);
  }

  Future<DeleteResult> start(
    WidgetTester tester,
    List<TimelineEntry> entries,
    DeleteScope scope,
  ) => deleteEntries(tester.element(find.byType(PhotosTab)), entries, scope);

  testWidgets("phone copies go to Android's trash in one request", (
    tester,
  ) async {
    await app(tester, [p1, p2]);
    final f = start(tester, [p1, p2], DeleteScope.phone);
    await tester.pumpAndSettle();
    final r = await f;
    expect(find.byType(AlertDialog), findsNothing);
    expect(phone().trashRequests, ['trash:p1,p2']);
    expect(r.phoneGone, {'p1', 'p2'});
    expect(find.text('Moved 2 pictures to the trash'), findsOneWidget);
  });

  testWidgets('server copies ask first', (tester) async {
    await app(tester, [s1, s2]);
    final f = start(tester, [s1, s2], DeleteScope.server);
    await tester.pumpAndSettle();
    expect(
      find.text("Move 2 pictures to your server's trash?"),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect((await f).any, isFalse);
    expect(core().deletedServer, isEmpty);

    final g = start(tester, [s1, s2], DeleteScope.server);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to trash'));
    await tester.pumpAndSettle();
    expect((await g).serverGone, {'/s1.jpg', '/s2.jpg'});
    expect(core().deletedServer, ['/s1.jpg@e', '/s2.jpg@e']);
    expect(
      find.text("Moved 2 pictures to your server's trash"),
      findsOneWidget,
    );
  });

  testWidgets('one server picture is "this picture"', (tester) async {
    await app(tester, [s1]);
    final f = start(tester, [s1], DeleteScope.server);
    await tester.pumpAndSettle();
    expect(
      find.text("Move this picture to your server's trash?"),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await f;
  });

  testWidgets('All asks where a picture on both goes', (tester) async {
    await app(tester, [p1, b1]);
    final f = start(tester, [p1, b1], DeleteScope.all);
    await tester.pumpAndSettle();
    expect(find.text('Delete from where?'), findsOneWidget);
    expect(
      find.text(
        '1 picture is on this phone and your server. '
        'The other one has one copy; that copy goes.',
      ),
      findsOneWidget,
    );
    for (final b in ['Phone', 'Server', 'Both', 'Cancel']) {
      expect(find.widgetWithText(TextButton, b), findsOneWidget, reason: b);
    }
    await tester.tap(find.widgetWithText(TextButton, 'Both'));
    await tester.pumpAndSettle();
    expect(
      find.text("Move this picture to your server's trash?"),
      findsOneWidget,
    );
    await tester.tap(find.text('Move to trash'));
    await tester.pumpAndSettle();
    final r = await f;
    expect(phone().trashRequests, ['trash:p1,b1']);
    expect(core().deletedServer, ['/b1.jpg@e']);
    expect(r.phoneGone, {'p1', 'b1'});
    expect(r.serverGone, {'/b1.jpg'});
  });

  testWidgets('Phone for a picture on both asks nothing about the server', (
    tester,
  ) async {
    await app(tester, [b1]);
    final f = start(tester, [b1], DeleteScope.all);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Phone'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await f;
    expect(phone().trashRequests, ['trash:b1']);
    expect(core().deletedServer, isEmpty);
  });

  testWidgets("declining Android's question deletes nothing", (tester) async {
    await app(tester, [b1]);
    phone().answer = TrashAnswer.declined;
    final f = start(tester, [b1], DeleteScope.all);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Both'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to trash'));
    await tester.pumpAndSettle();
    final r = await f;
    expect(r.any, isFalse);
    expect(core().deletedServer, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a server file changed since is kept and said', (tester) async {
    await app(tester, [s1, s2]);
    core().deleteServerChanged.add('/s1.jpg');
    final f = start(tester, [s1, s2], DeleteScope.server);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to trash'));
    await tester.pumpAndSettle();
    final r = await f;
    expect(r.serverGone, {'/s2.jpg'});
    expect(
      find.textContaining('1 changed on your server and was kept'),
      findsOneWidget,
    );
  });

  testWidgets('a failed server delete is counted, the others are done', (
    tester,
  ) async {
    await app(tester, [s1, s2]);
    core().deleteServerFails.add('/s1.jpg');
    final f = start(tester, [s1, s2], DeleteScope.server);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to trash'));
    await tester.pumpAndSettle();
    await f;
    expect(core().deletedServer, ['/s2.jpg@e']);
    expect(
      find.textContaining('1 could not be deleted from your server'),
      findsOneWidget,
    );
    expect(find.textContaining("Moved to your server's trash"), findsOneWidget);
  });

  testWidgets('a second Delete while one runs does nothing', (tester) async {
    await app(tester, [p1, p2]);
    final hold = Completer<void>();
    phone().holdRequests = hold;
    final first = start(tester, [p1], DeleteScope.phone);
    await tester.pump();
    final second = await start(tester, [p2], DeleteScope.phone);
    expect(second.any, isFalse);
    hold.complete();
    await tester.pumpAndSettle();
    expect((await first).phoneGone, {'p1'});
    expect(phone().trashRequests, ['trash:p1']);
  });

  testWidgets('the timeline reloads after a delete', (tester) async {
    await app(tester, [p1]);
    final before = core().timelineCalls.length;
    final f = start(tester, [p1], DeleteScope.phone);
    await tester.pumpAndSettle();
    await f;
    expect(core().timelineCalls.length, greaterThan(before));
  });
}
