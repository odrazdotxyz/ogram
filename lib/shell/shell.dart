import 'package:flutter/material.dart';

import '../archive/archive_tab.dart';
import '../library/library_tab.dart';
import '../photos/photos_tab.dart';
import '../delete/delete_flow.dart';
import '../delete/delete_plan.dart';
import '../selection/selection_bars.dart';
import '../services.dart';
import '../settings/errors.dart';
import '../settings/folder_picker.dart';
import '../settings/nextcloud_poller.dart';

/// The three tabs (bottom bar option A: icons with labels, 64 dp). Each tab
/// keeps its state while another is shown. On start it takes up a browser
/// sign-in the app was stopped in.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  bool _resumed = false;
  NextcloudPoller? _mine;

  static const _tabs = [
    PhotosTab(key: Key('tab-Photos')),
    LibraryTab(key: Key('tab-Library')),
    ArchiveTab(key: Key('tab-Archive')),
  ];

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
    _mine?.stop();
    super.dispose();
  }

  void _tell(String text) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    });
  }

  /// A browser sign-in left when the app was stopped: Nextcloud's is polled to
  /// its end, with a banner to cancel it; OpenCloud's cannot be finished (the
  /// browser's answer went to the old process) and is dropped, saying so.
  Future<void> _resumeLogin() async {
    final s = Services.of(context);
    switch (await s.pending.get()) {
      case 'oidc':
        try {
          await s.core.cancelLogin();
        } catch (_) {
          // nothing to cancel
        } finally {
          await s.pending.set(null);
        }
        _tell('Sign-in was interrupted; start it again');
      case 'nextcloud':
        final poller = NextcloudPoller(
          core: s.core,
          pending: s.pending,
          onDone: (server) async {
            _finished();
            if (server == null || !mounted) return;
            s.timeline.refresh();
            final photos = await s.core.photosFolder();
            if (!photos.chosen && mounted) {
              Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const FolderPicker()));
            }
          },
          onError: (code) {
            _finished();
            _tell(errorText(code));
          },
        );
        _mine = poller;
        s.nextcloudLogin.value?.stop();
        s.nextcloudLogin.value = poller..start();
        if (mounted) setState(() {});
    }
  }

  void _finished() {
    final s = Services.of(context);
    if (s.nextcloudLogin.value == _mine) s.nextcloudLogin.value = null;
    _mine = null;
    if (mounted) setState(() {});
  }

  Future<void> _cancel() async {
    final s = Services.of(context);
    _mine?.stop();
    _finished();
    await s.core.cancelLogin();
    await s.pending.set(null);
  }

  @override
  Widget build(BuildContext context) {
    final s = Services.of(context);
    return ListenableBuilder(
      listenable: s.selection,
      builder: (context, _) => PopScope(
        // Back ends a selection before it leaves anything.
        canPop: !s.selection.active,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) s.selection.clear();
        },
        child: _scaffold(context, s),
      ),
    );
  }

  /// Deletes the selection as the Photos view shows it; it ends once
  /// something went.
  Future<void> _delete(Services s) async {
    final picked = s.selection.pick(s.timeline.all);
    final r = await deleteEntries(context, picked, scopeOf(s.timeline.show));
    if (r.any) s.selection.clear();
  }

  Widget _scaffold(BuildContext context, Services s) {
    return Scaffold(
      body: Column(
        children: [
          ValueListenableBuilder<NextcloudPoller?>(
            valueListenable: s.nextcloudLogin,
            builder: (context, poller, _) => poller != null && poller == _mine
                ? SafeArea(
                    bottom: false,
                    child: MaterialBanner(
                      content: const Text('Finishing the Nextcloud sign-in…'),
                      leading: const Icon(Icons.cloud_sync_outlined),
                      actions: [
                        TextButton(
                          onPressed: _cancel,
                          child: const Text('Cancel'),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: _mine != null,
              child: IndexedStack(index: _tab, children: _tabs),
            ),
          ),
        ],
      ),
      bottomNavigationBar: s.selection.active
          ? SelectionBar(onDelete: () => _delete(s))
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) {
                s.selection.clear();
                setState(() => _tab = i);
              },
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
