import 'dart:async';
import 'dart:typed_data';

import '../core/models.dart';
import 'phone_library.dart';

/// A phone library for tests. [grantOnRequest]: what the system dialog
/// answers ([PhoneAccess.blocked]: the system no longer asks).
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
  int settingsOpened = 0;
  final List<String> released = [];
  Uint8List? thumbnailBytes;

  /// Thumbnails by asset id; [thumbnailBytes] for the others.
  Map<String, Uint8List> thumbnails = {};

  /// Thumbnails by edge, before those by id: tells the viewer's large
  /// thumbnail from the grid's.
  Map<int, Uint8List> thumbnailsByEdge = {};

  /// When set, [picture] answers only once it completes.
  Completer<void>? holdPictures;

  /// When set, [firstFrame] answers only once it completes.
  Completer<void>? holdFrames;

  /// What [details], [picture], [firstFrame] and [share] answer, by asset id.
  Map<String, PhoneDetails> detailsById = {};
  Map<String, Uint8List> pictures = {};
  Map<String, Uint8List> frames = {};

  /// Every [firstFrame] call, as "id@edge".
  final List<String> frameEdges = [];

  /// Ids whose [details] and [picture] throw (the phone could not be read).
  final Set<String> failing = {};

  /// What [picture] was asked, in order: 'id@edge'.
  final List<String> pictureEdges = [];
  bool shareWorks = true;

  /// The ids passed to [share], in order.
  final List<String> shared = [];

  bool get _allowed =>
      accessValue == PhoneAccess.granted || accessValue == PhoneAccess.limited;

  @override
  Future<PhoneAccess> access() async => accessValue;

  @override
  Future<PhoneAccess> request() async {
    requests++;
    if (grantOnRequest == PhoneAccess.blocked) return PhoneAccess.blocked;
    if (grantOnRequest != null) accessValue = grantOnRequest!;
    return accessValue;
  }

  @override
  Future<void> openSettings() async => settingsOpened++;

  @override
  Future<List<Asset>> assets() async => _allowed ? assetList : const [];

  @override
  Future<List<PhoneFolder>> folders() async {
    if (!_allowed) return const [];
    final counts = <String, int>{};
    for (final a in assetList) {
      counts[a.folder] = (counts[a.folder] ?? 0) + 1;
    }
    return sortFolders([
      for (final e in counts.entries)
        PhoneFolder(id: e.key, name: e.key, count: e.value),
    ]);
  }

  /// Told of every [thumbnail] call.
  void Function(String id, int edge)? onThumbnail;

  @override
  Future<Uint8List?> thumbnail(String id, int edge) async {
    onThumbnail?.call(id, edge);
    return thumbnailsByEdge[edge] ?? thumbnails[id] ?? thumbnailBytes;
  }

  @override
  Future<String?> exportPath(String id) async => null;

  @override
  Future<void> release(String id) async => released.add(id);

  @override
  Future<PhoneDetails?> details(String id) async {
    if (failing.contains(id)) throw StateError('cannot read $id');
    return detailsById[id];
  }

  @override
  Future<Uint8List?> picture(String id, {int edge = maxPictureEdge}) async {
    pictureEdges.add('$id@$edge');
    await holdPictures?.future;
    if (failing.contains(id)) throw StateError('cannot read $id');
    final p = pictures[id];
    // A fresh copy each time, as from the phone.
    return p == null ? null : Uint8List.fromList(p);
  }

  @override
  Future<Uint8List?> firstFrame(String id, {required int edge}) async {
    frameEdges.add('$id@$edge');
    await holdFrames?.future;
    if (failing.contains(id)) throw StateError('cannot read $id');
    final f = frames[id];
    return f == null ? null : Uint8List.fromList(f);
  }

  @override
  Future<bool> share(String id) async {
    shared.add(id);
    return shareWorks && detailsById.containsKey(id);
  }
}
