import 'dart:async';
import 'dart:typed_data';

/// The most recently used thumbnails, in memory ([capacity], 300 by default).
/// At most [concurrency] loads run at once, the newest request first (what
/// the user stopped on), and a request whose tile is gone is dropped
/// ([cancel]). A load that failed is not retried until [forgetFailures].
class ThumbnailCache {
  ThumbnailCache({this.capacity = 300, this.concurrency = 4});

  final int capacity;
  final int concurrency;
  final _images =
      <String, Uint8List>{}; // insertion order: least recently used first
  final _waiting = <String, _Request>{}; // insertion order: oldest first
  final _loading = <String, Future<Uint8List?>>{};
  final _failed = <String>{};
  int _running = 0;

  Uint8List? peek(String key) {
    final v = _images.remove(key);
    if (v != null) _images[key] = v; // most recently used last
    return v;
  }

  Future<Uint8List?> get(String key, Future<Uint8List?> Function() load) {
    final hit = peek(key);
    if (hit != null) return Future.value(hit);
    if (_failed.contains(key)) return Future.value(null);
    final running = _loading[key];
    if (running != null) return running;
    final waiting = _waiting.remove(key);
    if (waiting != null) {
      _waiting[key] = waiting; // asked again: newest
      return waiting.done.future;
    }
    final r = _Request(load);
    _waiting[key] = r;
    _pump();
    return r.done.future;
  }

  /// Drops a request that has not started (its tile was scrolled past); it
  /// answers null.
  void cancel(String key) {
    final r = _waiting.remove(key);
    if (r != null && !r.done.isCompleted) r.done.complete(null);
  }

  void forgetFailures() => _failed.clear();

  void _pump() {
    while (_running < concurrency && _waiting.isNotEmpty) {
      final key = _waiting.keys.last; // newest first
      final r = _waiting.remove(key)!;
      _running++;
      final f = _run(key, r.load);
      _loading[key] = f;
      f
          .then(r.done.complete, onError: (_) => r.done.complete(null))
          .whenComplete(() {
            _loading.remove(key);
            _running--;
            _pump();
          });
    }
  }

  Future<Uint8List?> _run(
    String key,
    Future<Uint8List?> Function() load,
  ) async {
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
    }
  }
}

class _Request {
  _Request(this.load);

  final Future<Uint8List?> Function() load;
  final done = Completer<Uint8List?>();
}
