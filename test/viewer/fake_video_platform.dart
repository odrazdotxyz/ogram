import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// A video player for tests: every video is [length] long (65 s), 1920 ×
/// 1080, and what the app asks of it is recorded.
class FakeVideoPlatform extends VideoPlayerPlatform {
  final List<String> created = [];
  final List<int> disposed = [];
  final List<int> played = [];
  final List<int> paused = [];
  final List<Duration> seeks = [];
  final Map<int, Duration> _position = {};

  /// The length the player reports; zero or less when it cannot tell (a
  /// video without an index, such as a fragmented MP4).
  Duration length = const Duration(seconds: 65);

  /// Where every player is: as a playing video moves on.
  set position(Duration d) {
    for (final id in _events.keys) {
      _position[id] = d;
    }
  }

  final Map<int, StreamController<VideoEvent>> _events = {};
  int _next = 0;

  /// When set, every video fails to open (a format the phone cannot play).
  bool failCreate = false;

  /// When set, a player stays loading until [finishLoading].
  bool holdLoading = false;

  void finishLoading() {
    for (final e in _events.values) {
      e.add(_initialized());
    }
  }

  VideoEvent _initialized() => VideoEvent(
    eventType: VideoEventType.initialized,
    duration: length,
    size: const Size(1920, 1080),
  );

  /// Every player plays to its end.
  void complete() {
    for (final e in _events.values) {
      e.add(VideoEvent(eventType: VideoEventType.completed));
    }
  }

  /// Players created and not yet disposed.
  int get alive => created.length - disposed.length;

  @override
  Future<void> init() async {}

  @override
  Future<int?> create(DataSource dataSource) => createWithOptions(
    VideoCreationOptions(
      dataSource: dataSource,
      viewType: VideoViewType.textureView,
    ),
  );

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    if (failCreate) throw PlatformException(code: 'VideoError');
    final id = _next++;
    created.add(options.dataSource.uri ?? '');
    final events = StreamController<VideoEvent>.broadcast();
    _events[id] = events;
    // Told once the controller listens, as a real player does.
    events.onListen = () {
      if (!holdLoading) events.add(_initialized());
    };
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    await _events.remove(playerId)?.close();
  }

  @override
  Future<void> play(int playerId) async => played.add(playerId);

  @override
  Future<void> pause(int playerId) async => paused.add(playerId);

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seeks.add(position);
    _position[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      _position[playerId] ?? Duration.zero;

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}

/// Lets the player's own async work finish: a controller's dispose reaches
/// the platform on the real event loop, not on the test's fake clock.
Future<void> settlePlayers(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await tester.pumpAndSettle();
}
