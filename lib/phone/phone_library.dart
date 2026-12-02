import 'dart:typed_data';

import '../core/models.dart';

/// What the user allowed of the phone's pictures. [limited]: only the ones
/// they picked (Android 14 and later).
enum PhoneAccess { granted, limited, denied }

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

/// The phone's media library. Without access it has no pictures and no
/// folders; it never throws for that.
abstract class PhoneLibrary {
  Future<PhoneAccess> access();

  /// Asks the user (the system's dialog) and returns what they allowed.
  Future<PhoneAccess> request();

  /// Every picture and video, newest first.
  Future<List<Asset>> assets();

  /// The folders with their counts: Camera first, then by name.
  Future<List<PhoneFolder>> folders();

  /// A small JPEG of the picture, or null.
  Future<Uint8List?> thumbnail(String id, int edge);

  /// A readable file of the picture (a copy in the app's cache), for backup.
  Future<String?> exportPath(String id);
}

/// Camera first, then by name without regard to case.
List<PhoneFolder> sortFolders(List<PhoneFolder> f) => [...f]
  ..sort((a, b) {
    if ((a.name == 'Camera') != (b.name == 'Camera')) {
      return a.name == 'Camera' ? -1 : 1;
    }
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
