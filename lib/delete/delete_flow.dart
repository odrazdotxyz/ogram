import 'package:flutter/material.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';
import '../services.dart';
import 'delete_plan.dart';

/// What a delete removed.
class DeleteResult {
  const DeleteResult({this.phoneGone = const {}, this.serverGone = const {}});

  /// Asset ids now in Android's trash.
  final Set<String> phoneGone;

  /// Server paths now in the server's trash.
  final Set<String> serverGone;

  bool get any => phoneGone.isNotEmpty || serverGone.isNotEmpty;
}

int _ops = 0;

String _pictures(int n) => n == 1 ? '1 picture' : '$n pictures';

/// Deletes [entries] as seen in [scope]: asks where a picture on both goes
/// (All), asks before moving server files to the server's trash, lets
/// Android ask for the phone copies (one dialog for all), then deletes the
/// server files. Declining anywhere deletes nothing. Reloads the timeline and
/// says what happened. Never throws.
Future<DeleteResult> deleteEntries(
  BuildContext context,
  List<TimelineEntry> entries,
  DeleteScope scope,
) async {
  const none = DeleteResult();
  final s = Services.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  var plan = planDelete(entries, scope);
  if (plan.needsAsking) {
    final copies = await _askWhere(context, plan, entries.length);
    if (copies == null || !context.mounted) return none;
    plan = planDelete(entries, scope, copies: copies);
  }
  if (plan.isEmpty) return none;
  if (plan.server.isNotEmpty) {
    if (!await _askServer(context, plan.server.length)) return none;
  }

  var phoneGone = <String>{};
  if (plan.phoneIds.isNotEmpty) {
    TrashAnswer answer;
    try {
      answer = await s.phone.moveToTrash(plan.phoneIds);
    } catch (_) {
      answer = TrashAnswer.declined;
    }
    if (answer == TrashAnswer.busy) {
      _tell(messenger, 'Another delete is waiting for an answer');
      return none;
    }
    if (answer != TrashAnswer.done) return none;
    phoneGone = plan.phoneIds.toSet();
  }

  final serverGone = <String>{};
  var changed = 0, failed = 0;
  for (final f in plan.server) {
    try {
      await s.core.deleteServer(f.path, f.etag, op: 'delete-${++_ops}');
      serverGone.add(f.path);
    } on CoreException catch (e) {
      e.code == 'changed' ? changed++ : failed++;
    } catch (_) {
      failed++;
    }
  }

  await s.timeline.refresh();
  final parts = [
    if (phoneGone.isNotEmpty)
      phoneGone.length == 1
          ? 'Moved to the trash'
          : 'Moved ${phoneGone.length} pictures to the trash',
    if (serverGone.isNotEmpty)
      phoneGone.isNotEmpty
          ? "${serverGone.length} in your server's trash"
          : serverGone.length == 1
          ? "Moved to your server's trash"
          : "Moved ${serverGone.length} pictures to your server's trash",
    if (changed > 0)
      '$changed changed on your server and ${changed == 1 ? 'was' : 'were'} kept',
    if (failed > 0) '$failed could not be deleted from your server',
  ];
  if (parts.isNotEmpty) _tell(messenger, parts.join(' · '));
  return DeleteResult(phoneGone: phoneGone, serverGone: serverGone);
}

void _tell(ScaffoldMessengerState? m, String text) => m
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// "Delete from where?" for the pictures on both; null: cancelled.
Future<Copies?> _askWhere(BuildContext context, DeletePlan plan, int all) {
  final both = plan.bothCount;
  final others = all - both;
  final text = [
    both == 1
        ? '1 picture is on this phone and your server.'
        : '$both pictures are on this phone and your server.',
    if (others == 1) 'The other one has one copy; that copy goes.',
    if (others > 1) 'The other $others have one copy each; that copy goes.',
  ].join(' ');
  return showDialog<Copies>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete from where?'),
      content: Text(text),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        for (final (c, label) in const [
          (Copies.phone, 'Phone'),
          (Copies.server, 'Server'),
          (Copies.both, 'Both'),
        ])
          TextButton(
            onPressed: () => Navigator.of(context).pop(c),
            child: Text(label),
          ),
      ],
    ),
  );
}

/// The server's trash is the server's: ogram cannot put files back, so it
/// asks first.
Future<bool> _askServer(BuildContext context, int n) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          n == 1
              ? "Move this picture to your server's trash?"
              : "Move ${_pictures(n)} to your server's trash?",
        ),
        content: const Text(
          "Your server keeps what it deletes in its own trash; ogram can't "
          'put it back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Move to trash'),
          ),
        ],
      ),
    ) ??
    false;
