import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// One table that syncs. [ownedBy] selects the rows that belong to a person
/// (with `?` for their id), uploaded once when their account first syncs:
/// rows made before sync existed, or while the phone never synced.
@immutable
class SyncTable {
  const SyncTable(this.name, {required this.ownedBy});
  final String name;
  final String ownedBy;
}

/// A local change sent to the server.
@immutable
class SyncChange {
  const SyncChange({required this.table, required this.id, required this.op, this.row});
  final String table;
  final String id;

  /// `upsert` or `delete`.
  final String op;
  final Map<String, Object?>? row;

  Map<String, Object?> toJson() => {'table': table, 'id': id, 'op': op, if (row != null) 'row': row};
}

/// The server's answer to one change. A refused change ([ok] false) comes
/// with the server's copy ([current], null when it has none) to put back.
@immutable
class SyncPushResult {
  const SyncPushResult({
    required this.table,
    required this.id,
    required this.ok,
    this.message,
    this.current,
    this.code,
  });
  final String table;
  final String id;
  final bool ok;
  final String? message;
  final SyncRow? current;

  /// Why it was refused, as the server names it ("forbidden", "unknown_table").
  final String? code;

  /// The server is older than this app and doesn't sync this table yet. The
  /// row stays on the phone and is offered again at the next sync: nothing is
  /// "put back", since the server has no opinion about it.
  bool get notYet => !ok && code == 'unknown_table';
}

/// A row from the server; [deleted] rows are removed on the phone.
@immutable
class SyncRow {
  const SyncRow({required this.table, required this.id, required this.row, required this.deleted});
  final String table;
  final String id;
  final Map<String, Object?>? row;
  final bool deleted;
}

@immutable
class SyncPull {
  const SyncPull({required this.seq, required this.more, required this.groups, required this.rows});
  final int seq;
  final bool more;

  /// The groups this person is an active member of, in full.
  final List<String> groups;
  final List<SyncRow> rows;
}

/// The server can't be reached right now: changes wait in the outbox.
class SyncUnavailable implements Exception {
  const SyncUnavailable([this.message = 'The sync server can’t be reached.']);
  final String message;
  @override
  String toString() => message;
}

/// The server no longer accepts the sign-in: sign in again to sync.
class SyncSignInNeeded implements Exception {
  const SyncSignInNeeded();
  @override
  String toString() => 'Sign in again to sync.';
}

/// How the engine reaches the server (HTTP in the app, a fake in tests).
abstract interface class SyncTransport {
  Future<SyncPull> pull({required int since, required List<String> known});
  Future<List<SyncPushResult>> push(List<SyncChange> changes);
}

/// Keeps the phone's SQLite tables and the server in step, offline first.
///
/// Triggers record every local insert, update and delete in an outbox, tagged
/// with the signed-in account; nothing in the modules has to change. A sync
/// pushes the outbox, then pulls what changed on the server and writes it
/// with the triggers paused (so it isn't sent back). Without a connection,
/// changes wait. Only text tables are listed here; files never sync.
class SyncEngine extends ChangeNotifier {
  SyncEngine(
    this._db, {
    required this.tables,
    this.onApplied,
    this.onGroupsLeft,
    this.interval = const Duration(seconds: 20),
    DateTime Function() clock = DateTime.now,
  }) : _clock = clock;

  final Database _db;
  final List<SyncTable> tables;

  /// After pulled rows were written: the tables that changed, so screens reload.
  final void Function(Set<String> tables)? onApplied;

  /// Groups this person is no longer in: their content is removed from the phone.
  final Future<void> Function(DatabaseExecutor db, List<String> groupIds)? onGroupsLeft;

  final Duration interval;
  final DateTime Function() _clock;

  static const _pageLimit = 20;
  static const _batch = 200;

  String? _user;
  SyncTransport? _transport;
  Timer? _timer;
  Future<void>? _running;
  bool _again = false;
  final Map<String, Set<String>> _columns = {};

  DateTime? lastSyncedAt;
  String? lastError;
  int pending = 0;

  bool get active => _user != null && _transport != null;

