import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/library/folder_page.dart';
import 'package:ogram/photos/photos_tab.dart';
import 'package:ogram/viewer/picture_view.dart';
import 'package:ogram/viewer/viewer_page.dart';

import '../helpers.dart';
import '../photos/fixtures.dart';
import 'viewer_fixtures.dart';

void main() {
  final p1 = phoneOnly('p1', at(1));
  final s1 = serverOnly('/Photos/s1.jpg', at(2));
  final p2 = phoneOnly('p2', at(3));
  final b1 = both('b1', '/Photos/b1.jpg', at(4));
  final p3 = phoneOnly('p3', at(5));
  final entries = [p1, s1, p2, b1, p3];

  Future<void> open(WidgetTester tester, TimelineEntry e) async {
    await tester.tap(tileOf(e));
    await tester.pumpAndSettle();
    await settleImages(tester);
  }

  testWidgets('tapping a phone picture opens it full screen', (tester) async {
    await pumpApp(tester, services: viewerServices(entries));
    await open(tester, p2);
    expect(find.byType(ViewerPage), findsOneWidget);
    expect(pageOf(p2), findsOneWidget);
    expect(find.text('On this phone'), findsOneWidget);
  });

  testWidgets('a picture on both says so', (tester) async {
    await pumpApp(tester, services: viewerServices(entries));
    await open(tester, b1);
    expect(find.text('On this phone and your server'), findsOneWidget);
  });

  testWidgets('swiping goes to the next and skips server-only pictures', (
    tester,
  ) async {
    await pumpApp(tester, services: viewerServices(entries));
    await open(tester, p1);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(pageOf(p2), findsOneWidget);
    expect(pageOf(p1), findsNothing);
  });

  testWidgets('tapping a server-only picture says it comes later', (
    tester,
  ) async {
    await pumpApp(tester, services: viewerServices(entries));
    await tester.tap(tileOf(s1));
    await tester.pump();
    expect(find.text(serverOnlyNote), findsOneWidget);
    expect(find.byType(ViewerPage), findsNothing);
  });

  testWidgets('a tap hides and shows the top line and the actions', (
    tester,
  ) async {
    await pumpApp(tester, services: viewerServices(entries));
    await open(tester, p1);
    // A single tap is told apart from a double tap (zoom) once the double
    // tap's time is over.
    await tester.tap(pageOf(p1));
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('On this phone'), findsNothing);
    await tester.tap(pageOf(p1));
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('On this phone'), findsOneWidget);
  });

  testWidgets('close and back leave the viewer', (tester) async {
    await pumpApp(tester, services: viewerServices(entries));
    await open(tester, p1);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(ViewerPage), findsNothing);
    expect(find.byType(PhotosTab), findsOneWidget);
    await open(tester, p1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ViewerPage), findsNothing);
  });

  testWidgets('a folder page opens the viewer with its own pictures', (
    tester,
  ) async {
    final inOther = TimelineEntry(
      state: EntryState.phone,
      phone: asset('o1', at(2), folder: 'Other'),
    );
    await pumpApp(tester, services: viewerServices([p1, inOther, p2]));
    Navigator.of(
      tester.element(find.byType(PhotosTab)),
    ).push(MaterialPageRoute<void>(builder: (_) => FolderPage.phone('Camera')));
    await tester.pumpAndSettle();
    await open(tester, p1);
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(pageOf(p2), findsOneWidget);
  });

  testWidgets('a picture gone from the phone says so', (tester) async {
    final s = viewerServices(entries);
    fakePhone(s)
      ..detailsById.remove('p2')
      ..originals.remove('p2');
    await pumpApp(tester, services: s);
    await open(tester, p2);
    expect(
      find.text('This picture is no longer on the phone.'),
      findsOneWidget,
    );
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(pageOf(b1), findsOneWidget);
  });

  testWidgets('an undecodable picture falls back to the large thumbnail', (
    tester,
  ) async {
    final s = viewerServices(entries);
    final phone = fakePhone(s)..originals['p1'] = Uint8List.fromList([1, 2, 3]);
    final edges = <int>[];
    phone.onThumbnail = (id, edge) => edges.add(edge);
    await pumpApp(tester, services: s);
    await open(tester, p1);
    await settleImages(tester);
    final shown = tester.widget<Image>(
      find.descendant(
        of: find.byType(PictureView),
        matching: find.byType(Image),
      ),
    );
    expect(bytesOf(shown), thumbPng);
    expect(edges, contains(1024));
    expect(find.textContaining('rror'), findsNothing);
  });

  testWidgets('a huge picture is decoded at most 4096 px', (tester) async {
    final s = viewerServices(entries);
    fakePhone(s).detailsById['p1'] = picture(width: 12000, height: 9000);
    await pumpApp(tester, services: s);
    await open(tester, p1);
    final shown = tester.widget<Image>(
      find.descendant(
        of: find.byType(PictureView),
        matching: find.byType(Image),
      ),
    );
    final provider = shown.image as ResizeImage;
    expect(provider.width, 4096);
    expect(provider.height, isNull);
  });

  for (final a in themes) {
    testWidgets('the viewer in ${a.name}', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, appearance: a, services: viewerServices(entries));
      await open(tester, b1);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}
