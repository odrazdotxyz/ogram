import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/phone/phone_library.dart';
import 'package:ogram/services.dart';
import 'package:ogram/settings/add_connection_page.dart';
import 'package:ogram/settings/browser.dart';
import 'package:ogram/settings/pending_login.dart';
import 'package:ogram/theme/appearance.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers.dart';

class FakeBrowser implements Browser {
  final opened = <Uri>[];
  String?
  callback; // what authenticate returns; null: the user closed the browser

  @override
  Future<bool> open(Uri url) async {
    opened.add(url);
    return true;
  }

  @override
  Future<String> authenticate(String url, String callbackScheme) async {
    opened.add(Uri.parse(url));
    if (callback == null) throw const BrowserClosed();
    return callback!;
  }
}

const nc = Server(
  adapter: 'nextcloud',
  url: 'https://nc.example',
  label: '',
  method: 'app-password',
  driveId: 'personal',
  ownerId: 'alice',
);

({Services s, FakeCore core, FakeBrowser browser}) make({
  Server? connected,
  Appearance a = Appearance.dark,
}) {
  final core = FakeCore()..connected = connected;
  final browser = FakeBrowser();
  final s = Services.fake(
    core: core,
    appearance: a,
    browser: browser,
    pending: PendingLogin.memory(),
  );
  return (s: s, core: core, browser: browser);
}

