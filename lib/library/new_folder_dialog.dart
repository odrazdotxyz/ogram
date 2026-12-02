import 'package:flutter/material.dart';

import '../core/core.dart';

/// Asks for a folder's name and makes it on the server, in [parent]. Pops
/// with the new folder's path.
class NewFolderDialog extends StatefulWidget {
  const NewFolderDialog({super.key, required this.parent, required this.core});

  final String parent;
  final Core core;

  @override
  State<NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<NewFolderDialog> {
  final _name = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? get _problem {
    final n = _name.text.trim();
    if (n.contains('/') || n.contains('\\')) return 'A name without /';
    if (n == '.' || n == '..') return 'Another name';
    return null;
  }

  bool get _ok => _name.text.trim().isNotEmpty && _problem == null && !_busy;

  Future<void> _create() async {
    setState(() => _busy = true);
    try {
      final path = await widget.core.mkdir(widget.parent, _name.text.trim());
      if (mounted) Navigator.of(context).pop(path);
    } on CoreException catch (e) {
      setState(() {
        _busy = false;
        _error = switch (e.code) {
          'exists' => 'A file of that name is there already',
          'offline' => 'The server cannot be reached',
          'invalid' => 'Another name',
          _ => 'The folder could not be made (${e.code})',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New folder on your server'),
      content: TextField(
        controller: _name,
        autofocus: true,
        decoration: InputDecoration(
          labelText: 'Name',
          errorText: _problem ?? _error,
        ),
        onChanged: (_) => setState(() => _error = null),
        onSubmitted: (_) => _ok ? _create() : null,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: _ok ? _create : null,
          child: const Text('Create'),
        ),
      ],
    );
  }
}
