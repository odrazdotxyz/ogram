import 'package:flutter/material.dart';

import '../shell/top_bar.dart';

/// The Library tab (its sections come with Task 9).
class LibraryTab extends StatefulWidget {
  const LibraryTab({super.key});

  @override
  State<LibraryTab> createState() => _LibraryTabState();
}

class _LibraryTabState extends State<LibraryTab> {
  @override
  Widget build(BuildContext context) =>
      const Scaffold(appBar: TopBar(), body: SizedBox.shrink());
}
