import 'package:flutter/widgets.dart';

/// What the app's widgets use: the core, the phone's library, the settings.
/// Tests build it with [Services.fake]; the app with [Services.real].
class Services {
  Services._();

  /// Services over fakes, for tests.
  factory Services.fake() => Services._();

  /// The real services (filled in by the following tasks).
  factory Services.real() => Services._();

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
