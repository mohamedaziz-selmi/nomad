import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:module_groups/module_groups.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';

import 'sync_setup.dart';

/// Chat alerts while the app is closed, through Firebase Cloud Messaging.
///
/// After an online sign-in this phone's push address is given to the NOMAD
/// server; signing out takes it back. The server sends only "New message
/// from Sam" with the group's name (or "Sam asks to join"): message text,
/// photos and documents never go through Google. A phone with the app open
/// gets nothing (it already has the live updates). Tapping the alert opens
/// that group's chat.
class NomadPush {
  NomadPush._(this.sync, this.accounts);

  final NomadSync sync;
  final LocalAccounts accounts;

  String? _pushToken;
  ({String userId, String authToken})? _registered;

  static Future<NomadPush?> start(NomadSync sync, LocalAccounts accounts, {required Future<bool> firebaseReady}) async {
    if (!await firebaseReady) return null;
    final push = NomadPush._(sync, accounts);
    try {
      final messaging = FirebaseMessaging.instance;
      // Open from a tapped alert: the app was closed, or in the background.
      final initial = await messaging.getInitialMessage();
      if (initial != null) push._opened(initial);
      FirebaseMessaging.onMessageOpenedApp.listen(push._opened);
      // With the app open, an alert only means "sync now" (live usually beat it).
      FirebaseMessaging.onMessage.listen((_) => unawaited(sync.engine.syncNow()));
      // The server sends to FCM registration tokens (HTTP v1 `token`), so the
      // token API stays, though newer versions suggest installation IDs.
      // ignore: deprecated_member_use
      messaging.onTokenRefresh.listen((token) {
        push._pushToken = token;
        push._registered = null;
        unawaited(push._follow());
      });
      Listenable.merge([accounts.session, accounts]).addListener(() => unawaited(push._follow()));
      await push._follow();
    } catch (e) {
      debugPrint('NOMAD push: off ($e)');
    }
    return push;
  }

  void _opened(RemoteMessage message) {
    final groupId = message.data['groupId'];
    if (message.data['type'] != 'group' || groupId is! String || groupId.isEmpty) return;
    GroupLinks.openChat.value = groupId;
    AppLinks.tab.value = 'groups';
  }

  /// Registers this phone for the online account signed in, or unregisters it.
  Future<void> _follow() async {
    final session = accounts.session.value;
    final userId = session == null || session.offline ? null : session.userId;
    final authToken = userId == null ? null : accounts.tokenFor(userId);
    final registered = _registered;
    if (registered != null && registered.userId == userId) return;
    try {
      if (registered != null && _pushToken != null) {
        _registered = null;
        await sync.client.unregisterDevice(registered.authToken, _pushToken!);
      }
      if (userId == null || authToken == null) return;
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission();
      // ignore: deprecated_member_use
      final token = _pushToken ??= await messaging.getToken();
      if (token == null) return;
      await sync.client.registerDevice(authToken, token);
      _registered = (userId: userId, authToken: authToken);
      debugPrint('NOMAD push: this phone gets chat alerts');
    } catch (e) {
      // Offline or the server asleep: tried again at the next session change or app start.
      debugPrint('NOMAD push: not registered ($e)');
    }
  }
}
