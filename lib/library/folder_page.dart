import 'package:flutter/material.dart';

import '../core/core.dart';
import '../photos/photo_tile.dart';
import '../services.dart';
import '../viewer/viewer_page.dart';

/// A folder's pictures: a phone album, a server folder, or the favorites.
class FolderPage extends StatelessWidget {
  const FolderPage._({required this.title, required this.test});

  factory FolderPage.phone(String album) => FolderPage._(
    title: album,
    test: (e) => e.phone != null && e.phone!.folder == album,
  );

  factory FolderPage.server(Folder f) => FolderPage._(
    title: f.name,
    test: (e) => e.server != null && e.server!.path.startsWith('${f.path}/'),
  );

  factory FolderPage.favorites() =>
      FolderPage._(title: 'Favorites', test: (e) => e.favorite);

  final String title;
  final bool Function(TimelineEntry) test;

  @override
  Widget build(BuildContext context) {
    final timeline = Services.of(context).timeline;
    return ListenableBuilder(
      listenable: timeline,
      builder: (context, _) {
        final entries = timeline.all.where(test).toList()
          ..sort(
            (a, b) => (b.when ?? DateTime(0)).compareTo(a.when ?? DateTime(0)),
          );
        return Scaffold(
          appBar: AppBar(title: Text(title)),
          body: entries.isEmpty
              ? const Center(child: Text('No pictures here'))
              : GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 2,
                    crossAxisSpacing: 2,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) => PhotoTile(
                    entry: entries[i],
                    onTap: () => openViewer(context, entries, entries[i]),
                  ),
                ),
        );
      },
    );
  }
}
