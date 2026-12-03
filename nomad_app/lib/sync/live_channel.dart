import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

/// The sync server's live notes (WebSocket `/live`). A note means "something
/// you can see changed": [onChanged] runs a sync at once. No content comes
/// this way, so a dropped connection loses nothing: polling carries on.
///
/// Closed while the app is in the background (no battery spent), reopened on
/// return; after a drop it retries after 2, 4, 8… seconds, at most a minute.
class LiveChannel {
  LiveChannel(this.base, {required this.onChanged});

  final Uri base;
  final VoidCallback onChanged;

  final ValueNotifier<bool> connected = ValueNotifier(false);
  String? Function()? _token;
  WebSocket? _socket;
  Timer? _retry;
  int _failures = 0;
  bool _foreground = true;
  AppLifecycleListener? _lifecycle;

  bool get _wanted => _token != null && _foreground;

  Uri get _url => base.replace(
    scheme: base.scheme == 'https' ? 'wss' : 'ws',
    path: '${base.path.endsWith('/') ? base.path : '${base.path}/'}live',
  );

  /// Opens and keeps the connection for the account whose token [token] gives.
  void start(String? Function() token) {
    _token = token;
    _lifecycle ??= AppLifecycleListener(
      onResume: () {
        _foreground = true;
        unawaited(_connect());
        onChanged(); // catch up on what changed while away
      },
      onPause: () {
        _foreground = false;
        _close();
      },
    );
    _failures = 0;
    unawaited(_connect());
  }

  /// Signed out or offline mode: closes and stops retrying.
  void stop() {
    _token = null;
    _close();
  }

  void _close() {
    _retry?.cancel();
    _retry = null;
    final socket = _socket;
    _socket = null;
    connected.value = false;
    unawaited(socket?.close());
  }

  Future<void> _connect() async {
    if (!_wanted || _socket != null) return;
    final token = _token?.call();
    if (token == null) return;
    try {
      final socket = await WebSocket.connect(_url.replace(queryParameters: {'token': token}).toString())
          .timeout(const Duration(seconds: 70)); // Render's free plan may be waking up
      if (!_wanted) {
        await socket.close();
        return;
      }
      socket.pingInterval = const Duration(seconds: 25);
      _socket = socket;
      _failures = 0;
      connected.value = true;
      socket.listen(
        (message) {
          try {
            if ((jsonDecode('$message') as Map)['type'] == 'changed') onChanged();
          } catch (_) {}
        },
        onDone: _dropped,
        onError: (Object _) => _dropped(),
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('NOMAD live: not connected ($e)');
      _dropped();
    }
  }

  void _dropped() {
    _socket = null;
    connected.value = false;
    if (!_wanted) return;
    _failures++;
    final wait = Duration(seconds: (2 << (_failures - 1).clamp(0, 5)).clamp(2, 60));
    _retry?.cancel();
    _retry = Timer(wait, () => unawaited(_connect()));
  }
}
