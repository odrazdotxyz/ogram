import 'package:flutter/material.dart';

import '../theme/palette.dart';

/// "Allow access to your photos", with why: shown where the phone's pictures
/// would be.
class AllowRow extends StatelessWidget {
  const AllowRow({
    super.key,
    required this.onAllow,
    this.reason = 'To show this phone\'s pictures beside your server\'s',
  });

  final VoidCallback onAllow;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Material(
        color: p.raised,
        borderRadius: BorderRadius.circular(12),
        child: ListTile(
          minTileHeight: 56,
          leading: Icon(Icons.photo_library_outlined, color: p.ink),
          title: const Text('Allow access to your photos'),
          subtitle: Text(reason, style: TextStyle(color: p.muted)),
          onTap: onAllow,
        ),
      ),
    );
  }
}
