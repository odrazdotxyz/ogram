import 'dart:typed_data';

import 'core.dart';

/// A core for tests: answers from its fields, records the calls, and throws
/// [failWith] (a code) from every call while it is set.
class FakeCore implements Core {
  Server? connected;
  Timeline timelineResult = const Timeline(entries: [], partial: false);
  PhotosFolder photos = const PhotosFolder(folder: '', chosen: false);
  Map<String, List<Folder>> folders = {};

  /// Every [deleteServer] call, as "path@etag".
  final List<String> deletedServer = [];

  /// Paths whose [deleteServer] fails (code "other"), or finds the file
  /// changed since it was shown (code "changed").
  final Set<String> deleteServerFails = {};
  final Set<String> deleteServerChanged = {};
  NextcloudPoll Function() onPoll = () => const NextcloudPoll(done: false);
  Uint8List thumbnailBytes = Uint8List(0);
  String? failWith;
  final List<String> calls = [];
  final List<List<Asset>> timelineCalls = [];

  Future<T> _do<T>(String name, T Function() f) async {
    calls.add(name);
    if (failWith != null) throw CoreException(failWith!, 'fake failure');
    return f();
  }

  Server _server(String url) => Server(
    adapter: 'nextcloud',
    url: url,
    label: '',
    method: 'app-password',
    driveId: 'personal',
    ownerId: 'alice',
  );

  @override
  Future<Server?> server() => _do('server', () => connected);

  @override
  Future<Server> connectForm(
    String adapter,
    String method,
    Map<String, String> values,
  ) => _do(
    'connectForm:$adapter:$method:${(values.keys.toList()..sort()).join(',')}',
    () => connected = _server(values['url'] ?? ''),
  );

  @override
  Future<String> beginOIDC(
    String adapter,
    String serverUrl,
    String clientId,
    String redirectUri,
  ) => _do(
    'beginOIDC:$adapter:$clientId:$redirectUri',
    () => '$serverUrl/authorize?state=s',
  );

  @override
  Future<Server> completeOIDC(String callbackUrl) =>
      _do('completeOIDC', () => connected = _server('https://oidc.example'));

  @override
  Future<String> beginNextcloud(String serverUrl, String appName) =>
      _do('beginNextcloud', () => '$serverUrl/login/v2/flow');

  @override
  Future<NextcloudPoll> pollNextcloud() => _do('pollNextcloud', () {
    final p = onPoll();
    if (p.done) connected = p.server;
    return p;
  });

  @override
  Future<void> cancelLogin() => _do('cancelLogin', () {});

  @override
  Future<void> removeServer() => _do('removeServer', () => connected = null);

  @override
  Future<PhotosFolder> photosFolder() => _do('photosFolder', () => photos);

  @override
  Future<void> setPhotosFolder(String folder) => _do(
    'setPhotosFolder:$folder',
    () => photos = PhotosFolder(folder: folder, chosen: true),
  );

  @override
  Future<List<Folder>> listFolders(String path) =>
      _do('listFolders:$path', () => folders[path] ?? const []);

  /// When set, timeline calls wait for it, as a slow server does.
  Future<void>? timelineDelay;
  final Set<String> _running = {};

  @override
  Future<Timeline> timeline(List<Asset> phone, {required String op}) async {
    calls.add('timeline');
    // As the core: one call per operation name at a time.
    if (!_running.add(op)) {
      throw CoreException('exists', 'the operation "$op" is already running');
    }
    try {
      final result = timelineResult;
      timelineCalls.add(phone);
      if (timelineDelay != null) await timelineDelay;
      if (failWith != null) throw CoreException(failWith!, 'fake failure');
      return result;
    } finally {
      _running.remove(op);
    }
  }

  /// When set, a server thumbnail waits for it (a slow server preview).
  Future<void>? thumbnailDelay;

  @override
  Future<Uint8List> thumbnail(String path, String etag, int edge) async {
    final bytes = await _do('thumbnail:$path', () => thumbnailBytes);
    if (thumbnailDelay != null) await thumbnailDelay;
    return bytes;
  }

  @override
  Future<Uint8List> archiveThumbnail(String id) =>
      _do('archiveThumbnail:$id', () => thumbnailBytes);

  @override
  Future<String> mkdir(String parent, String name) => _do(
    'mkdir:$parent:$name',
    () => parent == '/' ? '/$name' : '$parent/$name',
  );

  @override
  Future<BackupResult> backup(Asset asset, {required String op}) => _do(
    'backup:${asset.id}',
    () => BackupResult(
      serverPath: '/Photos/ogram/${asset.name}',
      sha256: '',
      etag: 'e',
      size: asset.size,
      skipped: false,
      renamed: false,
    ),
  );

  @override
  Future<void> deleteServer(String path, String etag, {required String op}) =>
      _do('deleteServer:$path', () {
        if (deleteServerFails.contains(path)) {
          throw const CoreException('other', 'fake failure');
        }
        if (deleteServerChanged.contains(path)) {
          throw const CoreException('changed', 'changed since');
        }
        deletedServer.add('$path@$etag');
      });

  @override
  Future<SyncSettings> settings() => _do(
    'settings',
    () => const SyncSettings(
      enabled: false,
      videos: false,
      wifiOnly: true,
      chargingOnly: false,
      folders: [],
      base: '/Photos/ogram',
    ),
  );

  @override
  Future<void> cancel(String op) => _do('cancel:$op', () {});
}
