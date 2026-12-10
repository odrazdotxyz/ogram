import 'dart:convert';

import 'package:flutter/services.dart';

import '../core/models.dart';
import 'phone_library.dart';

/// The phone's library through the app's Kotlin MediaBridge (MediaStore).
class ChannelPhoneLibrary implements PhoneLibrary {
  ChannelPhoneLibrary([
    this._channel = const MethodChannel('xyz.odraz.ogram/media'),
  ]);

  final MethodChannel _channel;

  PhoneAccess _parse(String? s) => switch (s) {
    'granted' => PhoneAccess.granted,
    'limited' => PhoneAccess.limited,
    'blocked' => PhoneAccess.blocked,
    _ => PhoneAccess.denied,
  };

  @override
  Future<PhoneAccess> access() async =>
      _parse(await _channel.invokeMethod<String>('access'));

  @override
  Future<PhoneAccess> request() async =>
      _parse(await _channel.invokeMethod<String>('request'));

  @override
  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');

  Future<bool> get _allowed async {
    final a = await access();
    return a == PhoneAccess.granted || a == PhoneAccess.limited;
  }

  @override
  Future<List<Asset>> assets() async {
    if (!await _allowed) return const [];
    final raw = await _channel.invokeMethod<String>('assets') ?? '[]';
    return [
      for (final j in jsonDecode(raw) as List)
        Asset.fromJson((j as Map).cast<String, dynamic>()),
    ];
  }

  @override
  Future<List<PhoneFolder>> folders() async {
    if (!await _allowed) return const [];
    final raw = await _channel.invokeMethod<String>('folders') ?? '[]';
    return sortFolders([
      for (final j in jsonDecode(raw) as List)
        PhoneFolder(
          id: j['id'] as String,
          name: j['name'] as String,
          count: (j['count'] as num).toInt(),
        ),
    ]);
  }

  @override
  Future<Uint8List?> thumbnail(String id, int edge) =>
      _channel.invokeMethod<Uint8List>('thumbnail', {'id': id, 'edge': edge});

  @override
  Future<String?> exportPath(String id) =>
      _channel.invokeMethod<String>('export', {'id': id});

  @override
  Future<void> release(String id) =>
      _channel.invokeMethod<void>('release', {'id': id});

  @override
  Future<PhoneDetails?> details(String id) async {
    final raw = await _channel.invokeMethod<String>('details', {'id': id});
    if (raw == null) return null;
    return PhoneDetails.fromJson(
      (jsonDecode(raw) as Map).cast<String, dynamic>(),
    );
  }

  @override
  Future<Uint8List?> picture(String id, {int edge = maxPictureEdge}) =>
      _channel.invokeMethod<Uint8List>('picture', {'id': id, 'edge': edge});

  @override
  Future<Uint8List?> firstFrame(String id, {required int edge}) =>
      _channel.invokeMethod<Uint8List>('frame', {'id': id, 'edge': edge});

  @override
  Future<bool> share(String id) async =>
      await _channel.invokeMethod<bool>('share', {'id': id}) ?? false;
}
