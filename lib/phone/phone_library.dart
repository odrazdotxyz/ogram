import 'dart:typed_data';

import '../core/models.dart';

/// What the user allowed of the phone's pictures. [limited]: only the ones
/// they picked (Android 14 and later). [blocked]: denied for good, the system
/// shows no dialog any more (only an answer of [PhoneLibrary.request]).
enum PhoneAccess { granted, limited, denied, blocked }

/// A folder (album) on the phone.
class PhoneFolder {
  const PhoneFolder({
    required this.id,
    required this.name,
    required this.count,
  });

  final String id, name;
  final int count;
}

/// The longest side a picture is ever decoded at: enough to zoom, never
/// enough to run the phone out of memory.
const maxPictureEdge = 4096;

/// What the viewer needs to know of a phone picture or video.
class PhoneDetails {
  const PhoneDetails({
    required this.uri,
    required this.mime,
    required this.width,
    required this.height,
    required this.folderPath,
    this.duration,
  });

  factory PhoneDetails.fromJson(Map<String, dynamic> j) => PhoneDetails(
    uri: j['uri'] as String,
    mime: j['mime'] as String,
    width: (j['width'] as num).toInt(),
    height: (j['height'] as num).toInt(),
    folderPath: j['folderPath'] as String,
    duration: j['durationMs'] == null
        ? null
        : Duration(milliseconds: (j['durationMs'] as num).toInt()),
  );

  /// [uri]: the content URI; [folderPath]: where it is, e.g. "DCIM/Camera".
  final String uri, mime, folderPath;

  /// The size in pixels as displayed (the orientation applied); 0 when unknown.
  final int width, height;

  /// A video's length; null for a picture.
  final Duration? duration;
}

/// What Android answered a trash, restore or delete request. [busy]:
/// another request's dialog is still open, nothing was done.
enum TrashAnswer {
  done,
  declined,
  busy;

  static TrashAnswer parse(String? s) => switch (s) {
    'done' => done,
    'busy' => busy,
    _ => declined,
  };
}

/// A picture or video in Android's trash.
class TrashedAsset {
  const TrashedAsset({
    required this.id,
    required this.name,
    required this.kind,
    required this.expires,
  });

  factory TrashedAsset.fromJson(Map<String, dynamic> j) => TrashedAsset(
    id: j['id'] as String,
    name: j['name'] as String,
    kind: Kind.parse(j['kind'] as String),
    expires: DateTime.parse(j['expires'] as String),
  );

  final String id, name;
  final Kind kind;

  /// When Android removes it for good.
  final DateTime expires;
}

/// Whether the app may trash and delete without Android's dialog
/// ("Media management"). [unavailable]: Android 11 has no such permission.
enum MediaManagement { allowed, notAllowed, unavailable }

/// The phone's media library. Without access it has no pictures and no
/// folders; it never throws for that.
abstract class PhoneLibrary {
  Future<PhoneAccess> access();

  /// Asks the user (the system's dialog) and returns what they allowed;
  /// [PhoneAccess.blocked] when the system no longer asks.
  Future<PhoneAccess> request();

  /// Opens the app's page of the system settings (to allow access there).
  Future<void> openSettings();

  /// Every picture and video, newest first.
  Future<List<Asset>> assets();

  /// The folders with their counts: Camera first, then by name.
  Future<List<PhoneFolder>> folders();

  /// A small JPEG of the picture, or null.
  Future<Uint8List?> thumbnail(String id, int edge);

  /// A readable file of the picture (a copy in the app's cache), for backup.
  Future<String?> exportPath(String id);

  /// Removes the copy [exportPath] made.
  Future<void> release(String id);

  /// The picture's details; null when it is gone or not readable.
  Future<PhoneDetails?> details(String id);

  /// The picture for the viewer: a JPEG, upright, at most [edge] pixels on
  /// its longer side (and never more than [maxPictureEdge]; decoded on the
  /// phone's side, so no file of any size is sent whole); null when it is
  /// gone, a video, or cannot be decoded.
  Future<Uint8List?> picture(String id, {int edge = maxPictureEdge});

  /// A video's first frame for the viewer, shown while its player starts: a
  /// JPEG, upright, at most [edge] pixels on its longer side (decoded on the
  /// phone's side; the phone's thumbnail will not do, it is a frame from the
  /// middle); null when it is gone, a picture, or cannot be read.
  Future<Uint8List?> firstFrame(String id, {required int edge});

  /// Opens the system's share sheet; false when the picture is gone or there
  /// is nothing to share from.
  Future<bool> share(String id);

  /// Moves the pictures to Android's trash, after one dialog for all of them
  /// (none with Media management). Ids no longer on the phone are skipped.
  Future<TrashAnswer> moveToTrash(List<String> ids);

  /// Puts trashed pictures back where they were.
  Future<TrashAnswer> restore(List<String> ids);

  /// Deletes trashed (or other) pictures for good.
  Future<TrashAnswer> deleteForever(List<String> ids);

  /// What is in Android's trash, latest deletion first; empty without access.
  Future<List<TrashedAsset>> trashed();

  Future<MediaManagement> mediaManagement();

  /// Opens Android's page where Media management is allowed.
  Future<void> openMediaManagement();
}

/// One row per name (two albums of the same name are counted together, as
/// their pictures show together), Camera first, then by name without regard
/// to case.
List<PhoneFolder> sortFolders(List<PhoneFolder> f) {
  final byName = <String, PhoneFolder>{};
  for (final x in f) {
    final had = byName[x.name];
    byName[x.name] = had == null
        ? x
        : PhoneFolder(id: had.id, name: x.name, count: had.count + x.count);
  }
  return byName.values.toList()..sort((a, b) {
    if ((a.name == 'Camera') != (b.name == 'Camera')) {
      return a.name == 'Camera' ? -1 : 1;
    }
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}
