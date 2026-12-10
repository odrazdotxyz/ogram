import 'package:flutter/material.dart';

/// The top line while pictures are selected: a close button and the count.
class SelectionTopBar extends StatelessWidget implements PreferredSizeWidget {
  const SelectionTopBar({
    super.key,
    required this.count,
    required this.onClose,
  });

  final int count;
  final VoidCallback onClose;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) => AppBar(
    automaticallyImplyLeading: false,
    leading: IconButton(
      tooltip: 'Clear selection',
      icon: const Icon(Icons.close),
      onPressed: onClose,
    ),
    title: Text('$count selected'),
  );
}

/// One action of a selection's bottom bar: an icon over its label.
class SelectionAction extends StatelessWidget {
  const SelectionAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    excludeFromSemantics: true,
    child: InkResponse(
      onTap: onPressed,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 72, minHeight: 56),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The bar that takes the tab bar's place while pictures are selected: its
/// actions side by side.
class SelectionActions extends StatelessWidget {
  const SelectionActions({super.key, required this.actions});

  final List<SelectionAction> actions;

  @override
  Widget build(BuildContext context) => BottomAppBar(
    // An icon over its label, the label as large as the user's text.
    height: 48 + MediaQuery.textScalerOf(context).scale(20),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Row(children: [for (final a in actions) Expanded(child: a)]),
  );
}

/// The selection bar of the Photos tab and the folder pages: Delete, for
/// now (Back up, Archive, Move and Favorite come with their own plans).
class SelectionBar extends StatelessWidget {
  const SelectionBar({super.key, required this.onDelete});

  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => SelectionActions(
    actions: [
      SelectionAction(
        icon: Icons.delete_outline,
        label: 'Delete',
        onPressed: onDelete,
      ),
    ],
  );
}