  static Future<void> createTables(DatabaseExecutor db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_outbox (
      seq INTEGER PRIMARY KEY AUTOINCREMENT, table_name TEXT NOT NULL, row_id TEXT NOT NULL,
      op TEXT NOT NULL, user_id TEXT NOT NULL, at INTEGER NOT NULL)''');
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_flags (
      id INTEGER PRIMARY KEY CHECK (id = 1), applying INTEGER NOT NULL DEFAULT 0, user_id TEXT)''');
    await db.execute('INSERT OR IGNORE INTO sync_flags (id, applying, user_id) VALUES (1, 0, NULL)');
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_state (
      user_id TEXT PRIMARY KEY, cursor INTEGER NOT NULL, known TEXT NOT NULL)''');
  }

  /// Triggers for every listed table that exists (modules create their own
  /// tables; a missing one is tried again at the next sync).
  Future<void> _ensureTriggers() async {
    await createTables(_db);
    final existing = {
      for (final r in await _db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'")) r['name']! as String,
    };
    const when =
        'WHEN (SELECT applying FROM sync_flags WHERE id = 1) = 0 AND (SELECT user_id FROM sync_flags WHERE id = 1) IS NOT NULL';
    const user = '(SELECT user_id FROM sync_flags WHERE id = 1)';
    const now = "CAST(strftime('%s', 'now') AS INTEGER)";
    for (final t in tables) {
      if (!existing.contains(t.name)) continue;
      final n = t.name;
      await _db.execute(
        'CREATE TRIGGER IF NOT EXISTS sync_${n}_insert AFTER INSERT ON $n $when BEGIN '
        "INSERT INTO sync_outbox (table_name, row_id, op, user_id, at) VALUES ('$n', NEW.id, 'upsert', $user, $now); END",
      );
      await _db.execute(
        'CREATE TRIGGER IF NOT EXISTS sync_${n}_update AFTER UPDATE ON $n $when BEGIN '
        "INSERT INTO sync_outbox (table_name, row_id, op, user_id, at) VALUES ('$n', NEW.id, 'upsert', $user, $now); END",
      );
      await _db.execute(
        'CREATE TRIGGER IF NOT EXISTS sync_${n}_delete AFTER DELETE ON $n $when BEGIN '
        "INSERT INTO sync_outbox (table_name, row_id, op, user_id, at) VALUES ('$n', OLD.id, 'delete', $user, $now); END",
      );
    }
  }

  Future<void> _setFlags({int? applying, String? user, bool clearUser = false}) async {
    await _db.update('sync_flags', {
      'applying': ?applying,
      if (user != null || clearUser) 'user_id': user,
    }, where: 'id = 1');
  }

  /// Starts syncing for this account: changes made from now on are recorded
  /// for it, a sync runs now and then every [interval].
  Future<void> signedIn(String userId, SyncTransport transport) async {
    await createTables(_db);
    _user = userId;
    _transport = transport;
    lastError = null;
    await _setFlags(user: userId, applying: 0);
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => unawaited(syncNow()));
    unawaited(syncNow());
  }

  /// Stops syncing (signed out, or offline mode). Waiting changes stay in the
  /// outbox for that account and go up at its next sign-in.
  Future<void> signedOut() async {
    _timer?.cancel();
    _timer = null;
    _user = null;
    _transport = null;
    await createTables(_db);
    await _setFlags(clearUser: true, applying: 0);
    notifyListeners();
  }

  Timer? _soon;

  /// After a local change: syncs in a moment if something waits in the
  /// outbox (several quick changes go up together).
  void syncSoon({Duration delay = const Duration(milliseconds: 1500)}) {
    if (!active) return;
    _soon?.cancel();
    _soon = Timer(delay, () async {
      final user = _user;
      if (user == null) return;
      final waiting =
          Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM sync_outbox WHERE user_id = ?', [user])) ?? 0;
      if (waiting > 0) unawaited(syncNow());
    });
  }

  /// Syncs now; a call during a sync runs once more after it.
  Future<void> syncNow() {
    if (!active) return Future.value();
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = () async {
      try {
        do {
          _again = false;
          await _sync();
        } while (_again && active);
      } finally {
        _running = null;
      }
    }();
  }

  Future<void> _sync() async {
    final user = _user;
    final transport = _transport;
    if (user == null || transport == null) return;
    try {
      await _ensureTriggers();
      final state = await _state(user);
      if (state == null) await _uploadExisting(user);
      await _push(user, transport);
      await _pull(user, transport, state);
      lastSyncedAt = _clock();
      lastError = null;
    } on SyncSignInNeeded catch (e) {
      lastError = '$e';
      _timer?.cancel();
    } on SyncUnavailable catch (e) {
      lastError = e.message;
    } catch (e) {
      lastError = 'Sync failed. It will try again.';
      debugPrint('NOMAD sync: $e');
    } finally {
      pending =
          Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM sync_outbox WHERE user_id = ?', [user])) ?? 0;
      notifyListeners();
    }
  }

  Future<({int cursor, List<String> known})?> _state(String user) async {
    final rows = await _db.query('sync_state', where: 'user_id = ?', whereArgs: [user]);
    if (rows.isEmpty) return null;
    final known = (jsonDecode(rows.single['known']! as String) as List).cast<String>();
    return (cursor: rows.single['cursor']! as int, known: known);
  }

  /// First sync of this account on this phone: its existing rows go up once.
  Future<void> _uploadExisting(String user) async {
    final at = _clock().millisecondsSinceEpoch ~/ 1000;
    await _db.transaction((tx) async {
      for (final t in tables) {
        final exists = await tx.rawQuery("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", [t.name]);
        if (exists.isEmpty) continue;
        final count = '?'.allMatches(t.ownedBy).length;
        final ids = await tx.rawQuery('SELECT id FROM ${t.name} WHERE ${t.ownedBy}', List.filled(count, user));
        for (final r in ids) {
          await tx.insert('sync_outbox', {
            'table_name': t.name,
            'row_id': r['id'],
            'op': 'upsert',
            'user_id': user,
            'at': at,
          });
        }
      }
    });
  }

  Future<void> _push(String user, SyncTransport transport) async {
    final later = <String, String>{};
    while (true) {
      final entries = await _db.query(
        'sync_outbox',
        where: 'user_id = ?',
        whereArgs: [user],
        orderBy: 'seq',
        limit: _batch,
      );
      if (entries.isEmpty) break;
      // One change per row, where it first appeared, with its latest state.
      final order = <String>[];
      final last = <String, String>{};
      for (final e in entries) {
        final key = '${e['table_name']}\u0000${e['row_id']}';
        if (!last.containsKey(key)) order.add(key);
        last[key] = e['op']! as String;
      }
      final changes = <SyncChange>[];
      for (final key in order) {
        final [table, id] = key.split('\u0000');
        if (last[key] == 'delete') {
          changes.add(SyncChange(table: table, id: id, op: 'delete'));
        } else {
          final rows = await _db.query(table, where: 'id = ?', whereArgs: [id], limit: 1);
          // Gone since: its delete is further down the outbox.
          changes.add(
            rows.isEmpty
                ? SyncChange(table: table, id: id, op: 'delete')
                : SyncChange(table: table, id: id, op: 'upsert', row: rows.single),
          );
        }
      }
      final results = await transport.push(changes);
      final refused = results.where((r) => !r.ok && !r.notYet).toList();
      if (refused.isNotEmpty)
        await _apply(refused.map((r) => r.current ?? SyncRow(table: r.table, id: r.id, row: null, deleted: true)));
      for (final r in results.where((r) => r.notYet)) {
        final key = '${r.table}\u0000${r.id}';
        later[key] = last[key] ?? 'upsert';
      }
      final maxSeq = entries.last['seq']! as int;
      await _db.delete('sync_outbox', where: 'user_id = ? AND seq <= ?', whereArgs: [user, maxSeq]);
      if (entries.length < _batch) break;
    }
    // Tables the server doesn't sync yet: kept for the next sync (after the
    // loop, so this one ends).
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final MapEntry(:key, value: op) in later.entries) {
      final [table, id] = key.split('\u0000');
      await _db.insert('sync_outbox', {'table_name': table, 'row_id': id, 'op': op, 'user_id': user, 'at': now});
    }
  }

  Future<void> _pull(String user, SyncTransport transport, ({int cursor, List<String> known})? state) async {
    var cursor = state?.cursor ?? 0;
    var known = state?.known ?? const <String>[];
    final changed = <String>{};
    for (var page = 0; page < _pageLimit; page++) {
      final pull = await transport.pull(since: cursor, known: known);
      changed.addAll(await _apply(pull.rows));
      final left = known.where((g) => !pull.groups.contains(g)).toList();
      if (left.isNotEmpty && onGroupsLeft != null) {
        await _paused(() => onGroupsLeft!(_db, left));
        changed.add('groups');
      }
      cursor = pull.seq;
      known = pull.groups;
      await _db.insert('sync_state', {
        'user_id': user,
        'cursor': cursor,
        'known': jsonEncode(known),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (!pull.more) break;
    }
    if (changed.isNotEmpty) onApplied?.call(changed);
  }

  Future<T> _paused<T>(Future<T> Function() work) async {
    await _setFlags(applying: 1);
    try {
      return await work();
    } finally {
      await _setFlags(applying: 0);
    }
  }

  Future<Set<String>> _columnsOf(String table) async =>
      _columns[table] ??= {for (final r in await _db.rawQuery('PRAGMA table_info($table)')) r['name']! as String};

  /// Writes server rows into the phone's tables without recording them.
  Future<Set<String>> _apply(Iterable<SyncRow> rows) async {
    final known = {for (final t in tables) t.name};
    final list = rows.where((r) => known.contains(r.table)).toList();
    if (list.isEmpty) return const {};
    final changed = <String>{};
    for (final r in list) {
      await _columnsOf(r.table);
    }
    await _paused(
      () => _db.transaction((tx) async {
        for (final r in list) {
          final columns = _columns[r.table]!;
          if (columns.isEmpty) continue; // the table isn't on this phone yet
          if (r.deleted || r.row == null) {
            await tx.delete(r.table, where: 'id = ?', whereArgs: [r.id]);
          } else {
            final values = {
              for (final MapEntry(:key, :value) in r.row!.entries)
                if (columns.contains(key)) key: value is bool ? (value ? 1 : 0) : value,
            };
            values['id'] = r.id;
            await tx.insert(r.table, values, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          changed.add(r.table);
        }
      }),
    );
    return changed;
  }

  @override
  void dispose() {
    _soon?.cancel();
    _timer?.cancel();
    super.dispose();
  }
}
