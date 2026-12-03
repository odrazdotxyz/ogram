import 'package:flutter/material.dart';

import '../core/core.dart';
import '../services.dart';
import 'errors.dart';

/// Choose the server's Photos folder (shared with the web UI): browse the
/// server's folders, or use /Photos/ogram.
class FolderPicker extends StatefulWidget {
  const FolderPicker({super.key});

  @override
  State<FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<FolderPicker> {
  String _path = '/';
  List<Folder> _folders = const [];
  String? _error;
  bool _loading = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && _folders.isEmpty && _error == null) _list('/');
  }

  Future<void> _list(String path) async {
    setState(() {
      _path = path;
      _loading = true;
      _error = null;
    });
    try {
      final f = await Services.of(context).core.listFolders(path);
      if (mounted) setState(() => _folders = f);
    } on CoreException catch (e) {
      if (mounted) {
        setState(() => _error = errorText(e.code, where: Where.folder));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _parent {
    final i = _path.lastIndexOf('/');
    return i <= 0 ? '/' : _path.substring(0, i);
  }

  Future<void> _choose(Future<String> Function(Core core) folder) async {
    final s = Services.of(context);
    try {
      await s.core.setPhotosFolder(await folder(s.core));
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      s.timeline.refresh();
    } on CoreException catch (e) {
      if (mounted) {
        setState(() => _error = errorText(e.code, where: Where.folder));
      }
    }
  }

  Future<String> _default(Core core) async {
    await core.mkdir('/', 'Photos');
    return core.mkdir('/Photos', 'ogram');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return PopScope(
      canPop: _path == '/',
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _list(_parent);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Your Photos folder')),
        body: ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                'The folder of your server whose pictures ogram shows. The web page of your server uses the same choice.',
                style: TextStyle(color: t.colorScheme.onSurfaceVariant),
              ),
            ),
            ListTile(
              minTileHeight: 56,
              leading: const Icon(Icons.folder_open),
              title: Text(_path, overflow: TextOverflow.ellipsis),
            ),
            if (_error != null)
              ListTile(
                title: Text(
                  _error!,
                  style: TextStyle(color: t.colorScheme.error),
                ),
              ),
            if (_loading) const LinearProgressIndicator(),
            if (_path != '/')
              ListTile(
                minTileHeight: 56,
                leading: const Icon(Icons.arrow_upward),
                title: const Text('Up'),
                onTap: () => _list(_parent),
              ),
            for (final f in _folders)
              ListTile(
                minTileHeight: 56,
                leading: const Icon(Icons.folder_outlined),
                title: Text(f.name, overflow: TextOverflow.ellipsis),
                onTap: () => _list(f.path),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton(
                    onPressed: _path == '/'
                        ? null
                        : () => _choose((_) async => _path),
                    child: const Text('Choose this folder'),
                  ),
                  OutlinedButton(
                    onPressed: () => _choose(_default),
                    child: const Text('Use /Photos/ogram'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
