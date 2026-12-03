import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../services.dart';
import 'browser.dart';
import 'errors.dart';
import 'folder_picker.dart';
import 'nextcloud_poller.dart';

/// The client ID and redirect the server's admin registers for ogram.
const oidcClientId = 'ogram';
const oidcRedirect = 'xyz.odraz.ogram:/oauth2redirect';
const oidcScheme = 'xyz.odraz.ogram';

enum _Kind { opencloud, nextcloud, webdav }

/// Null when [s] is a server address: http(s)://host[:port][/path], without a
/// user name or password; else what to say.
String? checkAddress(String s) {
  final u = Uri.tryParse(s.trim());
  if (u == null ||
      !(u.scheme == 'https' || u.scheme == 'http') ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty) {
    return 'An address like https://cloud.example.org';
  }
  return null;
}

/// Add a connection: OpenCloud, Nextcloud or WebDAV, by the browser or by a
/// form. Afterwards the Photos folder is chosen if it is not yet.
class AddConnectionPage extends StatefulWidget {
  const AddConnectionPage({super.key});

  @override
  State<AddConnectionPage> createState() => _AddConnectionPageState();
}

class _AddConnectionPageState extends State<AddConnectionPage> {
  _Kind _kind = _Kind.opencloud;
  bool _form = false;
  bool _busy = false;
  String? _error;
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _secret = TextEditingController();
  NextcloudPoller? _poller;

  Services? _services; // kept for dispose, which cannot look it up

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _services = Services.of(context);
  }

  @override
  void dispose() {
    _poller?.stop();
    if (_services?.nextcloudLogin.value == _poller) {
      _services?.nextcloudLogin.value = null;
    }
    _url.dispose();
    _user.dispose();
    _secret.dispose();
    super.dispose();
  }

  bool get _addressOk => checkAddress(_url.text) == null;
  String get _address => _url.text.trim().replaceAll(RegExp(r'/+$'), '');

  String get _secretLabel => switch (_kind) {
    _Kind.opencloud => 'App token',
    _Kind.nextcloud => 'App password',
    _Kind.webdav => 'Password',
  };

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } on CoreException catch (e) {
      if (mounted) setState(() => _error = errorText(e.code));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connected() async {
    final s = Services.of(context);
    final photos = await s.core.photosFolder();
    if (!mounted) return;
    if (photos.chosen) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      s.timeline.refresh();
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const FolderPicker()),
      );
    }
  }

  Future<void> _connectForm() => _run(() async {
    final (adapter, method) = switch (_kind) {
      _Kind.opencloud => ('opencloud', 'app-token'),
      _Kind.nextcloud => ('nextcloud', 'app-password'),
      _Kind.webdav => ('webdav', 'basic'),
    };
    await Services.of(context).core.connectForm(adapter, method, {
      'url': _address,
      'username': _user.text.trim(),
      'password': _secret.text,
    });
    _secret.clear();
    await _connected();
  });

  Future<void> _oidc() => _run(() async {
    final s = Services.of(context);
    final authUrl = await s.core.beginOIDC(
      'opencloud',
      _address,
      oidcClientId,
      oidcRedirect,
    );
    await s.pending.set('oidc');
    try {
      final callback = await s.browser.authenticate(authUrl, oidcScheme);
      await s.core.completeOIDC(callback);
      await s.pending.set(null);
      await _connected();
    } on BrowserClosed {
      await s.core.cancelLogin();
      await s.pending.set(null);
    } on CoreException {
      await s.pending.set(null);
      rethrow;
    } on Exception {
      // The browser could not be opened at all (no browser, say).
      await s.core.cancelLogin();
      await s.pending.set(null);
      if (mounted) setState(() => _error = 'The browser could not be opened');
    }
  });

  Future<void> _nextcloud() => _run(() async {
    final s = Services.of(context);
    final loginUrl = await s.core.beginNextcloud(
      _address,
      'ogram on ${Platform.operatingSystem}',
    );
    await s.pending.set('nextcloud');
    _startPolling();
    await s.browser.open(Uri.parse(loginUrl));
  });

  void _startPolling() {
    final s = Services.of(context);
    // One Nextcloud login at a time: this one replaces any other being polled.
    s.nextcloudLogin.value?.stop();
    final poller = NextcloudPoller(
      core: s.core,
      pending: s.pending,
      onDone: (server) {
        _release();
        if (server != null && mounted) _connected();
      },
      onError: (code) {
        _release();
        if (mounted) setState(() => _error = errorText(code));
      },
    );
    _poller = poller;
    s.nextcloudLogin.value = poller..start();
    setState(() {});
  }

  void _release() {
    final s = Services.of(context);
    if (s.nextcloudLogin.value == _poller) s.nextcloudLogin.value = null;
    _poller = null;
  }

  Future<void> _cancelNextcloud() async {
    final s = Services.of(context);
    _poller?.stop();
    _release();
    await s.core.cancelLogin();
    await s.pending.set(null);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final addressError = _url.text.isEmpty ? null : checkAddress(_url.text);
    final formReady =
        _addressOk &&
        _user.text.trim().isNotEmpty &&
        _secret.text.isNotEmpty &&
        !_busy;
    final showForm = _kind == _Kind.webdav || _form;
    return Scaffold(
      appBar: AppBar(title: const Text('Add a connection')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<_Kind>(
            segments: const [
              ButtonSegment(value: _Kind.opencloud, label: Text('OpenCloud')),
              ButtonSegment(value: _Kind.nextcloud, label: Text('Nextcloud')),
              ButtonSegment(value: _Kind.webdav, label: Text('WebDAV')),
            ],
            selected: {_kind},
            showSelectedIcon: false,
            onSelectionChanged: (k) => setState(() {
              _kind = k.first;
              _form = false;
              _error = null;
            }),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Server address',
              hintText: 'https://cloud.example.org',
              errorText: addressError,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          if (_poller != null) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text('Finish signing in in the browser; ogram waits here.'),
            TextButton(
              onPressed: _cancelNextcloud,
              child: const Text('Cancel'),
            ),
          ] else if (!showForm) ...[
            FilledButton(
              onPressed: _addressOk && !_busy
                  ? (_kind == _Kind.opencloud ? _oidc : _nextcloud)
                  : null,
              child: const Text('Sign in with the browser'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => setState(() => _form = true),
              child: Text(
                _kind == _Kind.opencloud
                    ? 'Use an app token'
                    : 'Use an app password',
              ),
            ),
          ] else ...[
            TextField(
              controller: _user,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'User name'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _secret,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(labelText: _secretLabel),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: formReady ? _connectForm : null,
              child: const Text('Connect'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: t.colorScheme.error)),
          ],
          if (_busy && _poller == null)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }
}
