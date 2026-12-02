// The core's JSON contract (core/mobile/testdata): field names are the core's,
// times are RFC 3339 in UTC ("" when unknown). A missing field is a
// FormatException, so a change on either side shows at once.

T _req<T>(Map<String, dynamic> j, String key) {
  if (!j.containsKey(key)) {
    throw FormatException('missing field "$key"');
  }
  final v = j[key];
  if (v is! T) {
    throw FormatException('field "$key" is ${v.runtimeType}, not $T');
  }
  return v;
}

DateTime? _time(Map<String, dynamic> j, String key) {
  final s = _req<String>(j, key);
  return s.isEmpty ? null : DateTime.parse(s).toUtc();
}

String _ts(DateTime? t) =>
    t == null ? '' : '${t.toUtc().toIso8601String().split('.').first}Z';

Map<String, dynamic>? _obj(Map<String, dynamic> j, String key) {
  if (!j.containsKey(key)) throw FormatException('missing field "$key"');
  final v = j[key];
  return v == null ? null : (v as Map).cast<String, dynamic>();
}

List<Map<String, dynamic>> _list(dynamic j) =>
    (j as List).map((e) => (e as Map).cast<String, dynamic>()).toList();

/// A picture or a video.
enum Kind {
  image,
  video;

  static Kind parse(String s) => switch (s) {
    'image' => Kind.image,
    'video' => Kind.video,
    _ => throw FormatException('kind "$s"'),
  };
}

/// Where a timeline entry lives.
enum EntryState {
  phone,
  server,
  both,
  archived;

  static EntryState parse(String s) => EntryState.values.firstWhere(
    (v) => v.name == s,
    orElse: () => throw FormatException('state "$s"'),
  );
}

/// The connected server.
class Server {
  const Server({
    required this.adapter,
    required this.url,
    required this.label,
    required this.method,
    required this.driveId,
    required this.ownerId,
  });

  factory Server.fromJson(Map<String, dynamic> j) => Server(
    adapter: _req(j, 'adapter'),
    url: _req(j, 'url'),
    label: _req(j, 'label'),
    method: _req(j, 'method'),
    driveId: _req(j, 'driveId'),
    ownerId: _req(j, 'ownerId'),
  );

  final String adapter, url, label, method, driveId, ownerId;
}

/// A picture on the phone. [path] is set only once the app exported it.
class Asset {
  const Asset({
    required this.id,
    required this.name,
    this.path,
    required this.folder,
    required this.size,
    required this.taken,
    required this.kind,
  });

  factory Asset.fromJson(Map<String, dynamic> j) => Asset(
    id: _req(j, 'id'),
    name: _req(j, 'name'),
    path: j['path'] as String?,
    folder: _req(j, 'folder'),
    size: _req<num>(j, 'size').toInt(),
    taken: _time(j, 'taken'),
    kind: Kind.parse(_req(j, 'kind')),
  );

  final String id, name, folder;
  final String? path;
  final int size;
  final DateTime? taken;
  final Kind kind;

  Asset withPath(String p) => Asset(
    id: id,
    name: name,
    path: p,
    folder: folder,
    size: size,
    taken: taken,
    kind: kind,
  );

  Map<String, dynamic> toJson() => {
    'folder': folder,
    'id': id,
    'kind': kind.name,
    'name': name,
    if (path != null) 'path': path,
    'size': size,
    'taken': _ts(taken),
  };
}

/// A picture on the server.
class ServerFile {
  const ServerFile({
    required this.path,
    required this.name,
    required this.mime,
    required this.etag,
    required this.size,
    required this.modTime,
    required this.kind,
    required this.favorite,
  });

  factory ServerFile.fromJson(Map<String, dynamic> j) => ServerFile(
    path: _req(j, 'path'),
    name: _req(j, 'name'),
    mime: _req(j, 'mime'),
    etag: _req(j, 'etag'),
    size: _req<num>(j, 'size').toInt(),
    modTime: _time(j, 'modTime'),
    kind: Kind.parse(_req(j, 'kind')),
    favorite: _req(j, 'favorite'),
  );

  final String path, name, mime, etag;
  final int size;
  final DateTime? modTime;
  final Kind kind;
  final bool favorite;
}

/// An item of the archive.
class ArchivedItem {
  const ArchivedItem({
    required this.id,
    required this.name,
    required this.originalPath,
    required this.restoredPath,
    required this.sha256,
    required this.size,
    required this.taken,
    required this.kind,
    required this.favorite,
  });

  factory ArchivedItem.fromJson(Map<String, dynamic> j) => ArchivedItem(
    id: _req(j, 'id'),
    name: _req(j, 'name'),
    originalPath: _req(j, 'originalPath'),
    restoredPath: _req(j, 'restoredPath'),
    sha256: _req(j, 'sha256'),
    size: _req<num>(j, 'size').toInt(),
    taken: _time(j, 'taken'),
    kind: Kind.parse(_req(j, 'kind')),
    favorite: _req(j, 'favorite'),
  );

  final String id, name, originalPath, restoredPath, sha256;
  final int size;
  final DateTime? taken;
  final Kind kind;
  final bool favorite;
}

/// One picture of the timeline.
class TimelineEntry {
  const TimelineEntry({
    required this.state,
    this.phone,
    this.server,
    this.archive,
    this.confirmed = false,
    this.sha256 = '',
  });

