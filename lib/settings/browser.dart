import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:url_launcher/url_launcher.dart';

/// The user closed the browser before the sign-in finished.
class BrowserClosed implements Exception {
  const BrowserClosed();
}

/// The system browser, for signing in.
abstract class Browser {
  /// Opens [url] in the browser (Nextcloud's Login Flow).
  Future<bool> open(Uri url);

  /// Opens [url] in a Custom Tab and returns the address the sign-in ends
  /// on (scheme [callbackScheme]); throws [BrowserClosed] when the user closes
  /// it.
  Future<String> authenticate(String url, String callbackScheme);
}

/// The real browser: url_launcher and flutter_web_auth_2 (Custom Tabs).
class SystemBrowser implements Browser {
  @override
  Future<bool> open(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  @override
  Future<String> authenticate(String url, String callbackScheme) async {
    try {
      return await FlutterWebAuth2.authenticate(
        url: url,
        callbackUrlScheme: callbackScheme,
      );
    } on Exception catch (e) {
      if (e.toString().contains('CANCELED')) throw const BrowserClosed();
      rethrow;
    }
  }
}
