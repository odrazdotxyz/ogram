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
