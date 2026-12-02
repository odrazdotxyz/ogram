import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../settings/settings_page.dart';
import '../theme/ogram_theme.dart';
import '../theme/palette.dart';

/// The top of every tab: the ogram lockup on the left, the gear (Settings) on
/// the right, and an optional row below (the Photos filter).
class TopBar extends StatelessWidget implements PreferredSizeWidget {
  const TopBar({super.key, this.below, this.actions = const []});

  final Widget? below;
  final List<Widget> actions;

  @override
  Size get preferredSize => Size.fromHeight(56 + (below == null ? 0 : 48));

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<Palette>()!;
    return AppBar(
      automaticallyImplyLeading: false,
      titleSpacing: 16,
      title: Semantics(
        label: 'ogram',
        image: true,
        child: SvgPicture.asset(
          lockupAsset(p),
          height: 28,
          excludeFromSemantics: true,
        ),
      ),
      actions: [
        ...actions,
        IconButton(
          tooltip: 'Settings',
          icon: const Icon(Icons.settings_outlined, semanticLabel: 'Settings'),
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
        ),
        const SizedBox(width: 4),
      ],
      bottom: below == null
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: below!,
            ),
    );
  }
}
