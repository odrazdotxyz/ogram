// Tests for the final review's findings.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/phone/phone_library.dart';
import 'package:ogram/photos/photos_tab.dart';
import 'package:ogram/photos/thumbnail_cache.dart';
import 'package:ogram/photos/timeline_model.dart';
import 'package:ogram/services.dart';
import 'package:ogram/settings/errors.dart';
import 'package:ogram/settings/pending_login.dart';
import 'package:ogram/theme/palette.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers.dart';
import '../photos/fixtures.dart';
import '../settings/settings_test.dart' show FakeBrowser, address, openAdd;
import '../theme/theme_test.dart' show contrast;

final t = DateTime.now().subtract(const Duration(hours: 1));

class ThrowingPhone extends FakePhoneLibrary {
  @override
  Future<List<Asset>> assets() async =>
      throw PlatformException(code: 'other', message: 'SecurityException');
}

class BrokenBrowser extends FakeBrowser {
  @override
  Future<String> authenticate(String url, String callbackScheme) async =>
      throw PlatformException(code: 'NO_BROWSER');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Important 1
  test('a phone-side failure still shows the server, and says so', () async {
    final core = FakeCore()
      ..timelineResult = Timeline(
        entries: [serverOnly('/s.jpg', t)],
        partial: false,
      );
    final m = TimelineModel(core: core, phone: ThrowingPhone());
    await m.refresh();
    expect(core.timelineCalls.single, isEmpty);
    expect(m.count, 1);
    expect(m.error, 'phone');
  });

  // Important 2
  testWidgets('allow access after a permanent denial opens the settings', (
    tester,
  ) async {
    final phone = FakePhoneLibrary(
      access: PhoneAccess.denied,
      grantOnRequest: PhoneAccess.blocked,
    );
    await pumpApp(tester, services: Services.fake(phone: phone));
    await tester.tap(find.text('Allow access to your photos'));
    await tester.pumpAndSettle();
    expect(phone.settingsOpened, 1);
  });

