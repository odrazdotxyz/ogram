// A walk through the screens with screenshots (tool/e2e_android.sh screens):
// the first start, Settings, Add a connection, the folder picker, Photos in
// the three themes, Library and Archive, the viewer (a picture, its Info in
// the three themes, a video), against the throwaway Nextcloud.
// Each screenshot, at 1:1 (390 x 844 on the test phone), is printed as base64
// lines "OGRAMSHOT <name> <part>/<parts> <data>" that the script reassembles:
// flutter test uninstalls the app, so files on the phone would be lost.
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ogram/app.dart';
import 'package:ogram/services.dart';
import 'package:ogram/theme/appearance.dart';

import 'package:ogram/viewer/viewer_page.dart';

import 'app_test.dart' show pumpUntil, pumpUntilGone;

const url = String.fromEnvironment('NEXTCLOUD_URL');
const user = String.fromEnvironment('NEXTCLOUD_USER');
const password = String.fromEnvironment('NEXTCLOUD_PASSWORD');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const frame = Key('screens');

  testWidgets('screens', (tester) async {
    if (url.isEmpty) {
      markTestSkipped('NEXTCLOUD_URL is not set');
      return;
    }
    // The viewer's tiles are found by their labels.
    final semantics = tester.ensureSemantics();
    final s = await Services.real();
    if (await s.core.server() != null) {
      await s.core.removeServer();
    }
    await s.appearance.set(Appearance.dark);
    await tester.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: OgramApp(services: s),
      ),
    );

    Future<void> shot(String name) async {
      // Several frames: the theme animates, and thumbnails arrive.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(frame),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final data = base64Encode(png!.buffer.asUint8List());
        const part = 2000; // logcat cuts long lines
        final parts = (data.length + part - 1) ~/ part;
        for (var i = 0; i < parts; i++) {
          final end = (i + 1) * part < data.length
              ? (i + 1) * part
              : data.length;
          // ignore: avoid_print
          print(
            'OGRAMSHOT $name ${i + 1}/$parts ${data.substring(i * part, end)}',
          );
        }
      });
    }

    await pumpUntil(tester, find.text('Photos'));
    await shot('01-first-start-photos');

    await tester.tap(find.byTooltip('Settings').first);
    await pumpUntil(tester, find.text('Add a connection'));
    await shot('02-settings');
    await tester.tap(find.text('Add a connection'));
    await pumpUntil(tester, find.text('Nextcloud'));
    await tester.tap(find.text('Nextcloud'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Server address'),
      url,
    );
    await tester.pump();
    await shot('03-add-connection');
    await tester.tap(find.text('Use an app password'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'User name'), user);
    await tester.enterText(
      find.widgetWithText(TextField, 'App password'),
      password,
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await pumpUntil(tester, find.text('Use /Photos/ogram'));
    await shot('04-folder-picker');
    await tester.tap(find.text('Use /Photos/ogram'));
    await pumpUntil(tester, find.text('Photos'));

    final one = (await s.phone.assets()).firstWhere(
      (a) => a.name == 'ogram-e2e-phone-1.jpg',
    );
    await s.core.backup(
      one.withPath((await s.phone.exportPath(one.id))!),
      op: 'shots-backup',
    );
    await s.timeline.refresh();
    await pumpUntil(
      tester,
      find.bySemanticsLabel(RegExp('ogram-e2e-server.jpg')),
    );
    for (final a in [Appearance.light, Appearance.dark, Appearance.oled]) {
      await s.appearance.set(a);
      await shot('05-photos-${a.name}');
    }
    await s.appearance.set(Appearance.dark);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Library'),
      ),
    );
    await pumpUntil(tester, find.text('On your server'));
    await shot('06-library');
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Archive'),
      ),
    );
    await shot('07-archive');

    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Photos'),
      ),
    );
    await pumpUntil(
      tester,
      find.bySemanticsLabel(RegExp('ogram-e2e-portrait.jpg')),
    );
    await tester.tap(find.bySemanticsLabel(RegExp('ogram-e2e-portrait.jpg')));
    await pumpUntil(tester, find.byTooltip('Info'));
    await shot('08-viewer-picture');
    for (final a in [Appearance.light, Appearance.dark, Appearance.oled]) {
      await s.appearance.set(a);
      await tester.tap(find.byTooltip('Info'));
      await pumpUntil(tester, find.byKey(const ValueKey('info:Taken')));
      await shot('09-viewer-info-${a.name}');
      await tester.tapAt(const Offset(200, 60));
      await tester.pump(const Duration(seconds: 1));
    }
    await s.appearance.set(Appearance.dark);
    await tester.tap(find.byTooltip('Close'));
    await pumpUntilGone(tester, find.byType(ViewerPage));
    await tester.tap(find.bySemanticsLabel(RegExp('ogram-e2e-clip.mp4')));
    await pumpUntil(tester, find.byTooltip('Play'));
    await tester.tap(find.byTooltip('Play'));
    await tester.pump(const Duration(seconds: 1));
    await shot('10-viewer-video');
    await tester.tap(find.byTooltip('Close'));
    await s.core.removeServer();
    semantics.dispose();
  });
}
