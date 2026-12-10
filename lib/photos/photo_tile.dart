import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../services.dart';
import 'thumbnail_cache.dart';
import '../theme/palette.dart';

/// One picture of the grid: its thumbnail, a badge for where it lives (each
/// with its own shape and label, colour is never the only signal), a star
/// when it is a favorite and a play mark when it is a video.
class PhotoTile extends StatefulWidget {
  /// Keyed by its picture: a grid that reorders never hands one picture's
  /// state (and its thumbnail) to another.
  PhotoTile({
    required this.entry,
    this.onTap,
    this.onLongPress,
    this.selected = false,
  }) : super(key: ValueKey(keyOf(entry)));

  /// The picture's identity, also its thumbnail cache key.
  static String keyOf(TimelineEntry e) {
    if (e.phone != null) return 'phone:${e.phone!.id}';
    if (e.server != null) return 'server:${e.server!.path}:${e.server!.etag}';
    return 'archive:${e.archive!.id}';
  }

  final TimelineEntry entry;

  /// Opens the picture, or toggles it while selecting.
  final VoidCallback? onTap;

  /// Selects it.
  final VoidCallback? onLongPress;

  /// Picked in a selection: a round check, and nothing else.
  final bool selected;

  @override
  State<PhotoTile> createState() => _PhotoTileState();
}

({IconData icon, String label}) badgeOf(TimelineEntry e) => switch (e.state) {
  EntryState.phone => (icon: Icons.phone_android, label: 'On this phone'),
  EntryState.server => (icon: Icons.cloud_outlined, label: 'On the server'),
  EntryState.both => (icon: Icons.cloud_done, label: 'On phone and server'),
  EntryState.archived => (icon: Icons.inventory_2, label: 'Archived'),
};

class _PhotoTileState extends State<PhotoTile> {
  Future<Uint8List?>? _thumb;

  String get _key => PhotoTile.keyOf(widget.entry);

  ThumbnailCache? _cache;

  @override
  void dispose() {
    _cache?.cancel(_key); // scrolled past before its thumbnail started
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _thumb ??= _load();
  }

  @override
  void didUpdateWidget(PhotoTile old) {
    super.didUpdateWidget(old);
    if (old.entry != widget.entry) _thumb = _load();
  }

  Future<Uint8List?> _load() {
    final s = Services.of(context);
    _cache = s.thumbnails;
    final e = widget.entry;
    return s.thumbnails.get(_key, () {
      if (e.phone != null) return s.phone.thumbnail(e.phone!.id, 256);
      if (e.server != null) {
        return s.core.thumbnail(e.server!.path, e.server!.etag, 256);
      }
      return s.core.archiveThumbnail(e.archive!.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    final e = widget.entry;
    final badge = badgeOf(e);
    final name = e.phone?.name ?? e.server?.name ?? e.archive!.name;
    final kind = e.phone?.kind ?? e.server?.kind ?? e.archive!.kind;
    final video = kind == Kind.video;
    return Semantics(
      label:
          '$name, ${video ? 'Video, ' : ''}${badge.label}'
          '${e.favorite ? ', Favorite' : ''}'
          '${widget.selected ? ', Selected' : ''}',
      image: true,
      button: widget.onTap != null,
      selected: widget.selected,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<Uint8List?>(
              future: _thumb,
              initialData: Services.of(context).thumbnails.peek(_key),
              builder: (context, snap) => snap.data == null
                  ? ColoredBox(
                      color: p.raised,
                      child: Icon(Icons.image_outlined, color: p.muted),
                    )
                  : Image.memory(
                      snap.data!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
            ),
            Positioned(
              right: 4,
              bottom: 4,
              child: TileBadge(icon: badge.icon, palette: p),
            ),
            if (video)
              Positioned(
                left: 4,
                bottom: 4,
                child: TileBadge(icon: Icons.play_arrow, palette: p),
              ),
            if (e.favorite)
              Positioned(
                right: 4,
                top: 4,
                child: TileBadge(icon: Icons.star, palette: p),
              ),
            if (widget.selected)
              Positioned(left: 4, top: 4, child: SelectedCheck(palette: p)),
          ],
        ),
      ),
    );
  }
}

/// The round check of a selected picture: the accent on a white ring, which
/// reads on any picture.
class SelectedCheck extends StatelessWidget {
  const SelectedCheck({super.key, required this.palette});

  final Palette palette;

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      color: Colors.white,
      shape: BoxShape.circle,
    ),
    child: Icon(Icons.check_circle, size: 26, color: palette.accent),
  );
}

/// A small round mark on a tile: where it lives, a video, a favorite.
class TileBadge extends StatelessWidget {
  const TileBadge({super.key, required this.icon, required this.palette});

  final IconData icon;
  final Palette palette;

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(color: palette.badge, shape: BoxShape.circle),
    child: Icon(icon, size: 14, color: Colors.white),
  );
}
