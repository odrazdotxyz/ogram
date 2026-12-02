import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The theme the user chose.
enum Appearance { system, light, dark, oled }

/// The saved appearance (shared_preferences, key "appearance").
class AppearanceSetting extends ValueNotifier<Appearance> {
  AppearanceSetting._(super.value, this._prefs);

  static const _key = 'appearance';
  final SharedPreferences? _prefs;

  static Future<AppearanceSetting> load() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(_key);
    final a =
        Appearance.values.where((v) => v.name == name).firstOrNull ??
        Appearance.system;
    return AppearanceSetting._(a, prefs);
  }

  /// A setting that is not saved, for tests.
  AppearanceSetting.memory([Appearance a = Appearance.system])
    : _prefs = null,
      super(a);

  Future<void> set(Appearance a) async {
    value = a;
    await _prefs?.setString(_key, a.name);
  }
}
