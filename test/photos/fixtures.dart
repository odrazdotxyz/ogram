import 'package:ogram/core/models.dart';

Asset asset(
  String id,
  DateTime taken, {
  String folder = 'Camera',
  Kind kind = Kind.image,
}) => Asset(
  id: id,
  name: '$id.jpg',
  folder: folder,
  size: 10,
  taken: taken.toUtc(),
  kind: kind,
);

ServerFile file(String path, DateTime mod, {bool favorite = false}) =>
    ServerFile(
      path: path,
      name: path.split('/').last,
      mime: 'image/jpeg',
      etag: 'e',
      size: 10,
      modTime: mod.toUtc(),
      kind: Kind.image,
      favorite: favorite,
    );

ArchivedItem archived(
  String id,
  DateTime taken, {
  bool favorite = false,
  String restoredPath = '',
}) => ArchivedItem(
  id: id,
  name: '$id.jpg',
  originalPath: '/Photos/$id.jpg',
  restoredPath: restoredPath,
  sha256: 'h$id',
  size: 10,
  taken: taken.toUtc(),
  kind: Kind.image,
  favorite: favorite,
);

TimelineEntry phoneOnly(String id, DateTime t) =>
    TimelineEntry(state: EntryState.phone, phone: asset(id, t));
TimelineEntry serverOnly(String path, DateTime t, {bool favorite = false}) =>
    TimelineEntry(
      state: EntryState.server,
      server: file(path, t, favorite: favorite),
    );
TimelineEntry both(
  String id,
  String path,
  DateTime t, {
  bool favorite = false,
}) => TimelineEntry(
  state: EntryState.both,
  phone: asset(id, t),
  server: file(path, t, favorite: favorite),
  confirmed: true,
);
TimelineEntry archivedOnly(
  String id,
  DateTime t, {
  bool favorite = false,
  String restoredPath = '',
}) => TimelineEntry(
  state: EntryState.archived,
  archive: archived(id, t, favorite: favorite, restoredPath: restoredPath),
);