  factory TimelineEntry.fromJson(Map<String, dynamic> j) {
    final p = _obj(j, 'phone'), s = _obj(j, 'server'), a = _obj(j, 'archive');
    return TimelineEntry(
      state: EntryState.parse(_req(j, 'state')),
      phone: p == null ? null : Asset.fromJson(p),
      server: s == null ? null : ServerFile.fromJson(s),
      archive: a == null ? null : ArchivedItem.fromJson(a),
      confirmed: _req(j, 'confirmed'),
      sha256: _req(j, 'sha256'),
    );
  }

  final EntryState state;
  final Asset? phone;
  final ServerFile? server;
  final ArchivedItem? archive;
  final bool confirmed;
  final String sha256;

  /// When the picture was taken (the phone's time first), for the day sections.
  DateTime? get when => phone?.taken ?? server?.modTime ?? archive?.taken;

  bool get favorite =>
      (server?.favorite ?? false) || (archive?.favorite ?? false);
}

/// The merged timeline; [partial] when the server, the archive or the
/// favorites could not be read.
class Timeline {
  const Timeline({required this.entries, required this.partial});

  factory Timeline.fromJson(Map<String, dynamic> j) => Timeline(
    entries: _list(
      _req<List>(j, 'entries'),
    ).map(TimelineEntry.fromJson).toList(),
    partial: _req(j, 'partial'),
  );

  final List<TimelineEntry> entries;
  final bool partial;
}

/// A server folder.
class Folder {
  const Folder({required this.name, required this.path});

  factory Folder.fromJson(Map<String, dynamic> j) =>
      Folder(name: _req(j, 'name'), path: _req(j, 'path'));

  static List<Folder> listFromJson(dynamic j) =>
      _list(j).map(Folder.fromJson).toList();

  final String name, path;
}

/// The drive's Photos folder.
class PhotosFolder {
  const PhotosFolder({required this.folder, required this.chosen});

  factory PhotosFolder.fromJson(Map<String, dynamic> j) =>
      PhotosFolder(folder: _req(j, 'folder'), chosen: _req(j, 'chosen'));

  final String folder;
  final bool chosen;
}

/// One poll of a Nextcloud browser login.
class NextcloudPoll {
  const NextcloudPoll({required this.done, this.server});

  factory NextcloudPoll.fromJson(Map<String, dynamic> j) {
    final s = _obj(j, 'server');
    return NextcloudPoll(
      done: _req(j, 'done'),
      server: s == null ? null : Server.fromJson(s),
    );
  }

  final bool done;
  final Server? server;
}

/// What a backup did.
class BackupResult {
  const BackupResult({
    required this.serverPath,
    required this.sha256,
    required this.etag,
    required this.size,
    required this.skipped,
    required this.renamed,
  });

  factory BackupResult.fromJson(Map<String, dynamic> j) => BackupResult(
    serverPath: _req(j, 'serverPath'),
    sha256: _req(j, 'sha256'),
    etag: _req(j, 'etag'),
    size: _req<num>(j, 'size').toInt(),
    skipped: _req(j, 'skipped'),
    renamed: _req(j, 'renamed'),
  );

  final String serverPath, sha256, etag;
  final int size;
  final bool skipped, renamed;
}

/// A picture in the app's trash.
class TrashItem {
  const TrashItem({
    required this.id,
    required this.name,
    required this.folder,
    required this.sha256,
    required this.size,
    required this.taken,
    required this.deleted,
    required this.kind,
  });

  factory TrashItem.fromJson(Map<String, dynamic> j) => TrashItem(
    id: _req(j, 'id'),
    name: _req(j, 'name'),
    folder: _req(j, 'folder'),
    sha256: _req(j, 'sha256'),
    size: _req<num>(j, 'size').toInt(),
    taken: _time(j, 'taken'),
    deleted: _time(j, 'deleted'),
    kind: Kind.parse(_req(j, 'kind')),
  );

  static List<TrashItem> listFromJson(dynamic j) =>
      _list(j).map(TrashItem.fromJson).toList();

  final String id, name, folder, sha256;
  final int size;
  final DateTime? taken, deleted;
  final Kind kind;
}

/// The status of the last sync run.
class SyncStatus {
  const SyncStatus({
    required this.started,
    required this.ended,
    required this.uploaded,
    required this.skipped,
    required this.failed,
    required this.left,
    required this.stopped,
  });

  factory SyncStatus.fromJson(Map<String, dynamic> j) => SyncStatus(
    started: _time(j, 'started'),
    ended: _time(j, 'ended'),
    uploaded: _req<num>(j, 'uploaded').toInt(),
    skipped: _req<num>(j, 'skipped').toInt(),
    failed: _req<num>(j, 'failed').toInt(),
    left: _req<num>(j, 'left').toInt(),
    stopped: _req(j, 'stopped'),
  );

  final DateTime? started, ended;
  final int uploaded, skipped, failed, left;
  final String stopped;
}

/// The sync and trash settings the core keeps.
class SyncSettings {
  const SyncSettings({
    required this.enabled,
    required this.videos,
    required this.wifiOnly,
    required this.chargingOnly,
    required this.folders,
    required this.base,
    required this.trashDays,
  });

  factory SyncSettings.fromJson(Map<String, dynamic> j) => SyncSettings(
    enabled: _req(j, 'enabled'),
    videos: _req(j, 'videos'),
    wifiOnly: _req(j, 'wifiOnly'),
    chargingOnly: _req(j, 'chargingOnly'),
    folders: _req<List>(j, 'folders').cast<String>(),
    base: _req(j, 'base'),
    trashDays: _req<num>(j, 'trashDays').toInt(),
  );

  final bool enabled, videos, wifiOnly, chargingOnly;
  final List<String> folders;
  final String base;
  final int trashDays;
}
