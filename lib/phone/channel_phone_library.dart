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
    _ => PhoneAccess.denied,
  };

  @override
  Future<PhoneAccess> access() async =>
      _parse(await _channel.invokeMethod<String>('access'));

  @override
  Future<PhoneAccess> request() async =>
      _parse(await _channel.invokeMethod<String>('request'));

  Future<bool> get _allowed async => await access() != PhoneAccess.denied;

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
}
