import 'package:flutter/material.dart';

import '../archive/archive_tab.dart';
import '../library/library_tab.dart';
import '../photos/photos_tab.dart';

/// The three tabs (bottom bar option A: icons with labels, 64 dp). Each tab
/// keeps its state while another is shown.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;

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
