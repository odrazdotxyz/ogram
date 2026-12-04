import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../photos/photo_tile.dart';
import '../services.dart';

/// The longest side a picture is decoded at: enough to zoom, never enough to
/// run the phone out of memory.
const maxDecodeEdge = 4096;

/// The edge of the thumbnail shown when the original cannot be.
const fallbackEdge = 1024;

const goneNote = 'This picture is no longer on the phone.';

const cannotShowNote = 'This picture cannot be shown.';

/// One phone picture, full screen, zoomable: the phone decodes it at most
/// [maxDecodeEdge] pixels (never copied to the cache); the large thumbnail
/// when it cannot. Only an [active] view (the page the viewer stopped on)
/// reads the picture; until then it shows the grid's thumbnail.
class PictureView extends StatefulWidget {
  const PictureView({
    super.key,
    required this.entry,
    required this.onZoomChanged,
    this.active = true,
  });

  final TimelineEntry entry;
  final bool active;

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
  Uint8List? _bytes;
  Uint8List? _fallback;
  bool _fallingBack = false;
  bool _nothing = false;
  ImageProvider? _shown;

  String get _id => widget.entry.phone!.id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _maybeLoad();
  }

  @override
  void didUpdateWidget(PictureView old) {
    super.didUpdateWidget(old);
    _maybeLoad();
  }

  void _maybeLoad() {
    if (_loaded || !widget.active) return;
    _loaded = true;
    _load(Services.of(context).phone);
  }

  @override
  void dispose() {
    // A decoded picture is large: it leaves the image cache with the view.
    _shown?.evict();
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _load(PhoneLibrary phone) async {
    PhoneDetails? details;
    Uint8List? bytes;
    var failed = false;
    try {
      details = await phone.details(_id);
      if (details != null) bytes = await phone.picture(_id);
    } catch (_) {
      failed = true; // not known to be gone: the large thumbnail below
    }
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _gone = !failed && details == null;
    });
    if (bytes == null && !_gone) _fallBack();
  }

  /// Shows the large thumbnail instead of the original.
  Future<void> _fallBack() async {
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
  ImageProvider _provider(Uint8List bytes) => _shown ??= ResizeImage(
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
  }

  @override
  Widget build(BuildContext context) {
    final thumb = Services.of(
      context,
    ).thumbnails.peek(PhotoTile.keyOf(widget.entry));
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
        image: _provider(_bytes!),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, sync) =>
            frame == null && !sync && thumb != null
            ? Image.memory(
                thumb,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
              )
            : child,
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
