import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart';

import 'core.dart';

/// The core through the app's Kotlin bridge (CoreBridge.kt).
class ChannelCore implements Core {
  ChannelCore([this._channel = const MethodChannel('xyz.odraz.ogram/core')]);

  final MethodChannel _channel;

  Future<T> _call<T>(
    String method, [
    Map<String, Object?> args = const {},
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, {'op': '', ...args}) as T;
    } on PlatformException catch (e) {
      throw CoreException(e.code, e.message ?? '');
    }
  }

  Future<dynamic> _json(
    String method, [
    Map<String, Object?> args = const {},
  ]) async => jsonDecode(await _call<String>(method, args));

  Map<String, dynamic> _map(dynamic j) => (j as Map).cast<String, dynamic>();

  @override
  Future<Server?> server() async {
    final j = await _json('server');
    return j == null ? null : Server.fromJson(_map(j));
  }

  @override
  Future<Server> connectForm(
    String adapter,
    String method,
    Map<String, String> values,
  ) async => Server.fromJson(
    _map(
      await _json('connectForm', {
        'adapter': adapter,
        'method': method,
        'values': jsonEncode(values),
      }),
    ),
  );

  @override
  Future<String> beginOIDC(
    String adapter,
    String serverUrl,
    String clientId,
    String redirectUri,
  ) => _call<String>('beginOIDC', {
    'adapter': adapter,
    'serverURL': serverUrl,
    'clientID': clientId,
    'redirectURI': redirectUri,
  });

  @override
  Future<Server> completeOIDC(String callbackUrl) async => Server.fromJson(
    _map(await _json('completeOIDC', {'callbackURL': callbackUrl})),
  );

  @override
  Future<String> beginNextcloud(String serverUrl, String appName) =>
      _call<String>('beginNextcloud', {
        'serverURL': serverUrl,
        'appName': appName,
      });

  @override
  Future<NextcloudPoll> pollNextcloud() async =>
      NextcloudPoll.fromJson(_map(await _json('pollNextcloud')));

  @override
  Future<void> cancelLogin() => _call<void>('cancelLogin');

  @override
  Future<void> removeServer() => _call<void>('removeServer');

  @override
  Future<PhotosFolder> photosFolder() async =>
      PhotosFolder.fromJson(_map(await _json('photosFolder')));

  @override
  Future<void> setPhotosFolder(String folder) =>
      _call<void>('setPhotosFolder', {'folder': folder});

  @override
  Future<List<Folder>> listFolders(String path) async =>
      Folder.listFromJson(await _json('listFolders', {'path': path}));

  @override
  Future<Timeline> timeline(List<Asset> phone, {required String op}) async {
    // A big library is megabytes of JSON each way: off the UI isolate.
    final assets = await Isolate.run(
      () => jsonEncode([for (final a in phone) a.toJson()]),
    );
    final raw = await _call<String>('timeline', {'op': op, 'assets': assets});
    return Isolate.run(
      () => Timeline.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>()),
    );
  }

  @override
  Future<Uint8List> thumbnail(String path, String etag, int edge) =>
      _call<Uint8List>('thumbnail', {'path': path, 'etag': etag, 'edge': edge});

  @override
  Future<Uint8List> archiveThumbnail(String id) =>
      _call<Uint8List>('archiveThumbnail', {'id': id});

  @override
  Future<String> mkdir(String parent, String name) =>
      _call<String>('mkdir', {'parent': parent, 'name': name});

  @override
  Future<BackupResult> backup(Asset asset, {required String op}) async =>
      BackupResult.fromJson(
        _map(
          await _json('backup', {
            'op': op,
            'asset': jsonEncode(asset.toJson()),
          }),
        ),
      );

  @override
  Future<void> deleteServer(String path, String etag, {required String op}) =>
      _call<void>('deleteServer', {'op': op, 'path': path, 'etag': etag});

  @override
  Future<SyncSettings> settings() async =>
      SyncSettings.fromJson(_map(await _json('settings')));

  @override
  Future<void> cancel(String op) => _call<void>('cancel', {'op': op});
}
