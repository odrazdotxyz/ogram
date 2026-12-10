import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../photos/allow_row.dart';
import '../photos/photo_tile.dart';
import '../selection/selection_bars.dart';
import '../services.dart';
import '../theme/palette.dart';

/// How long until Android removes it for good: "30 days", "1 day", "Today".
String daysLeft(DateTime expires, DateTime now) {
  final days = (expires.difference(now).inMinutes / (24 * 60)).round();
  if (days <= 0) return 'Today';
  return days == 1 ? '1 day' : '$days days';
}

/// Android's trash: what this app and others deleted, latest first. A tap
/// selects; the selection is restored or deleted for good, and Empty trash
/// deletes all of it, each after Android's own question.
class TrashPage extends StatefulWidget {
  const TrashPage({super.key});

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  List<TrashedAsset>? _items;
  bool _allowed = true;
  final Set<String> _selected = {};
  bool _asking = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_items == null) _load();
  }

  Future<void> _load() async {
    final phone = Services.of(context).phone;
    var allowed = false;
    var items = const <TrashedAsset>[];
    try {
      final a = await phone.access();
      allowed = a == PhoneAccess.granted || a == PhoneAccess.limited;
      if (allowed) items = await phone.trashed();
    } catch (_) {
      // as if empty
    }
    if (!mounted) return;
    setState(() {
      _allowed = allowed;
      _items = items;
      _selected.retainAll(items.map((x) => x.id));
    });
  }

  Future<void> _allow() async {
    final phone = Services.of(context).phone;
    if (await phone.request() == PhoneAccess.blocked) {
      await phone.openSettings();
    }
    await _load();
  }

  /// Asks Android; on yes the page and the timeline read again.
  Future<void> _ask(
    Future<TrashAnswer> Function(PhoneLibrary, List<String>) request,
    List<String> ids,
  ) async {
    if (_asking || ids.isEmpty) return;
    _asking = true;
    final s = Services.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      TrashAnswer a;
      try {
        a = await request(s.phone, ids);
      } catch (_) {
        a = TrashAnswer.declined;
      }
      if (a == TrashAnswer.busy) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Another delete is waiting for an answer'),
            ),
          );
      }
      if (a != TrashAnswer.done) return;
      _selected.removeAll(ids);
      await _load();
      await s.timeline.refresh();
    } finally {
      _asking = false;
    }
  }

  void _toggle(String id) =>
      setState(() => _selected.remove(id) || _selected.add(id));

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final selecting = _selected.isNotEmpty;
    final p = Theme.of(context).extension<Palette>()!;
    final now = DateTime.now();
    final Widget body;
    if (items == null) {
      body = const SizedBox.shrink();
    } else if (!_allowed) {
      body = ListView(
        children: [
          AllowRow(
            onAllow: _allow,
            reason: 'To show what Android keeps in its trash',
          ),
        ],
      );
    } else if (items.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Nothing in the trash. Deleted pictures stay here 30 days.',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.muted),
          ),
        ),
      );
    } else {
      body = GridView.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 2,
          crossAxisSpacing: 2,
        ),
        itemCount: items.length,
        itemBuilder: (context, i) => _TrashTile(
          item: items[i],
          left: daysLeft(items[i].expires, now),
          selected: _selected.contains(items[i].id),
          onTap: () => _toggle(items[i].id),
        ),
      );
    }
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selected.clear);
      },
      child: Scaffold(
        appBar: selecting
            ? SelectionTopBar(
                count: _selected.length,
                onClose: () => setState(_selected.clear),
              )
            : AppBar(
                title: const Text('Trash'),
                actions: [
                  if (items != null && items.isNotEmpty)
                    IconButton(
                      tooltip: 'Empty trash',
                      icon: const Icon(Icons.delete_sweep),
                      onPressed: () => _ask(
                        (phone, ids) => phone.deleteForever(ids),
                        [for (final x in items) x.id],
                      ),
                    ),
                ],
              ),
        bottomNavigationBar: selecting
            ? SelectionActions(
                actions: [
                  SelectionAction(
                    icon: Icons.restore_from_trash,
                    label: 'Restore',
                    onPressed: () => _ask(
                      (phone, ids) => phone.restore(ids),
                      _picked(items!),
                    ),
                  ),
                  SelectionAction(
                    icon: Icons.delete_forever,
                    label: 'Delete forever',
                    onPressed: () => _ask(
                      (phone, ids) => phone.deleteForever(ids),
                      _picked(items!),
                    ),
                  ),
                ],
              )
            : null,
        body: body,
      ),
    );
  }

  /// The selected ids, in the page's order.
  List<String> _picked(List<TrashedAsset> items) => [
    for (final x in items)
      if (_selected.contains(x.id)) x.id,
  ];
}

class _TrashTile extends StatefulWidget {
  _TrashTile({
    required this.item,
    required this.left,
    required this.selected,
    required this.onTap,
  }) : super(key: ValueKey('trash:${item.id}'));

  final TrashedAsset item;
  final String left;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TrashTile> createState() => _TrashTileState();
}

class _TrashTileState extends State<_TrashTile> {
  Future<Uint8List?>? _thumb;

  String get _key => 'trash:${widget.item.id}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _thumb ??= _load();
  }

  Future<Uint8List?> _load() {
    final s = Services.of(context);
    return s.thumbnails.get(_key, () => s.phone.thumbnail(widget.item.id, 256));
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    final x = widget.item;
    final video = x.kind == Kind.video;
    return Semantics(
      label:
          '${x.name}, ${video ? 'Video, ' : ''}'
          '${widget.left == 'Today' ? 'deleted for good today' : '${widget.left} left'}'
          '${widget.selected ? ', Selected' : ''}',
      image: true,
      button: true,
      selected: widget.selected,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onTap,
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
              left: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(6, 2, 6, 3),
                decoration: const BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.only(topRight: Radius.circular(8)),
                ),
                child: Text(
                  widget.left,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
            if (video)
              Positioned(
                right: 4,
                bottom: 4,
                child: TileBadge(icon: Icons.play_arrow, palette: p),
              ),
            if (widget.selected)
              Positioned(left: 4, top: 4, child: SelectedCheck(palette: p)),
          ],
        ),
      ),
    );
  }
}
