import 'package:flutter/material.dart';

import '../core/core.dart';
import '../delete/delete_flow.dart';
import '../delete/delete_plan.dart';
import '../photos/photo_tile.dart';
import '../photos/timeline_model.dart';
import '../selection/selection.dart';
import '../selection/selection_bars.dart';
import '../services.dart';
import '../viewer/viewer_page.dart';

/// A folder's pictures: a phone album, a server folder, or the favorites.
/// A long-press selects, with the page's own selection and bar.
class FolderPage extends StatefulWidget {
  const FolderPage._({
    required this.title,
    required this.test,
    required this.scope,
  });

  factory FolderPage.phone(String album) => FolderPage._(
    title: album,
    scope: DeleteScope.phone,
    test: (e) => e.phone != null && e.phone!.folder == album,
  );

  factory FolderPage.server(Folder f) => FolderPage._(
    title: f.name,
    scope: DeleteScope.server,
    test: (e) => e.server != null && e.server!.path.startsWith('${f.path}/'),
  );

  factory FolderPage.favorites() => FolderPage._(
    title: 'Favorites',
    test: (e) => e.favorite,
    scope: DeleteScope.all,
  );

  final String title;
  final bool Function(TimelineEntry) test;

  /// Which copy Delete removes here.
  final DeleteScope scope;

  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  final _selection = Selection();
  TimelineModel? _timeline;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timeline ??= Services.of(context).timeline..loaded.addListener(_loaded);
  }

  void _loaded() => _selection.keepOnly(_timeline!.all);

  @override
  void dispose() {
    _timeline?.loaded.removeListener(_loaded);
    _selection.dispose();
    super.dispose();
  }

  Future<void> _delete(List<TimelineEntry> shown) async {
    final r = await deleteEntries(
      context,
      _selection.pick(shown),
      widget.scope,
    );
    if (r.any && mounted) _selection.clear();
  }

  @override
  Widget build(BuildContext context) {
    final timeline = _timeline!;
    final sel = _selection;
    return ListenableBuilder(
      listenable: Listenable.merge([timeline, sel]),
      builder: (context, _) {
        final entries = timeline.all.where(widget.test).toList()
          ..sort(
            (a, b) => (b.when ?? DateTime(0)).compareTo(a.when ?? DateTime(0)),
          );
        return PopScope(
          canPop: !sel.active,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) sel.clear();
          },
          child: Scaffold(
            appBar: sel.active
                ? SelectionTopBar(count: sel.count, onClose: sel.clear)
                : AppBar(title: Text(widget.title)),
            bottomNavigationBar: sel.active
                ? SelectionBar(onDelete: () => _delete(entries))
                : null,
            body: entries.isEmpty
                ? const Center(child: Text('No pictures here'))
                : GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 2,
                          crossAxisSpacing: 2,
                        ),
                    itemCount: entries.length,
                    itemBuilder: (context, i) => PhotoTile(
                      entry: entries[i],
                      selected: sel.contains(entries[i]),
                      onLongPress: () => sel.toggle(entries[i]),
                      onTap: sel.active
                          ? () => sel.toggle(entries[i])
                          : () => openViewer(
                              context,
                              entries,
                              entries[i],
                              scope: widget.scope,
                            ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
