import 'package:flutter/widgets.dart';

import 'core/channel_core.dart';
import 'core/core.dart';
import 'core/fake_core.dart';
import 'phone/channel_phone_library.dart';
import 'phone/fake_phone_library.dart';
import 'phone/phone_library.dart';
import 'photos/thumbnail_cache.dart';
import 'photos/timeline_model.dart';
import 'selection/selection.dart';
import 'settings/browser.dart';
import 'settings/nextcloud_poller.dart';
import 'settings/pending_login.dart';
import 'theme/appearance.dart';

/// What the app's widgets use: the core, the phone's library, the browser and
/// the settings. Tests build it with [Services.fake]; the app with
/// [Services.real].
class Services {
  Services({
    required this.core,
    required this.phone,
    required this.appearance,
    required this.browser,
    required this.pending,
  }) : timeline = TimelineModel(core: core, phone: phone),
       thumbnails = ThumbnailCache();

  /// Services over fakes, for tests.
  factory Services.fake({
    Appearance appearance = Appearance.dark,
    Core? core,
    PhoneLibrary? phone,
    Browser? browser,
    PendingLogin? pending,
  }) => Services(
    core: core ?? FakeCore(),
    phone: phone ?? FakePhoneLibrary(),
    appearance: AppearanceSetting.memory(appearance),
    browser: browser ?? SystemBrowser(),
    pending: pending ?? PendingLogin.memory(),
  );

  /// The real services.
  static Future<Services> real() async => Services(
    core: ChannelCore(),
    phone: ChannelPhoneLibrary(),
    appearance: await AppearanceSetting.load(),
    browser: SystemBrowser(),
    pending: await PendingLogin.load(),
  );

  final Core core;
  final PhoneLibrary phone;
  final AppearanceSetting appearance;

  /// The system browser, for signing in.
  final Browser browser;

  /// The browser sign-in in progress, across restarts.
  final PendingLogin pending;

  /// The merged timeline, shared by Photos and Library.
  final TimelineModel timeline;

  /// Thumbnails in memory.
  final ThumbnailCache thumbnails;

  /// The Photos tab's selection (the Shell swaps its tab bar for the
  /// selection bar while it is active).
  final Selection selection = Selection();

  /// The Nextcloud browser login being polled, if any: one at a time.
  final ValueNotifier<NextcloudPoller?> nextcloudLogin = ValueNotifier(null);

  /// The services of the app around [context].
  static Services of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ServicesScope>()!.services;
}

/// Hands [services] down the widget tree.
class ServicesScope extends InheritedWidget {
  const ServicesScope({
    super.key,
    required this.services,
    required super.child,
  });

  final Services services;

  @override
  bool updateShouldNotify(ServicesScope oldWidget) =>
      services != oldWidget.services;
}
