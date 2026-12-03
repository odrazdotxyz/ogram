import 'package:flutter/material.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../services.dart';
import '../theme/appearance.dart';
import '../theme/ogram_theme.dart';
import '../theme/palette.dart';
import 'format.dart';

/// The facts of a phone picture, in a sheet over the viewer: when it was
/// taken, its size, its pixels, a video's length, its phone folder, and its
/// server copy when there is one.
Future<void> showInfo(
  BuildContext context,
  TimelineEntry entry,
  PhoneDetails? details,
) {
  final appearance = Services.of(context).appearance;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    // The route keeps the theme it was opened in: the sheet follows the
    // appearance itself.
    builder: (context) => ValueListenableBuilder<Appearance>(
      valueListenable: appearance,
      builder: (context, a, _) {
        final p = paletteFor(a, MediaQuery.platformBrightnessOf(context));
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.5,
          minChildSize: 0.3,
          maxChildSize: 0.9,
          builder: (context, scroll) => Material(
            color: p.raised,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 16),
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(
                      color: p.muted,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                for (final (label, value) in infoRows(entry, details))
                  _Row(label: label, value: value, palette: p),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// The sheet's rows, in order, as (label, value).
List<(String, String)> infoRows(TimelineEntry e, PhoneDetails? d) {
  final a = e.phone!;
  final s = e.server;
  return [
    ('Taken', formatTaken(a.taken)),
    ('Size', formatSize(a.size)),
    if (d != null && d.width > 0 && d.height > 0)
      ('Dimensions', '${d.width} × ${d.height}'),
    if (d?.duration != null) ('Duration', formatDuration(d!.duration!)),
    (
      'Phone folder',
      d != null && d.folderPath.isNotEmpty ? d.folderPath : a.folder,
    ),
    if (s != null) ('Server', s.path),
    if (s != null)
      (
        'Backup',
        e.confirmed ? 'Backed up' : 'Backed up (matched by name and size)',
      ),
  ];
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, required this.palette});

  final String label, value;
  final Palette palette;

  @override
  Widget build(BuildContext context) => Padding(
    key: ValueKey('info:$label'),
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: palette.muted, fontSize: 12)),
        const SizedBox(height: 2),
        SelectableText(
          value,
          style: TextStyle(color: palette.ink, fontSize: 14),
        ),
      ],
    ),
  );
}
