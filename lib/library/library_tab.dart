import 'package:flutter/material.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../photos/timeline_model.dart';
import '../services.dart';
import '../settings/add_connection_page.dart';
import '../shell/top_bar.dart';
import '../theme/palette.dart';
import '../trash/trash_page.dart';
import 'folder_page.dart';
import 'new_folder_dialog.dart';

/// The Library: cards for Favorites and Trash, then the folders on this phone
/// and on the server, with their counts. + makes a server folder.
class LibraryTab extends StatefulWidget {
  const LibraryTab({super.key});

  @override
  State<LibraryTab> createState() => _LibraryTabState();
}

class _LibraryTabState extends State<LibraryTab> {
  Server? _server;
  PhotosFolder? _photos;
  List<Folder> _serverFolders = const [];
  List<PhoneFolder> _phoneFolders = const [];

  /// What is in Android's trash; null without access.
  int? _trashCount;
  TimelineModel? _timeline;
  int _generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timeline == null) {
      // Reload when a timeline arrives, not on every filter change.
      _timeline = Services.of(context).timeline..loaded.addListener(_load);
      _load();
    }
  }

  @override
  void dispose() {
    _timeline?.loaded.removeListener(_load);
    super.dispose();
  }

  /// Reads the folders and counts. What cannot be read now (the server is not
  /// reachable) stays as it was shown; an earlier load that ends later is
  /// ignored.
  Future<void> _load() async {
    final gen = ++_generation;
    final s = Services.of(context);
    var server = _server, photos = _photos, folders = _serverFolders;
    try {
      final now = await s.core.server();
      var nowPhotos = now == null ? null : await s.core.photosFolder();
      final nowFolders = nowPhotos != null && nowPhotos.chosen
          ? await s.core.listFolders(nowPhotos.folder)
          : const <Folder>[];
      server = now;
      photos = nowPhotos;
      folders = nowFolders;
    } on CoreException {
      // as it was; the Photos tab says when the server is not reachable
    }
    var phone = _phoneFolders;
    try {
      phone = await s.phone.folders();
    } catch (_) {
      // as it was
    }
    var trash = _trashCount;
    try {
      final a = await s.phone.access();
      trash = a == PhoneAccess.granted || a == PhoneAccess.limited
          ? (await s.phone.trashed()).length
          : null;
    } catch (_) {
      // as it was
    }
    if (!mounted || gen != _generation) return;
    setState(() {
      _server = server;
      _photos = photos;
      _serverFolders = folders;
      _phoneFolders = phone;
      _trashCount = trash;
    });
  }

  Future<void> _newFolder() async {
    final created = await showDialog<String>(
      context: context,
      builder: (_) => NewFolderDialog(
        parent: _photos!.folder,
        core: Services.of(context).core,
      ),
    );
    if (created != null) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = Services.of(context);
    final p = Theme.of(context).extension<Palette>()!;
    final entries = s.timeline.all;
    final favorites = entries.where((e) => e.favorite).length;
    final canCreate = _server != null && (_photos?.chosen ?? false);
    return Scaffold(
      appBar: TopBar(
        actions: [
          if (canCreate)
            IconButton(
              tooltip: 'New folder',
              icon: const Icon(Icons.add),
              onPressed: _newFolder,
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await s.timeline.refresh();
          await _load();
        },
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: _Card(
                      icon: Icons.star_outline,
                      title: 'Favorites',
                      subtitle: favorites == 1
                          ? '1 picture'
                          : '$favorites pictures',
                      onTap: () => _open(FolderPage.favorites()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Card(
                      icon: Icons.delete_outline,
                      title: 'Trash',
                      subtitle: switch (_trashCount) {
                        null => null,
                        1 => '1 item',
                        final n => '$n items',
                      },
                      onTap: () async {
                        await _open(const TrashPage());
                        if (mounted) _load();
                      },
                    ),
                  ),
                ],
              ),
            ),
            _Header(title: 'On this phone', palette: p),
            if (_phoneFolders.isEmpty)
              ListTile(
                title: Text(
                  'No folders, or no access to your photos',
                  style: TextStyle(color: p.muted),
                ),
              ),
            for (final f in _phoneFolders)
              _FolderRow(
                icon: Icons.phone_android,
                name: f.name,
                count: f.count,
                onTap: () => _open(FolderPage.phone(f.name)),
              ),
            _Header(
              title: 'On your server',
              trailing: _server == null ? null : _host(_server!.url),
              palette: p,
            ),
            if (_server == null)
              ListTile(
                minTileHeight: 56,
                leading: Icon(Icons.cloud_outlined, color: p.ink),
                title: const Text('Connect a server'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AddConnectionPage()),
                ),
              )
            else
              for (final f in _serverFolders)
                _FolderRow(
                  icon: Icons.cloud_outlined,
                  name: f.name,
                  count: entries
                      .where(
                        (e) =>
                            e.server != null &&
                            e.server!.path.startsWith('${f.path}/'),
                      )
                      .length,
                  onTap: () => _open(FolderPage.server(f)),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  static String _host(String url) => Uri.tryParse(url)?.host ?? url;
}

class _Card extends StatelessWidget {
  const _Card({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    return Material(
      color: p.raised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 88),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: p.ink),
                const SizedBox(height: 8),
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (subtitle != null)
                  Text(subtitle!, style: TextStyle(color: p.muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.palette, this.trailing});

  final String title;
  final String? trailing;
  final Palette palette;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (trailing != null)
          Flexible(
            child: Text(
              trailing!,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.muted),
            ),
          ),
      ],
    ),
  );
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.icon,
    required this.name,
    required this.count,
    required this.onTap,
  });

  final IconData icon;
  final String name;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    return ListTile(
      minTileHeight: 56,
      leading: Icon(Icons.folder_outlined, color: p.ink),
      title: Text(name, overflow: TextOverflow.ellipsis),
      trailing: Text('$count', style: TextStyle(color: p.muted)),
      onTap: onTap,
    );
  }
}
