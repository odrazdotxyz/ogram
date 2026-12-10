import 'package:flutter/material.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../services.dart';
import '../theme/appearance.dart';
import 'add_connection_page.dart';

/// Settings: the connection, deleting, and the appearance. Sync and the
/// archive storage come with a later version.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  Server? _server;
  bool _loaded = false;
  MediaManagement _management = MediaManagement.unavailable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Android's Media management page: read it again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _readManagement();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _load();
      _readManagement();
    }
  }

  Future<void> _readManagement() async {
    var m = MediaManagement.unavailable;
    try {
      m = await Services.of(context).phone.mediaManagement();
    } catch (_) {
      // as if Android 11
    }
    if (mounted) setState(() => _management = m);
  }

  Future<void> _load() async {
    _loaded = true;
    Server? s;
    try {
      s = await Services.of(context).core.server();
    } on CoreException {
      s = null;
    }
    if (mounted) setState(() => _server = s);
  }

  Future<void> _remove() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this connection?'),
        content: const Text(
          'ogram forgets the server and its sign-in. Nothing is deleted on the server or on this phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final s = Services.of(context);
    await s.core.removeServer();
    s.timeline.refresh();
    await _load();
  }

  static String _vendor(String adapter) => switch (adapter) {
    'opencloud' => 'OpenCloud',
    'nextcloud' => 'Nextcloud',
    _ => 'WebDAV',
  };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final appearance = Services.of(context).appearance;
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Semantics(
        header: true,
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          header('Connections'),
          if (_server != null)
            ListTile(
              minTileHeight: 56,
              leading: const Icon(Icons.cloud_outlined),
              title: Text(
                Uri.tryParse(_server!.url)?.host ?? _server!.url,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(_vendor(_server!.adapter)),
              trailing: TextButton(
                onPressed: _remove,
                child: const Text('Remove'),
              ),
            )
          else if (_loaded)
            ListTile(
              minTileHeight: 56,
              leading: const Icon(Icons.add),
              title: const Text('Add a connection'),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AddConnectionPage()),
                );
                if (mounted) _load();
              },
            ),
          if (_management != MediaManagement.unavailable) ...[
            header('Deleting'),
            ListTile(
              minTileHeight: 56,
              leading: const Icon(Icons.delete_outline),
              title: const Text('Delete without asking'),
              subtitle: Text(
                _management == MediaManagement.allowed
                    ? 'Allowed'
                    : 'Android asks before each delete',
              ),
              onTap: () => Services.of(context).phone.openMediaManagement(),
            ),
          ],
          header('Appearance'),
          ValueListenableBuilder<Appearance>(
            valueListenable: appearance,
            builder: (context, value, _) => RadioGroup<Appearance>(
              groupValue: value,
              onChanged: (a) {
                if (a != null) appearance.set(a);
              },
              child: Column(
                children: [
                  for (final (a, label) in [
                    (Appearance.system, 'System'),
                    (Appearance.light, 'Light'),
                    (Appearance.dark, 'Dark'),
                    (Appearance.oled, 'OLED'),
                  ])
                    RadioListTile<Appearance>(value: a, title: Text(label)),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Sync and the archive storage come in a later version.',
              style: TextStyle(color: t.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
