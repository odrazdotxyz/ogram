import 'package:flutter/material.dart';

import '../shell/top_bar.dart';

/// The Photos tab (the timeline comes with Task 8).
class PhotosTab extends StatefulWidget {
  const PhotosTab({super.key});

  @override
  State<PhotosTab> createState() => _PhotosTabState();
}

class _PhotosTabState extends State<PhotosTab> {
  @override
  Widget build(BuildContext context) =>
      const Scaffold(appBar: TopBar(), body: SizedBox.shrink());
}
