import 'package:flutter/material.dart';

import '../shell/top_bar.dart';

/// The Archive tab: its content comes with a later plan.
class ArchiveTab extends StatelessWidget {
  const ArchiveTab({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: const TopBar(),
      body: ListView(
        key: const Key('archive-scroll'),
        padding: const EdgeInsets.all(24),
        children: [
          Icon(
            Icons.inventory_2_outlined,
            size: 48,
            color: t.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 16),
          Text(
            'Archive',
            style: t.textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'Browsing and restoring what is kept in your S3 storage comes in a later version.',
            style: t.textTheme.bodyMedium!.copyWith(
              color: t.colorScheme.onSurfaceVariant,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