Future<void> openAdd(WidgetTester tester, Services s) async {
  await pumpApp(tester, services: s);
  await tester.tap(find.byTooltip('Settings').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Add a connection'));
  await tester.pumpAndSettle();
}

Future<void> address(WidgetTester tester, String kind, String url) async {
  await tester.tap(find.text(kind));
  await tester.pumpAndSettle();
  await tester.enterText(find.widgetWithText(TextField, 'Server address'), url);
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('form logins send the right adapter, method and fields', (
    tester,
  ) async {
    for (final c in [
      (
        'OpenCloud',
        'Use an app token',
        'connectForm:opencloud:app-token:password,url,username',
      ),
      (
        'Nextcloud',
        'Use an app password',
        'connectForm:nextcloud:app-password:password,url,username',
      ),
      ('WebDAV', null, 'connectForm:webdav:basic:password,url,username'),
    ]) {
      await tester.pumpWidget(const SizedBox()); // a fresh app for each kind
      final m = make();
      await openAdd(tester, m.s);
      await address(tester, c.$1, 'https://cloud.example');
      if (c.$2 != null) {
        await tester.tap(find.text(c.$2!));
        await tester.pumpAndSettle();
      }
      await tester.enterText(
        find.widgetWithText(TextField, 'User name'),
        'alice',
      );
      await tester.enterText(
        find.widgetWithText(
          TextField,
          c.$1 == 'OpenCloud'
              ? 'App token'
              : (c.$1 == 'Nextcloud' ? 'App password' : 'Password'),
        ),
        's3cret',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
      await tester.pumpAndSettle();
      expect(m.core.calls, contains(c.$3), reason: c.$1);
    }
  });

  testWidgets('errors are told by their code', (tester) async {
    final m = make();
    await openAdd(tester, m.s);
    await address(tester, 'WebDAV', 'https://cloud.example');
    await tester.enterText(
      find.widgetWithText(TextField, 'User name'),
      'alice',
    );
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'wrong');
    for (final c in {
      'auth': 'The server did not accept these details',
      'offline': 'The server cannot be reached',
      'invalid': 'Check the address',
      'unsupported': 'This server does not tell whose drive this is',
      'checksum': 'Something went wrong (checksum)',
    }.entries) {
      m.core.failWith = c.key;
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
      await tester.pumpAndSettle();
      expect(find.text(c.value), findsOneWidget, reason: c.key);
    }
  });

  testWidgets('a bad address is refused before anything is sent', (
    tester,
  ) async {
    final m = make();
    await openAdd(tester, m.s);
    await address(tester, 'WebDAV', 'cloud.example');
    expect(
      find.text('An address like https://cloud.example.org'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Connect'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('OpenCloud in the browser', (tester) async {
    final m = make();
    m.browser.callback = 'xyz.odraz.ogram:/oauth2redirect?code=c&state=s';
    await openAdd(tester, m.s);
    await address(tester, 'OpenCloud', 'https://oc.example');
    await tester.tap(find.text('Sign in with the browser'));
    await tester.pumpAndSettle();
    expect(
      m.core.calls,
      containsAllInOrder([
        'beginOIDC:opencloud:ogram:xyz.odraz.ogram:/oauth2redirect',
        'completeOIDC',
      ]),
    );
    expect(await m.s.pending.get(), isNull);
  });

  testWidgets('OpenCloud: the browser closed cancels the login', (
    tester,
  ) async {
    final m = make();
    await openAdd(tester, m.s);
    await address(tester, 'OpenCloud', 'https://oc.example');
    await tester.tap(find.text('Sign in with the browser'));
    await tester.pumpAndSettle();
    expect(m.core.calls, contains('cancelLogin'));
    expect(m.core.connected, isNull);
    expect(await m.s.pending.get(), isNull);
  });

  testWidgets('Nextcloud in the browser polls, and resumes after a restart', (
    tester,
  ) async {
    final m = make();
    var polls = 0;
    m.core.onPoll = () => ++polls < 3
        ? const NextcloudPoll(done: false)
        : const NextcloudPoll(done: true, server: nc);
    await openAdd(tester, m.s);
    await address(tester, 'Nextcloud', 'https://nc.example');
    await tester.tap(find.text('Sign in with the browser'));
    await tester.pump();
    expect(
      m.browser.opened.single.toString(),
      'https://nc.example/login/v2/flow',
    );
    expect(await m.s.pending.get(), 'nextcloud');
    // the app is stopped here and started again
    await tester.pumpWidget(const SizedBox());
    final again = Services.fake(
      core: m.core,
      browser: m.browser,
      pending: m.s.pending,
    );
    await pumpApp(tester, services: again);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.pumpAndSettle();
    expect(m.core.connected, isNotNull);
    expect(await again.pending.get(), isNull);
  });

  testWidgets('a pending OpenCloud login is dropped on start', (tester) async {
    final m = make();
    await m.s.pending.set('oidc');
    await pumpApp(tester, services: m.s);
    expect(m.core.calls, contains('cancelLogin'));
    expect(await m.s.pending.get(), isNull);
  });

  testWidgets('after connecting, the Photos folder is chosen', (tester) async {
    final m = make();
    m.core.folders = {
      '/': const [Folder(name: 'Pictures', path: '/Pictures')],
      '/Pictures': const [Folder(name: 'Camera', path: '/Pictures/Camera')],
    };
    await openAdd(tester, m.s);
    await address(tester, 'WebDAV', 'https://cloud.example');
    await tester.enterText(
      find.widgetWithText(TextField, 'User name'),
      'alice',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      's3cret',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Your Photos folder'), findsOneWidget);
    await tester.tap(find.text('Pictures'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose this folder'));
    await tester.pumpAndSettle();
    expect(m.core.calls, contains('setPhotosFolder:/Pictures'));
  });

  testWidgets('or the default folder', (tester) async {
    final m = make();
    await openAdd(tester, m.s);
    await address(tester, 'WebDAV', 'https://cloud.example');
    await tester.enterText(
      find.widgetWithText(TextField, 'User name'),
      'alice',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      's3cret',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use /Photos/ogram'));
    await tester.pumpAndSettle();
    expect(
      m.core.calls,
      containsAllInOrder([
        'mkdir:/:Photos',
        'mkdir:/Photos:ogram',
        'setPhotosFolder:/Photos/ogram',
      ]),
    );
  });

  testWidgets('removing the connection asks first', (tester) async {
    final m = make(connected: nc);
    await pumpApp(tester, services: m.s);
    await tester.tap(find.byTooltip('Settings').first);
    await tester.pumpAndSettle();
    expect(find.text('nc.example'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(m.core.calls, isNot(contains('removeServer')));
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Remove'),
      ),
    );
    await tester.pumpAndSettle();
    expect(m.core.calls, contains('removeServer'));
    expect(find.text('Add a connection'), findsOneWidget);
  });

  testWidgets('the appearance changes the theme', (tester) async {
    final m = make();
    await pumpApp(tester, services: m.s);
    await tester.tap(find.byTooltip('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OLED'));
    await tester.pumpAndSettle();
    expect(m.s.appearance.value, Appearance.oled);
    expect(
      Theme.of(tester.element(find.text('OLED'))).scaffoldBackgroundColor,
      const Color(0xFF000000),
    );
  });

  group('Delete without asking', () {
    Future<FakePhoneLibrary> openSettings(
      WidgetTester tester,
      MediaManagement m,
    ) async {
      final phone = FakePhoneLibrary()..management = m;
      await pumpApp(tester, services: Services.fake(phone: phone));
      await tester.tap(find.byTooltip('Settings').first);
      await tester.pumpAndSettle();
      return phone;
    }

    testWidgets('not allowed: Android asks; a tap opens its page', (
      tester,
    ) async {
      final phone = await openSettings(tester, MediaManagement.notAllowed);
      expect(find.text('Delete without asking'), findsOneWidget);
      expect(find.text('Android asks before each delete'), findsOneWidget);
      await tester.tap(find.text('Delete without asking'));
      await tester.pumpAndSettle();
      expect(phone.managementOpened, 1);
    });

    testWidgets('allowed', (tester) async {
      await openSettings(tester, MediaManagement.allowed);
      expect(find.text('Allowed'), findsOneWidget);
    });

    testWidgets('Android 11 has no such row', (tester) async {
      await openSettings(tester, MediaManagement.unavailable);
      expect(find.text('Delete without asking'), findsNothing);
    });

    testWidgets('it reads again when the app comes back', (tester) async {
      final phone = await openSettings(tester, MediaManagement.notAllowed);
      phone.management = MediaManagement.allowed;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Allowed'), findsOneWidget);
    });

    testWidgets('the note no longer names the trash', (tester) async {
      await openSettings(tester, MediaManagement.notAllowed);
      await tester.scrollUntilVisible(
        find.text('Sync and the archive storage come in a later version.'),
        200,
      );
      expect(find.textContaining('Trash'), findsNothing);
    });
  });

  testWidgets('a password is never kept in the preferences', (tester) async {
    final m = make();
    m.core.onPoll = () => const NextcloudPoll(done: true, server: nc);
    await openAdd(tester, m.s);
    await address(tester, 'WebDAV', 'https://cloud.example');
    await tester.enterText(
      find.widgetWithText(TextField, 'User name'),
      'alice',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'Sup3r-Secret',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys()) {
      expect('${prefs.get(k)}', isNot(contains('Sup3r-Secret')), reason: k);
    }
  });

  for (final a in themes) {
    testWidgets('Settings and Add a connection in ${a.name} with large text', (
      tester,
    ) async {
      final m = make(a: a);
      await pumpApp(tester, services: m.s, textScale: 2.0);
      await tester.tap(find.byTooltip('Settings').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final handle = tester.ensureSemantics();
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await tester.tap(find.text('Add a connection'));
      await tester.pumpAndSettle();
      await address(tester, 'Nextcloud', 'https://nc.example');
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      handle.dispose();
    });
  }

  test('an address is checked', () {
    expect(checkAddress('https://cloud.example.org'), isNull);
    expect(checkAddress('http://192.168.1.2:8080/nextcloud'), isNull);
    expect(checkAddress('cloud.example.org'), isNotNull);
    expect(checkAddress('https://user:pw@cloud.example.org'), isNotNull);
    expect(checkAddress('ftp://cloud.example.org'), isNotNull);
  });
}
