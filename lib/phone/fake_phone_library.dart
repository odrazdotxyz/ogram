import 'dart:typed_data';

import '../core/models.dart';
import 'phone_library.dart';

/// A phone library for tests.
class FakePhoneLibrary implements PhoneLibrary {
  FakePhoneLibrary({
    PhoneAccess access = PhoneAccess.granted,
    List<Asset> assets = const [],
    this.grantOnRequest,
  }) : accessValue = access,
       assetList = assets;

  PhoneAccess accessValue;
  List<Asset> assetList;
  PhoneAccess? grantOnRequest;
  int requests = 0;
  Uint8List? thumbnailBytes;

  @override
  Future<PhoneAccess> access() async => accessValue;

  @override
  Future<PhoneAccess> request() async {
    requests++;
    if (grantOnRequest != null) accessValue = grantOnRequest!;
    return accessValue;
  }

  @override
  Future<List<Asset>> assets() async =>
      accessValue == PhoneAccess.denied ? const [] : assetList;

  @override
  Future<List<PhoneFolder>> folders() async {
    if (accessValue == PhoneAccess.denied) return const [];
    final counts = <String, int>{};
    for (final a in assetList) {
      counts[a.folder] = (counts[a.folder] ?? 0) + 1;
    }
    return sortFolders([
      for (final e in counts.entries)
        PhoneFolder(id: e.key, name: e.key, count: e.value),
    ]);
  }

  /// Thumbnails by asset id; [thumbnailBytes] for the others.
  Map<String, Uint8List> thumbnails = {};

  @override
  Future<Uint8List?> thumbnail(String id, int edge) async =>
      thumbnails[id] ?? thumbnailBytes;

  @override
  Future<String?> exportPath(String id) async => null;
}
