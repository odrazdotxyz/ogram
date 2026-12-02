import 'package:flutter/material.dart';

import '../archive/archive_tab.dart';
import '../library/library_tab.dart';
import '../photos/photos_tab.dart';
import '../services.dart';
import '../settings/folder_picker.dart';
import '../settings/nextcloud_poller.dart';

/// The three tabs (bottom bar option A: icons with labels, 64 dp). Each tab
/// keeps its state while another is shown.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  bool _resumed = false;
  NextcloudPoller? _poller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_resumed) {
      _resumed = true;
      _resumeLogin();
    }
  }

  @override
  void dispose() {
    _poller?.stop();
    super.dispose();
  }

  /// A browser sign-in left when the app was stopped: Nextcloud's is polled
  /// to its end; OpenCloud's cannot be finished (the browser's answer went to
  /// the old process) and is dropped.
  Future<void> _resumeLogin() async {
    final s = Services.of(context);
    switch (await s.pending.get()) {
      case 'oidc':
        try {
          await s.core.cancelLogin();
        } finally {
          await s.pending.set(null);
        }
      case 'nextcloud':
        _poller = NextcloudPoller(
          core: s.core,
          pending: s.pending,
          onDone: (server) async {
            _poller = null;
            if (server == null || !mounted) return;
            s.timeline.refresh();
            final photos = await s.core.photosFolder();
            if (!photos.chosen && mounted) {
              Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const FolderPicker()));
            }
          },
        )..start();
    }
  }

  static const _tabs = [
    PhotosTab(key: Key('tab-Photos')),
    LibraryTab(key: Key('tab-Library')),
    ArchiveTab(key: Key('tab-Archive')),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _tab, children: _tabs),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.photo_outlined),
            selectedIcon: Icon(Icons.photo),
            label: 'Photos',
          ),
          NavigationDestination(
            icon: Icon(Icons.photo_library_outlined),
            selectedIcon: Icon(Icons.photo_library),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.inventory_2_outlined),
            selectedIcon: Icon(Icons.inventory_2),
            label: 'Archive',
          ),
        ],
      ),
    );
  }
}
