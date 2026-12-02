import 'package:shared_preferences/shared_preferences.dart';

/// Which browser sign-in is in progress ("oidc" or "nextcloud"), kept across a
/// restart of the app. It holds no secret: the login itself is in the core's
/// secret store.
class PendingLogin {
  PendingLogin._(this._prefs);

  /// A store that is not saved, for tests.
  PendingLogin.memory() : _prefs = null;

  static const _key = 'pending_login';
  final SharedPreferences? _prefs;
  String? _value;

  static Future<PendingLogin> load() async =>
      PendingLogin._(await SharedPreferences.getInstance());

  Future<String?> get() async =>
      _prefs == null ? _value : _prefs.getString(_key);

  Future<void> set(String? kind) async {
    if (_prefs == null) {
      _value = kind;
    } else if (kind == null) {
      await _prefs.remove(_key);
    } else {
      await _prefs.setString(_key, kind);
    }
  }
}
