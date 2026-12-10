import 'package:flutter/material.dart';

import '../core/core.dart';
import '../delete/delete_flow.dart';
import '../delete/delete_plan.dart';
import '../phone/phone_library.dart';
import '../photos/photo_tile.dart';
import '../services.dart';
import 'info_sheet.dart';
import 'picture_view.dart';
import 'video_view.dart';

const serverOnlyNote =
    'Opening pictures on your server comes in a later version.';

/// Where the viewer's copy lives.
String whereLabel(TimelineEntry e) =>
    e.server != null ? 'On this phone and your server' : 'On this phone';

/// Opens the viewer on [tapped] among [shown] (what the user sees, in its
/// order), keeping only the pictures with a phone copy; a picture without one
/// cannot be opened yet, and says so.
Future<void> openViewer(
  BuildContext context,
  List<TimelineEntry> shown,
  TimelineEntry tapped, {
  DeleteScope scope = DeleteScope.all,
}) async {
  if (tapped.phone == null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text(serverOnlyNote)));
    return;
  }
  var entries = [
    for (final e in shown)
      if (e.phone != null) e,
  ];
  // By the picture, not the object: the list may have been refreshed since
  // the tile was built.
  final key = PhotoTile.keyOf(tapped);
  var initial = entries.indexWhere((e) => PhotoTile.keyOf(e) == key);
  if (initial < 0) {
    entries = [tapped];
    initial = 0;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          ViewerPage(entries: entries, initial: initial, scope: scope),
    ),
  );
}

/// The full-screen viewer over a fixed list of phone pictures: swipe for the
/// next, a tap hides or shows the top line and the actions.
class ViewerPage extends StatefulWidget {
  const ViewerPage({
    super.key,
    required this.entries,
    required this.initial,
    this.scope = DeleteScope.all,
  });

  final List<TimelineEntry> entries;
  final int initial;

  /// Which copy Delete removes: the view the viewer was opened from.
  final DeleteScope scope;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  late final PageController _pages = PageController(
    initialPage: widget.initial,
  );
  late int _index = widget.initial;

  /// The page the viewer has stopped on: only it reads its picture or holds
  /// a player, so swiping past pictures reads nothing.
  late int _settled = widget.initial;
  bool _chrome = true;
  bool _zoomed = false;

  /// The pictures, less those deleted here.
  late final List<TimelineEntry> _entries = [...widget.entries];
  TimelineEntry get _current => _entries[_index];
  double _dragged = 0;
  bool _infoOpen = false;

  Future<void> _info() async {
    if (_infoOpen) return;
    _infoOpen = true;
    final e = _current;
    try {
      PhoneDetails? d;
      try {
        d = await Services.of(context).phone.details(e.phone!.id);
      } catch (_) {}
      if (mounted) await showInfo(context, e, d);
    } finally {
      _infoOpen = false;
    }
  }

  bool _deleting = false;

  /// Deletes the picture shown. Gone from the phone: the next one shows
  /// (the one before at the end), or the viewer closes after the last.
  /// Only its server copy gone: it stays, on this phone.
  Future<void> _delete() async {
    if (_deleting) return;
    _deleting = true;
    try {
      final e = _current;
      final r = await deleteEntries(context, [e], widget.scope);
      if (!mounted) return;
      if (r.phoneGone.contains(e.phone!.id)) {
        if (_entries.length == 1) {
          Navigator.of(context).pop();
          return;
        }
        setState(() {
          _entries.removeAt(_index);
          if (_index >= _entries.length) _index = _entries.length - 1;
          _settled = _index;
          _zoomed = false;
        });
        _pages.jumpToPage(_index);
      } else if (e.server != null && r.serverGone.contains(e.server!.path)) {
        setState(
          () => _entries[_index] = TimelineEntry(
            state: EntryState.phone,
            phone: e.phone,
          ),
        );
      }
    } finally {
      _deleting = false;
    }
  }

  Future<void> _share() async {
    final ok = await Services.of(
      context,
    ).phone.share(_current.phone!.id).catchError((Object _) => false);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('This picture could not be shared.')),
        );
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Widget _page(TimelineEntry e, int i) {
    final a = e.phone!;
    final Widget body = a.kind == Kind.video
        ? VideoView(
            entry: e,
            active: i == _settled,
            ahead: (i - _settled).abs() == 1,
            showControls: _chrome,
          )
        : PictureView(
            entry: e,
            active: i == _settled,
            ahead: (i - _settled).abs() == 1,
            onZoomChanged: (z) => setState(() => _zoomed = z),
          );
    return Semantics(
      key: ValueKey('page:${PhotoTile.keyOf(e)}'),
      container: true,
      label: a.name,
      image: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _chrome = !_chrome),
        // Up, when the picture is not zoomed in: its Info.
        onVerticalDragEnd: _zoomed
            ? null
            : (d) {
                if (_dragged < -80 || (d.primaryVelocity ?? 0) < -600) {
                  _info();
                }
              },
        onVerticalDragUpdate: _zoomed ? null : (d) => _dragged += d.delta.dy,
        onVerticalDragStart: _zoomed ? null : (_) => _dragged = 0,
        child: body,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          NotificationListener<ScrollEndNotification>(
            onNotification: (_) {
              if (_settled != _index) setState(() => _settled = _index);
              return false;
            },
            child: PageView.builder(
              controller: _pages,
              // Builds the pages on either side, so they read ahead.
              allowImplicitScrolling: true,
              physics: _zoomed
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              itemCount: _entries.length,
              onPageChanged: (i) => setState(() {
                _index = i;
                _zoomed = false;
              }),
              itemBuilder: (context, i) => _page(_entries[i], i),
            ),
          ),
          if (_chrome)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: _TopLine(
                label: whereLabel(_current),
                onShare: _share,
                onDelete: _delete,
                onInfo: _info,
              ),
            ),
        ],
      ),
    );
  }
}

class _TopLine extends StatelessWidget {
  const _TopLine({
    required this.label,
    required this.onShare,
    required this.onDelete,
    required this.onInfo,
  });

  final String label;
  final VoidCallback onShare, onDelete, onInfo;

  @override
  Widget build(BuildContext context) => Container(
    color: Colors.black54,
    child: SafeArea(
      bottom: false,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close, color: Colors.white),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 14),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_outlined, color: Colors.white),
            onPressed: onShare,
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline, color: Colors.white),
            onPressed: onDelete,
          ),
          IconButton(
            tooltip: 'Info',
            icon: const Icon(Icons.info_outline, color: Colors.white),
            onPressed: onInfo,
          ),
        ],
      ),
    ),
  );
}
