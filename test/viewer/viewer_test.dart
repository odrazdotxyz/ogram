import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/library/folder_page.dart';
import 'package:ogram/phone/phone_library.dart';
import 'package:ogram/photos/photos_tab.dart';
import 'package:ogram/photos/timeline_model.dart';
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

  group('Delete', () {
    testWidgets('a Delete action between Share and Info', (tester) async {
      await pumpApp(tester, services: viewerServices(entries));
      await open(tester, p2);
      final share = tester.getCenter(find.byTooltip('Share'));
      final delete = tester.getCenter(find.byTooltip('Delete'));
      final info = tester.getCenter(find.byTooltip('Info'));
      expect(share.dx < delete.dx && delete.dx < info.dx, isTrue);
    });

    testWidgets('deleting a middle picture shows the next', (tester) async {
      final s = viewerServices(entries);
      await pumpApp(tester, services: s);
      await open(tester, p2);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(fakePhone(s).trashRequests, ['trash:p2']);
      expect(find.byType(ViewerPage), findsOneWidget);
      expect(pageOf(b1), findsOneWidget);
      expect(pageOf(p2), findsNothing);
    });

    testWidgets('deleting the last picture closes the viewer', (tester) async {
      final s = viewerServices([p1]);
      await pumpApp(tester, services: s);
      await open(tester, p1);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(find.byType(ViewerPage), findsNothing);
    });

    testWidgets('deleting the end of the list shows the one before', (
      tester,
    ) async {
      final s = viewerServices(entries);
      await pumpApp(tester, services: s);
      await open(tester, p3);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(pageOf(b1), findsOneWidget);
    });

    testWidgets('deleting only the server copy keeps the picture, on this '
        'phone', (tester) async {
      final s = viewerServices(entries);
      await pumpApp(tester, services: s);
      await open(tester, b1);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Server'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to trash'));
      await tester.pumpAndSettle();
      expect(fakeCore(s).deletedServer, ['/Photos/b1.jpg@e']);
      expect(pageOf(b1), findsOneWidget);
      expect(find.text('On this phone'), findsOneWidget);
    });

    testWidgets('a declined delete keeps the picture', (tester) async {
      final s = viewerServices(entries);
      fakePhone(s).answer = TrashAnswer.declined;
      await pumpApp(tester, services: s);
      await open(tester, p2);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(pageOf(p2), findsOneWidget);
    });

    testWidgets('in the Phone view a picture on both loses its phone copy '
        'without a question', (tester) async {
      final s = viewerServices(entries);
      await pumpApp(tester, services: s);
      s.timeline.show = Show.phone;
      await tester.pumpAndSettle();
      await open(tester, b1);
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(fakePhone(s).trashRequests, ['trash:b1']);
    });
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
      ..pictures.remove('p2');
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
    final phone = fakePhone(s)..pictures['p1'] = Uint8List.fromList([1, 2, 3]);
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
    // Even when the phone does not know its size.
    fakePhone(s).detailsById['p1'] = picture(width: 0, height: 0);
    await pumpApp(tester, services: s);
    await open(tester, p1);
    final shown = tester.widget<Image>(
      find.descendant(
        of: find.byType(PictureView),
        matching: find.byType(Image),
      ),
    );
    final provider = shown.image as ResizeImage;
    expect(provider.width, maxDecodeEdge);
    expect(provider.height, maxDecodeEdge);
    expect(provider.policy, ResizeImagePolicy.fit);
  });

  // The longer side of the test screen, in pixels.
  int screenEdge(WidgetTester tester) =>
      tester.view.physicalSize.longestSide.ceil();

  testWidgets('a picture is read at the size of the screen', (tester) async {
    final s = viewerServices(entries);
    fakePhone(s).detailsById['p2'] = picture(width: 6000, height: 4000);
    await pumpApp(tester, services: s);
    await open(tester, p2);
    final edge = screenEdge(tester);
    expect(edge, lessThan(maxDecodeEdge));
    expect(fakePhone(s).pictureEdges, contains('p2@$edge'));
    expect(fakePhone(s).pictureEdges, isNot(contains('p2@$maxDecodeEdge')));
  });

  testWidgets('the pictures on either side are read ahead', (tester) async {
    final s = viewerServices(entries);
    await pumpApp(tester, services: s);
    await open(tester, p2);
    final edge = screenEdge(tester);
    expect(fakePhone(s).pictureEdges.toSet(), {
      'p2@$edge',
      'p1@$edge',
      'b1@$edge',
    });
  });

  testWidgets('a swipe reads nothing until it stops', (tester) async {
    final s = viewerServices(entries);
    await pumpApp(tester, services: s);
    await open(tester, p2);
    final before = fakePhone(s).pictureEdges.length;
    final g = await tester.startGesture(
      tester.getCenter(find.byType(PageView)),
    );
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(-20, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(pageOf(b1), findsOneWidget); // the next one shows in part
    expect(fakePhone(s).pictureEdges, hasLength(before));
    await g.moveBy(const Offset(200, 0));
    await g.up();
    await tester.pumpAndSettle();
  });

  Finder thumbShown() => find.descendant(
    of: find.byType(PictureView),
    matching: find.byWidgetPredicate(
      (w) => w is Image && listEquals(bytesOf(w), thumbPng),
    ),
  );

  testWidgets('zooming in reads the full picture, the sharp one stays', (
    tester,
  ) async {
    final s = viewerServices(entries);
    fakePhone(s).detailsById['p1'] = picture(width: 6000, height: 4000);
    await pumpApp(tester, services: s);
    await open(tester, p1);
    expect(thumbShown(), findsNothing);
    await tester.tap(pageOf(p1));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(pageOf(p1));
    await tester.pump();
    await tester.pump();
    expect(fakePhone(s).pictureEdges, contains('p1@$maxDecodeEdge'));
    // The full picture is still decoding: the sharp one stays meanwhile.
    expect(thumbShown(), findsNothing);
    await settleImages(tester);
  });

  testWidgets('the large thumbnail shows while the picture is read', (
    tester,
  ) async {
    final s = viewerServices(entries);
    final hold = Completer<void>();
    fakePhone(s)
      ..holdPictures = hold
      ..thumbnailsByEdge[fallbackEdge] = largeThumbPng;
    await pumpApp(tester, services: s);
    await open(tester, p1);
    Finder shows(Uint8List bytes) => find.descendant(
      of: find.byType(PictureView),
      matching: find.byWidgetPredicate(
        (w) => w is Image && listEquals(bytesOf(w), bytes),
      ),
    );
    expect(shows(largeThumbPng), findsOneWidget);
    hold.complete();
    await settleImages(tester);
    expect(shows(png), findsOneWidget);
    expect(shows(largeThumbPng), findsNothing);
  });

  testWidgets('a picture no larger than the screen is read once', (
    tester,
  ) async {
    final s = viewerServices(entries);
    await pumpApp(tester, services: s);
    await open(tester, p1);
    await tester.tap(pageOf(p1));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(pageOf(p1));
    await tester.pumpAndSettle();
    expect(fakePhone(s).pictureEdges.where((c) => c.startsWith('p1@')), [
      'p1@${screenEdge(tester)}',
    ]);
  });

  testWidgets('an error reading the phone shows the thumbnail, not "gone"', (
    tester,
  ) async {
    final s = viewerServices(entries);
    final edges = <int>[];
    fakePhone(s)
      ..failing.add('p1')
      ..onThumbnail = (id, edge) => edges.add(edge);
    await pumpApp(tester, services: s);
    await open(tester, p1);
    expect(find.text(goneNote), findsNothing);
    expect(edges, contains(fallbackEdge));
  });

  testWidgets('a picture with nothing to show says so', (tester) async {
    final s = viewerServices(entries);
    fakePhone(s)
      ..pictures.remove('p1')
      ..thumbnailBytes = null;
    await pumpApp(tester, services: s);
    await open(tester, p1);
    expect(find.text('This picture cannot be shown.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('a tap while the timeline refreshes still opens the picture', (
    tester,
  ) async {
    await pumpApp(tester, services: viewerServices(entries));
    // The list the tile was built from was replaced: equal pictures, other objects.
    final fresh = [
      for (final e in entries)
        TimelineEntry(state: e.state, phone: e.phone, server: e.server),
    ];
    openViewer(tester.element(find.byType(PhotosTab)), fresh, p2);
    await tester.pumpAndSettle();
    expect(pageOf(p2), findsOneWidget);
  });

  testWidgets('closing the viewer frees its picture', (tester) async {
    await pumpApp(tester, services: viewerServices(entries));
    await open(tester, p1);
    final provider = tester
        .widget<Image>(
          find.descendant(
            of: find.byType(PictureView),
            matching: find.byType(Image),
          ),
        )
        .image;
    final key = (await tester.runAsync(
      () => provider.obtainKey(ImageConfiguration.empty),
    ))!;
    expect(imageCache.statusForKey(key).untracked, isFalse);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(imageCache.statusForKey(key).untracked, isTrue);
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
