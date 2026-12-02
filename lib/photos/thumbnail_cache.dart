import 'dart:typed_data';

/// The most recently used thumbnails, in memory (300 by default). A load that
/// failed is not retried until [forgetFailures] (the next refresh).
class ThumbnailCache {
  ThumbnailCache({this.capacity = 300});

  final int capacity;
  final _images =
      <String, Uint8List>{}; // insertion order: least recently used first
  final _loading = <String, Future<Uint8List?>>{};
  final _failed = <String>{};

  Uint8List? peek(String key) {
    final v = _images.remove(key);
    if (v != null) _images[key] = v; // most recently used last
    return v;
  }

  Future<Uint8List?> get(String key, Future<Uint8List?> Function() load) {
    final hit = peek(key);
    if (hit != null) return Future.value(hit);
    if (_failed.contains(key)) return Future.value(null);
    return _loading[key] ??= () async {
      try {
        final v = await load();
        if (v == null || v.isEmpty) {
          _failed.add(key);
          return null;
        }
        _images[key] = v;
        while (_images.length > capacity) {
          _images.remove(_images.keys.first);
        }
        return v;
      } catch (_) {
        _failed.add(key);
        return null;
      } finally {
        _loading.remove(key);
      }
    }();
  }

  void forgetFailures() => _failed.clear();
}
