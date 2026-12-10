// End to end on an Android emulator against a throwaway Nextcloud: run it with
// tool/e2e_android.sh, which prepares the server and the phone's pictures.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:ogram/app.dart';
import 'package:ogram/services.dart';
import 'package:ogram/viewer/viewer_page.dart';

const url = String.fromEnvironment('NEXTCLOUD_URL');
const user = String.fromEnvironment('NEXTCLOUD_USER');
const password = String.fromEnvironment('NEXTCLOUD_PASSWORD');

Future<void> pumpUntil(
  WidgetTester tester,
  Finder f, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (f.evaluate().isNotEmpty) return;
  }
  final shown = tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data)
      .whereType<String>()
      .toList();
  throw TestFailure('timed out waiting for $f; the screen shows: $shown');
}

/// Pumps until [f] finds nothing (a page that is closing has gone).
Future<void> pumpUntilGone(WidgetTester tester, Finder f) async {
  final end = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (f.evaluate().isEmpty) return;
  }
  throw TestFailure('timed out waiting for $f to go');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('connect Nextcloud, see phone and server pictures together', (
    tester,
  ) async {
    if (url.isEmpty) {
      markTestSkipped('NEXTCLOUD_URL is not set (run tool/e2e_android.sh)');
      return;
    }
    final semantics = tester.ensureSemantics();
    final s = await Services.real();
    if (await s.core.server() != null) {
      await s.core.removeServer(); // an earlier run
    }
    await tester.pumpWidget(OgramApp(services: s));
    await tester.pump(const Duration(seconds: 1));

    // Settings → Add a connection → Nextcloud with an app password.
    await tester.tap(find.byTooltip('Settings').first);
    await pumpUntil(tester, find.text('Add a connection'));
    await tester.tap(find.text('Add a connection'));
    await pumpUntil(tester, find.text('Nextcloud'));
    await tester.tap(find.text('Nextcloud'));
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextField, 'Server address'),
      url,
    );
    await tester.pump();
    await tester.tap(find.text('Use an app password'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'User name'), user);
    await tester.enterText(
      find.widgetWithText(TextField, 'App password'),
      password,
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));

    // The Photos folder: /Photos/ogram, where the server-only picture waits.
    await pumpUntil(tester, find.text('Use /Photos/ogram'));
    await tester.tap(find.text('Use /Photos/ogram'));
    await pumpUntil(tester, find.text('Photos'));

    // Back up one of the two phone pictures through the real bridge.
    final assets = await s.phone.assets();
    final one = assets.firstWhere((a) => a.name == 'ogram-e2e-phone-1.jpg');
    final path = await s.phone.exportPath(one.id);
    expect(path, isNotNull);
    final res = await s.core.backup(one.withPath(path!), op: 'e2e-backup');
    expect(res.serverPath, startsWith('/Photos/ogram/'));
    await s.timeline.refresh();
    await tester.pump(const Duration(seconds: 1));

    await pumpUntil(
      tester,
      find.bySemanticsLabel(RegExp('ogram-e2e-server.jpg, On the server')),
    );
    expect(
      find.bySemanticsLabel(
        RegExp('ogram-e2e-phone-1.jpg, On phone and server'),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('ogram-e2e-phone-2.jpg, On this phone')),
      findsOneWidget,
    );

    // A server-only picture deleted from the Server view leaves the server
    // (tool/e2e_android.sh checks it with a PROPFIND afterwards).
    await tester.tap(find.text('All'));
    await pumpUntil(tester, find.text('Server'));
    await tester.tap(find.text('Server').last);
    await pumpUntil(
      tester,
      find.bySemanticsLabel(RegExp('ogram-e2e-server-2.jpg, On the server')),
    );
    await tester.longPress(
      find.bySemanticsLabel(RegExp('ogram-e2e-server-2.jpg, On the server')),
    );
    await pumpUntil(tester, find.text('1 selected'));
    await tester.tap(find.byTooltip('Delete'));
    await pumpUntil(tester, find.text('Move to trash'));
    await tester.tap(find.text('Move to trash'));
    await pumpUntil(tester, find.text("Moved to your server's trash"));
    // Its note would cover the viewer's controls below.
    await pumpUntilGone(tester, find.byType(SnackBar));
    await pumpUntilGone(
      tester,
      find.bySemanticsLabel(RegExp('ogram-e2e-server-2.jpg')),
    );
    expect(
      find.bySemanticsLabel(RegExp('ogram-e2e-server.jpg, On the server')),
      findsOneWidget,
    );
    await tester.tap(find.text('Server').first);
    await pumpUntil(tester, find.text('All'));
    await tester.tap(find.text('All').last);
    await pumpUntil(
      tester,
      find.bySemanticsLabel(RegExp('ogram-e2e-phone-2.jpg, On this phone')),
    );

    // The viewer: a portrait photo opens upright, its Info says so; a video
    // plays from the phone.
    await tester.tap(
      find.bySemanticsLabel(RegExp('ogram-e2e-portrait.jpg, On this phone')),
    );
    await pumpUntil(tester, find.text('On this phone'));
    await tester.tap(find.byTooltip('Info'));
    await pumpUntil(tester, find.byKey(const ValueKey('info:Dimensions')));
    final dims = tester
        .widget<SelectableText>(
          find.descendant(
            of: find.byKey(const ValueKey('info:Dimensions')),
            matching: find.byType(SelectableText),
          ),
        )
        .data!;
    expect(dims, '480 × 640');
    await tester.tapAt(const Offset(200, 60)); // closes the sheet
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Close'));
    await pumpUntilGone(tester, find.byType(ViewerPage));
    await tester.tap(
      find.bySemanticsLabel(RegExp('ogram-e2e-clip.mp4, Video, On this phone')),
    );
    await pumpUntil(tester, find.byTooltip('Play'));
    // A portrait recording: Info has the sides as shown.
    await tester.tap(find.byTooltip('Info'));
    await pumpUntil(tester, find.byKey(const ValueKey('info:Dimensions')));
    expect(
      tester
          .widget<SelectableText>(
            find.descendant(
              of: find.byKey(const ValueKey('info:Dimensions')),
              matching: find.byType(SelectableText),
            ),
          )
          .data,
      '240 × 320',
    );
    await tester.tapAt(const Offset(200, 60)); // closes the sheet
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Play'));
    await pumpUntil(
      tester,
      find.textContaining(RegExp(r'^0:0[1-9] / 0:03$')),
      timeout: const Duration(seconds: 5),
    );
    await tester.tap(find.byTooltip('Close'));
    await pumpUntilGone(tester, find.byType(ViewerPage));

    // Library: both sections.
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Library'),
      ),
    );
    await pumpUntil(tester, find.text('On your server'));
    expect(find.text('On this phone'), findsOneWidget);
    expect(find.text('Camera'), findsWidgets);

    // Themes.
    await tester.tap(find.byTooltip('Settings').first);
    await pumpUntil(tester, find.text('OLED'));
    await tester.tap(find.text('OLED'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      Theme.of(tester.element(find.text('OLED'))).scaffoldBackgroundColor,
      const Color(0xFF000000),
    );
    await tester.tap(find.text('System'));
    await tester.pump(const Duration(milliseconds: 500));

    // Remove the connection.
    await tester.tap(find.text('Remove'));
    await pumpUntil(tester, find.byType(AlertDialog));
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Remove'),
      ),
    );
    await pumpUntil(tester, find.text('Add a connection'));
    expect(await s.core.server(), isNull);
    semantics.dispose();
  });
}
