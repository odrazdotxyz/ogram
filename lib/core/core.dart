import 'dart:typed_data';

import 'models.dart';

export 'models.dart';

/// An error of the core: [code] says what went wrong (see core/errcode), the
/// [message] is for logs and details, never holding a secret.
class CoreException implements Exception {
  const CoreException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'CoreException($code: $message)';
}

/// The Go core as the app uses it. Every call may throw [CoreException].
abstract class Core {
  Future<Server?> server();
  Future<Server> connectForm(
    String adapter,
    String method,
    Map<String, String> values,
  );
  Future<String> beginOIDC(
    String adapter,
    String serverUrl,
    String clientId,
    String redirectUri,
  );
  Future<Server> completeOIDC(String callbackUrl);
  Future<String> beginNextcloud(String serverUrl, String appName);
  Future<NextcloudPoll> pollNextcloud();
  Future<void> cancelLogin();
  Future<void> removeServer();
  Future<PhotosFolder> photosFolder();
  Future<void> setPhotosFolder(String folder);
  Future<List<Folder>> listFolders(String path);
  Future<Timeline> timeline(List<Asset> phone, {required String op});
  Future<Uint8List> thumbnail(String path, String etag, int edge);
  Future<Uint8List> archiveThumbnail(String id);
  Future<String> mkdir(String parent, String name);
  Future<BackupResult> backup(Asset asset, {required String op});

  /// Moves a server file to the server's trash if it is still the version
  /// the user saw ([etag]); a file changed since is kept (code "changed").
  Future<void> deleteServer(String path, String etag, {required String op});
  Future<SyncSettings> settings();
  Future<void> cancel(String op);
}