  // Important 3
  test(
    'thumbnails: a few at a time, newest first, dropped when the tile goes',
    () async {
      final cache = ThumbnailCache(concurrency: 2);
      var running = 0, peak = 0;
      final started = <String>[];
      final gates = <String, Completer<Uint8List?>>{};
      Future<Uint8List?> load(String k) {
        started.add(k);
        running++;
        peak = running > peak ? running : peak;
        return (gates[k] = Completer<Uint8List?>()).future.whenComplete(
          () => running--,
        );
      }

      final futures = [
        for (var i = 0; i < 10; i++) cache.get('k$i', () => load('k$i')),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(started, ['k0', 'k1']);
      cache.cancel('k2'); // its tile was scrolled past
      gates['k0']!.complete(Uint8List.fromList([1]));
      await Future<void>.delayed(Duration.zero);
      expect(started.last, 'k9', reason: 'the newest request goes next');
      for (var i = 0; i < 12 && gates.values.any((g) => !g.isCompleted); i++) {
        for (final g in gates.values.where((g) => !g.isCompleted).toList()) {
          g.complete(Uint8List.fromList([1]));
        }
        await Future<void>.delayed(Duration.zero);
      }
      expect(peak, 2);
      expect(started, isNot(contains('k2')));
      expect(await futures[2], isNull);
    },
  );

  // Important 5
  testWidgets('a library spread over many days builds only what is seen', (
    tester,
  ) async {
    final entries = [
      for (var i = 0; i < 20000; i++)
        phoneOnly(
          'a$i',
          DateTime(2026, 12, 1).subtract(Duration(days: i ~/ 6)),
        ),
    ];
    final core = FakeCore()
      ..timelineResult = Timeline(entries: entries, partial: false);
    await pumpApp(tester, services: Services.fake(core: core));
    expect(
      find.byType(DayHeader, skipOffstage: false).evaluate().length,
      lessThan(60),
    );
  });

  test('a refresh notifies once, when it is done', () async {
    final m = TimelineModel(core: FakeCore(), phone: FakePhoneLibrary());
    var n = 0;
    m.addListener(() => n++);
    await m.refresh();
    expect(n, 1);
  });

  // Minor 1
  testWidgets(
    'Library: a filter change does not reload it, and offline keeps the folders',
    (tester) async {
      final core = FakeCore()
        ..connected = const Server(
          adapter: 'nextcloud',
          url: 'https://nc',
          label: '',
          method: '',
          driveId: '',
          ownerId: '',
        )
        ..photos = const PhotosFolder(folder: '/Photos', chosen: true)
        ..folders = {
          '/Photos': const [Folder(name: 'Trips', path: '/Photos/Trips')],
        };
      final s = Services.fake(core: core);
      await pumpApp(tester, services: s);
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Library'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Trips'), findsOneWidget);
      final before = core.calls.where((c) => c == 'server').length;
      s.timeline.show = Show.phone;
      await tester.pumpAndSettle();
      expect(core.calls.where((c) => c == 'server').length, before);
      core.failWith = 'offline';
      await s.timeline.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Trips'), findsOneWidget);
      expect(find.byTooltip('New folder'), findsOneWidget);
    },
  );

  // Minor 2
  test('error text is readable in every theme', () {
    for (final p in Palette.all) {
      expect(
        contrast(p.error, p.page),
        greaterThanOrEqualTo(4.5),
        reason: '${p.name} page',
      );
      expect(
        contrast(p.error, p.raised),
        greaterThanOrEqualTo(4.5),
        reason: '${p.name} raised',
      );
    }
  });

  // Minor 3
  testWidgets('a dropped OpenCloud login says so', (tester) async {
    final pending = PendingLogin.memory();
    await pending.set('oidc');
    await pumpApp(tester, services: Services.fake(pending: pending));
    expect(
      find.text('Sign-in was interrupted; start it again'),
      findsOneWidget,
    );
  });

  testWidgets('a resumed Nextcloud login shows and can be cancelled', (
    tester,
  ) async {
    final pending = PendingLogin.memory();
    await pending.set('nextcloud');
    final core = FakeCore();
    await pumpApp(
      tester,
      services: Services.fake(core: core, pending: pending),
    );
    expect(find.text('Finishing the Nextcloud sign-in…'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(core.calls, contains('cancelLogin'));
    expect(await pending.get(), isNull);
    expect(find.text('Finishing the Nextcloud sign-in…'), findsNothing);
  });

  // Minor 5
  test('errors fit where they happen', () {
    expect(
      errorText('exists', where: Where.folder),
      'A file of that name is in the way',
    );
    expect(errorText('exists'), 'A server is connected already');
  });

  // Minor 7
  test('folders of the same name are one row', () {
    final f = sortFolders(const [
      PhoneFolder(id: '1', name: 'Screenshots', count: 3),
      PhoneFolder(id: '2', name: 'Camera', count: 5),
      PhoneFolder(id: '3', name: 'Screenshots', count: 2),
    ]);
    expect(f.map((x) => '${x.name}:${x.count}'), ['Camera:5', 'Screenshots:5']);
  });

  // Minor 9
  testWidgets(
    'an OpenCloud sign-in the browser cannot start is cleaned up and told',
    (tester) async {
      final core = FakeCore();
      final s = Services.fake(
        core: core,
        browser: BrokenBrowser(),
        pending: PendingLogin.memory(),
      );
      await openAdd(tester, s);
      await address(tester, 'OpenCloud', 'https://oc.example');
      await tester.tap(find.text('Sign in with the browser'));
      await tester.pumpAndSettle();
      expect(core.calls, contains('cancelLogin'));
      expect(await s.pending.get(), isNull);
      expect(find.text('The browser could not be opened'), findsOneWidget);
    },
  );
}
