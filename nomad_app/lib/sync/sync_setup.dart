import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:module_events/module_events.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:module_groups/module_groups.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';

import 'live_channel.dart';
import 'nomad_sync_client.dart';

/// Groups and events kept in step with the NOMAD sync server for whoever is
/// signed in online. Offline mode and phone-only accounts don't sync.
class NomadSync {
  NomadSync._(this.client, this.engine, this.live);

  final NomadSyncClient client;
  final SyncEngine engine;

  /// Instant notes from the server: a change for this person syncs at once.
  final LiveChannel live;

  /// Starts following the signed-in account. Returns null without a server.
  static NomadSync? start({
    required NomadSyncClient? client,
    required NomadDatabase db,
    required LocalAccounts accounts,
    required GroupsRepository groups,
    required EventsRepository events,
    SqliteFeedbackRepository? feedback,
  }) {
    if (client == null) return null;
    final engine = SyncEngine(
      db.raw,
      tables: [
        ...GroupsRepository.syncTables,
        ...EventsRepository.syncTables,
        // Reviews and complaints: hosted once the server knows these tables.
        if (feedback != null) ...SqliteFeedbackRepository.syncTables,
      ],
      onApplied: (tables) {
        if (tables.any((t) => t.startsWith('groups'))) groups.refresh();
        if (tables.any((t) => t.startsWith('event'))) events.refresh();
        if (tables.any((t) => t.startsWith('feedback'))) feedback?.refresh();
      },
      onGroupsLeft: GroupsRepository.purgeGroups,
    );
    final live = LiveChannel(client.base, onChanged: () => unawaited(engine.syncNow()));
    final sync = NomadSync._(client, engine, live);
    groups.isOnline = () => engine.active;
    groups.isLive = () => live.connected.value;
    groups.syncNow = engine.syncNow;
    // A local change (message, vote, new group, shared position…) goes up in a moment.
    groups.addListener(engine.syncSoon);
    feedback?.addListener(engine.syncSoon);
    events.changes.listen((_) => engine.syncSoon());
    // An invitation made on another phone: the server checks the code, then the
    // group's rows come down with a sync.
    groups.remoteJoin = (code, displayName) async {
      final userId = accounts.session.value?.userId;
      final token = userId == null ? null : accounts.tokenFor(userId);
      if (token == null) throw const GroupsRepositoryException('Sign in online to join with this code.');
      try {
        final groupId = await client.joinGroup(token, code: code, displayName: displayName);
        await engine.syncNow();
        return groupId;
      } on RemoteAuthException catch (e) {
        throw GroupsRepositoryException(e.message.isEmpty ? 'This invitation is not valid.' : e.message);
      } on RemoteUnavailable {
        throw const GroupsRepositoryException('Joining with a code needs a connection.');
      }
    };
    String? following;
    void follow() {
      final session = accounts.session.value;
      final userId = session == null || session.offline ? null : session.userId;
      final token = userId == null ? null : accounts.tokenFor(userId);
      final next = token == null ? null : userId;
      if (next == following) return;
      following = next;
      if (next == null) {
        live.stop();
        unawaited(engine.signedOut());
      } else {
        unawaited(engine.signedIn(next, client.transport(() => accounts.tokenFor(next))));
        live.start(() => accounts.tokenFor(next));
      }
    }

    // The token arrives with sign-in, or a moment later when a phone account first goes online.
    Listenable.merge([accounts.session, accounts]).addListener(follow);
    follow();
    debugPrint('NOMAD sync: ${engine.active ? 'on' : 'waiting for an online sign-in'} (${client.base})');
    return sync;
  }
}
