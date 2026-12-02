import 'dart:async';

import '../core/core.dart';
import 'pending_login.dart';

/// Polls a Nextcloud browser login every 2 s until it is done, expired or
/// cancelled. [onDone] gets the server, or null when the login is over
/// without one (expired: the core says not_found).
class NextcloudPoller {
  NextcloudPoller({
    required this.core,
    required this.pending,
    required this.onDone,
    this.onError,
  });

  final Core core;
  final PendingLogin pending;
  final void Function(Server? server) onDone;
  final void Function(String code)? onError;
  Timer? _timer;
  bool _busy = false;

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 2), (_) => _poll());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _poll() async {
    if (_busy) return;
    _busy = true;
    try {
      final p = await core.pollNextcloud();
      if (p.done) {
        stop();
        await pending.set(null);
        onDone(p.server);
      }
    } on CoreException catch (e) {
      if (e.code == 'not_found' ||
          e.code == 'auth' ||
          e.code == 'unsupported' ||
          e.code == 'exists') {
        stop();
        await pending.set(null);
        onError?.call(e.code);
        if (e.code == 'not_found') onDone(null);
      }
      // offline and the like: try again at the next tick
    } finally {
      _busy = false;
    }
  }
}
