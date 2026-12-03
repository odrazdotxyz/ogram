import 'package:flutter/material.dart';

import '../core/core.dart';
import '../photos/photo_tile.dart';
import '../services.dart';
import 'picture_view.dart';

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
  TimelineEntry tapped,
) async {
  if (tapped.phone == null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text(serverOnlyNote)));
    return;
  }
  final entries = [
    for (final e in shown)
      if (e.phone != null) e,
  ];
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          ViewerPage(entries: entries, initial: entries.indexOf(tapped)),
    ),
  );
}

/// The full-screen viewer over a fixed list of phone pictures: swipe for the
/// next, a tap hides or shows the top line and the actions.
class ViewerPage extends StatefulWidget {
  const ViewerPage({super.key, required this.entries, required this.initial});

  final List<TimelineEntry> entries;
  final int initial;

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  late final PageController _pages = PageController(
    initialPage: widget.initial,
  );
  late int _index = widget.initial;
  bool _chrome = true;
  bool _zoomed = false;

  TimelineEntry get _current => widget.entries[_index];

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Widget _page(TimelineEntry e) {
    final a = e.phone!;
    final Widget body = a.kind == Kind.video
        ? _Poster(entry: e)
        : PictureView(
            entry: e,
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
          PageView.builder(
            controller: _pages,
            physics: _zoomed
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: widget.entries.length,
            onPageChanged: (i) => setState(() {
              _index = i;
              _zoomed = false;
            }),
            itemBuilder: (context, i) => _page(widget.entries[i]),
          ),
          if (_chrome)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: _TopLine(label: whereLabel(_current)),
            ),
        ],
      ),
    );
  }
}

class _TopLine extends StatelessWidget {
  const _TopLine({required this.label});

  final String label;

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
        ],
      ),
    ),
  );
}

/// A video's still, until it can play.
class _Poster extends StatelessWidget {
  const _Poster({required this.entry});

  final TimelineEntry entry;

  @override
  Widget build(BuildContext context) {
    final thumb = Services.of(context).thumbnails.peek(PhotoTile.keyOf(entry));
    return thumb == null
        ? const SizedBox.expand()
        : Center(
            child: Image.memory(
              thumb,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          );
  }
}
