import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../photos/photo_tile.dart';
import '../services.dart';

/// The longest side a picture is decoded at: when zoomed in.
const maxDecodeEdge = maxPictureEdge;

/// The edge of the thumbnail shown when the original cannot be.
const fallbackEdge = 1024;

const goneNote = 'This picture is no longer on the phone.';

const cannotShowNote = 'This picture cannot be shown.';

/// One phone picture, full screen, zoomable. The phone decodes it at the
/// screen's size (never copied to the cache), and at most [maxDecodeEdge]
/// pixels once zoomed in; the large thumbnail when it cannot. Only the page
/// the viewer stopped on ([active]) and the ones beside it ([ahead]) read
/// their picture: a swipe lands on a sharp one, and passing pictures read
/// nothing.
class PictureView extends StatefulWidget {
  const PictureView({
    super.key,
    required this.entry,
    required this.onZoomChanged,
    this.active = true,
    this.ahead = false,
  });

  final TimelineEntry entry;
  final bool active;

  /// Beside the page on screen: read ahead, at the screen's size.
  final bool ahead;

  /// Told when the picture is zoomed in (true) or back at its fit (false).
  final ValueChanged<bool> onZoomChanged;

  @override
  State<PictureView> createState() => _PictureViewState();
}

class _PictureViewState extends State<PictureView> {
  final _zoom = TransformationController();
  Offset _tapAt = Offset.zero;
  bool _zoomed = false;

  bool _loaded = false;
  bool _gone = false;
  PhoneDetails? _details;

  /// The picture at the screen's size, then at full size once zoomed in.
  Uint8List? _bytes;
  Uint8List? _full;
  bool _fullAsked = false;
  Uint8List? _fallback;
  Uint8List? _large;
  bool _fallingBack = false;
  bool _nothing = false;

  /// A picture has been painted: a later one (the full size) decodes behind
  /// it, never behind the blurry thumbnail.
  bool _painted = false;
  final Map<Uint8List, ImageProvider> _providers = {};

  /// The screen's longer side, in pixels.
  int _screenEdge = maxDecodeEdge;

  String get _id => widget.entry.phone!.id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    _screenEdge = (math.max(size.width, size.height) * ratio).ceil().clamp(
      1,
      maxDecodeEdge,
    );
    _maybeLoad();
  }

  @override
  void didUpdateWidget(PictureView old) {
    super.didUpdateWidget(old);
    _maybeLoad();
  }

  void _maybeLoad() {
    if (_loaded || !(widget.active || widget.ahead)) return;
    _loaded = true;
    final phone = Services.of(context).phone;
    _readLarge(phone);
    _load(phone);
  }

  /// The large thumbnail, at once (the phone keeps it): sharper than the
  /// grid's while the picture is read.
  Future<void> _readLarge(PhoneLibrary phone) async {
    Uint8List? b;
    try {
      b = await phone.thumbnail(_id, fallbackEdge);
    } catch (_) {} // the grid's stays
    if (mounted && b != null) setState(() => _large = b);
  }

  @override
  void dispose() {
    // A decoded picture is large: it leaves the image cache with the view.
    for (final p in _providers.values) {
      p.evict();
    }
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _load(PhoneLibrary phone) async {
    PhoneDetails? details;
    Uint8List? bytes;
    var failed = false;
    try {
      details = await phone.details(_id);
      if (details != null) bytes = await phone.picture(_id, edge: _screenEdge);
    } catch (_) {
      failed = true; // not known to be gone: the large thumbnail below
    }
    if (!mounted) return;
    setState(() {
      _details = details;
      _bytes = bytes;
      _gone = !failed && details == null;
    });
    if (bytes == null && !_gone) _fallBack();
    if (_zoomed) _readFull();
  }

  /// Once zoomed in: the picture at full size, when it is larger than the
  /// screen (or its size is not known).
  Future<void> _readFull() async {
    final d = _details;
    if (_fullAsked || _bytes == null || d == null) return;
    final edge = math.max(d.width, d.height);
    if (edge != 0 && edge <= _screenEdge) return;
    _fullAsked = true;
    Uint8List? full;
    try {
      full = await Services.of(context).phone.picture(_id);
    } catch (_) {} // the screen's size stays
    if (mounted && full != null) setState(() => _full = full);
  }

  /// Shows the large thumbnail instead of the original.
  Future<void> _fallBack() async {
    if (_full != null) {
      // Only the full size failed: the screen's size stays.
      setState(() => _full = null);
      return;
    }
    if (_fallingBack) return;
    _fallingBack = true;
    Uint8List? thumb;
    try {
      thumb = await Services.of(context).phone.thumbnail(_id, fallbackEdge);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _bytes = null;
      _fallback = thumb;
      _nothing = thumb == null;
    });
  }

  /// Never decoded beyond [maxDecodeEdge], whatever the phone said of its
  /// size (the phone already sends it no larger: this is the guard).
  ImageProvider _provider(Uint8List bytes) => _providers[bytes] ??= ResizeImage(
    MemoryImage(bytes),
    width: maxDecodeEdge,
    height: maxDecodeEdge,
    policy: ResizeImagePolicy.fit,
    allowUpscaling: false,
  );

  void _toggleZoom() {
    final zoomIn = !_zoomed;
    if (zoomIn) {
      const s = 2.5;
      _zoom.value = Matrix4.identity()
        ..translateByDouble(-_tapAt.dx * (s - 1), -_tapAt.dy * (s - 1), 0, 1)
        ..scaleByDouble(s, s, 1, 1);
    } else {
      _zoom.value = Matrix4.identity();
    }
    _setZoomed(zoomIn);
  }

  void _setZoomed(bool z) {
    if (z == _zoomed) return;
    _zoomed = z;
    widget.onZoomChanged(z);
    if (z) _readFull();
  }

  @override
  Widget build(BuildContext context) {
    final thumb =
        _large ??
        Services.of(context).thumbnails.peek(PhotoTile.keyOf(widget.entry));
    if (_gone) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (thumb != null)
              SizedBox(
                width: 160,
                height: 160,
                child: Image.memory(
                  thumb,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                ),
              ),
            const SizedBox(height: 16),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                goneNote,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      );
    }
    final Widget image;
    if (_bytes != null) {
      image = Image(
        image: _provider(_full ?? _bytes!),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, sync) {
          if (frame != null || sync) _painted = true;
          return !_painted && thumb != null
              ? Image.memory(
                  thumb,
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                )
              : child;
        },
        errorBuilder: (context, error, stack) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _fallBack());
          return thumb == null
              ? const SizedBox.expand()
              : Image.memory(
                  thumb,
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                );
        },
      );
    } else if (_fallback != null) {
      image = Image.memory(
        _fallback!,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
      );
    } else if (_nothing && thumb == null) {
      image = const Center(
        child: Text(cannotShowNote, style: TextStyle(color: Colors.white)),
      );
    } else if (thumb != null) {
      image = Image.memory(
        thumb,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        excludeFromSemantics: true,
      );
    } else {
      image = const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    return GestureDetector(
      onDoubleTapDown: (d) => _tapAt = d.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _zoom,
        maxScale: 5,
        onInteractionEnd: (_) =>
            _setZoomed(_zoom.value.getMaxScaleOnAxis() > 1.01),
        child: SizedBox.expand(child: image),
      ),
    );
  }
}
