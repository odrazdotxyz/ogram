import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../photos/photo_tile.dart';
import '../services.dart';
import 'format.dart';
import 'picture_view.dart' show goneNote;

/// A phone video, played from where it is stored (its content URI), never
/// copied. Only an [active] view (the page on screen) holds a player.
class VideoView extends StatefulWidget {
  const VideoView({
    super.key,
    required this.entry,
    required this.active,
    this.showControls = true,
  });

  final TimelineEntry entry;
  final bool active;

  /// The controls hide with the viewer's top line.
  final bool showControls;

  @override
  State<VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<VideoView> {
  PhoneDetails? _details;
  bool _loaded = false;
  bool _gone = false;
  VideoPlayerController? _player;
  bool _failed = false;

  /// Play was pressed before the video was ready: it plays once it is.
  bool _playWhenReady = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _load(Services.of(context).phone);
    }
  }

  Future<void> _load(PhoneLibrary phone) async {
    PhoneDetails? d;
    var failed = false;
    try {
      d = await phone.details(widget.entry.phone!.id);
    } catch (_) {
      failed = true; // not known to be gone
    }
    if (!mounted) return;
    setState(() {
      _details = d;
      _gone = !failed && d == null;
      _failed = failed;
    });
    _sync();
  }

  @override
  void didUpdateWidget(VideoView old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _sync();
  }

  /// A player while active, none otherwise.
  void _sync() {
    final d = _details;
    if (widget.active && d != null && _player == null) {
      final p = VideoPlayerController.contentUri(Uri.parse(d.uri));
      _player = p;
      p.addListener(_changed);
      p.initialize().catchError((Object _) {
        if (mounted && _player == p) setState(() => _failed = true);
      });
    } else if (!widget.active && _player != null) {
      _drop();
    }
  }

  void _drop() {
    final p = _player;
    _player = null;
    _playWhenReady = false;
    p?.removeListener(_changed);
    p?.dispose();
  }

  void _changed() {
    final p = _player;
    if (_playWhenReady && p != null && p.value.isInitialized) {
      _playWhenReady = false;
      // After the controller has finished its own start (which applies the
      // playing state): playing now would start the player twice.
      Future.microtask(() {
        if (_player == p) p.play();
      });
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  void _playPause() {
    final p = _player;
    if (p == null) return;
    if (!p.value.isInitialized) {
      setState(() => _playWhenReady = !_playWhenReady);
      return;
    }
    if (p.value.isPlaying) {
      p.pause();
    } else {
      if (p.value.position >= p.value.duration) p.seekTo(Duration.zero);
      p.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            goneNote,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    }
    final p = _player;
    final ready = p != null && p.value.isInitialized;
    final thumb = Services.of(
      context,
    ).thumbnails.peek(PhotoTile.keyOf(widget.entry));
    final length = ready
        ? p.value.duration
        : (_details?.duration ?? Duration.zero);
    final position = ready ? p.value.position : Duration.zero;
    final playing = (ready && p.value.isPlaying) || _playWhenReady;
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: ready
              ? AspectRatio(
                  aspectRatio: p.value.aspectRatio,
                  child: VideoPlayer(p),
                )
              : thumb == null
              ? const SizedBox.shrink()
              : Image.memory(
                  thumb,
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                ),
        ),
        if (_failed)
          const Center(
            child: Text(
              'This video cannot be played.',
              style: TextStyle(color: Colors.white),
            ),
          ),
        if (widget.showControls && !_failed)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black54,
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: playing ? 'Pause' : 'Play',
                      icon: Icon(
                        playing ? Icons.pause : Icons.play_arrow,
                        color: Colors.white,
                      ),
                      // Never disabled: a tap on a disabled button would fall
                      // through and hide the controls.
                      onPressed: _playPause,
                    ),
                    Expanded(
                      child: Semantics(
                        label: 'Position',
                        child: Slider(
                          value: position.inMilliseconds
                              .clamp(0, length.inMilliseconds)
                              .toDouble(),
                          max: length.inMilliseconds.toDouble().clamp(
                            1,
                            double.infinity,
                          ),
                          onChanged: ready
                              ? (v) =>
                                    p.seekTo(Duration(milliseconds: v.round()))
                              : null,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Text(
                        '${formatDuration(position)} / ${formatDuration(length)}',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
