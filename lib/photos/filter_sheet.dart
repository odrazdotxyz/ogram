import 'package:flutter/material.dart';

import 'timeline_model.dart';

/// Show All, Phone or Server, and Favorites only (they combine).
class FilterSheet extends StatelessWidget {
  const FilterSheet({super.key, required this.model});

  final TimelineModel model;

  static String label(Show s) => switch (s) {
    Show.all => 'All',
    Show.phone => 'Phone',
    Show.server => 'Server',
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                'Show',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            RadioGroup<Show>(
              groupValue: model.show,
              onChanged: (v) {
                if (v != null) model.show = v;
                Navigator.of(context).pop();
              },
              child: Column(
                children: [
                  for (final s in Show.values)
                    RadioListTile<Show>(value: s, title: Text(label(s))),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('Favorites only'),
              value: model.favoritesOnly,
              onChanged: (v) => model.favoritesOnly = v,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
