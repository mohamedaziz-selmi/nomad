import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A server in memory: keeps rows by table:id, refuses titles starting with "no".
class _FakeServer implements SyncTransport {
  final rows = <String, SyncRow>{};
  final pushed = <SyncChange>[];
  var seq = 0;
  final seqOf = <String, int>{};
  bool down = false;
  List<String> groups = [];

  @override
  Future<List<SyncPushResult>> push(List<SyncChange> changes) async {
    if (down) throw const SyncUnavailable();
    pushed.addAll(changes);
    return [
      for (final c in changes)
        if (unknown.contains(c.table))
          SyncPushResult(table: c.table, id: c.id, ok: false, code: 'unknown_table')
        else if (c.row?['title'].toString().startsWith('no') ?? false)
          SyncPushResult(table: c.table, id: c.id, ok: false, current: rows['${c.table}:${c.id}'])
        else ...[
          SyncPushResult(table: c.table, id: c.id, ok: true),
        ],
    ]..forEach((r) {
      final c = changes.firstWhere((c) => c.id == r.id);
      if (r.ok) put(SyncRow(table: c.table, id: c.id, row: c.row, deleted: c.op == 'delete'));
    });
  }

  /// Tables this (older) server doesn't sync yet.
  final unknown = <String>{};

  void put(SyncRow row) {
    rows['${row.table}:${row.id}'] = row;
    seqOf['${row.table}:${row.id}'] = ++seq;
  }

  @override
  Future<SyncPull> pull({required int since, required List<String> known}) async {
    if (down) throw const SyncUnavailable();
    final fresh = rows.entries.where((e) => seqOf[e.key]! > since).map((e) => e.value).toList();
    return SyncPull(seq: seq, more: false, groups: groups, rows: fresh);
  }
}

void main() {
  sqfliteFfiInit();
  late Database db;
  late SyncEngine engine;
  late _FakeServer server;
  final applied = <String>{};
  final left = <String>[];

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('CREATE TABLE things (id TEXT PRIMARY KEY, owner TEXT NOT NULL, title TEXT NOT NULL)');
    await db.execute('CREATE TABLE notes (id TEXT PRIMARY KEY, owner TEXT NOT NULL, body TEXT NOT NULL)');
    applied.clear();
    left.clear();
    server = _FakeServer();
    engine = SyncEngine(
      db,
      tables: const [
        SyncTable('things', ownedBy: 'owner = ?'),
        SyncTable('notes', ownedBy: 'owner = ?'),
      ],
      onApplied: applied.addAll,
      onGroupsLeft: (tx, groups) async => left.addAll(groups),
      interval: const Duration(hours: 1),
    );
  });
  tearDown(() async {
    await engine.signedOut();
    await db.close();
  });

  Future<int> outbox() async => (await db.rawQuery('SELECT COUNT(*) AS n FROM sync_outbox')).single['n']! as int;

  test('rows made before the first sync go up once; later changes are recorded and pushed in order', () async {
    await db.insert('things', {'id': 't0', 'owner': 'amira', 'title': 'Made offline'});
    await db.insert('things', {'id': 'x0', 'owner': 'someone else', 'title': 'Not hers'});
    await engine.signedIn('amira', server);
    await engine.syncNow();
    expect(server.pushed.map((c) => c.id), ['t0'], reason: 'only her own rows');

    await db.insert('things', {'id': 't1', 'owner': 'amira', 'title': 'First'});
    await db.update('things', {'title': 'First, edited'}, where: 'id = ?', whereArgs: ['t1']);
    await db.insert('notes', {'id': 'n1', 'owner': 'amira', 'body': 'Hello'});
    await db.delete('things', where: 'id = ?', whereArgs: ['t0']);
    expect(await outbox(), 4);
    await engine.syncNow();
    final last = server.pushed.skip(1).toList();
    expect(last.map((c) => '${c.op}:${c.id}'), ['upsert:t1', 'upsert:n1', 'delete:t0'], reason: 'one change per row');
    expect(last.first.row!['title'], 'First, edited', reason: 'the latest state is sent');
    expect(await outbox(), 0);
    expect(engine.pending, 0);
  });

  test('pulled rows are written without being sent back, and deletions remove rows', () async {
    await engine.signedIn('amira', server);
    await engine.syncNow();
    server.put(
      const SyncRow(
        table: 'things',
        id: 's1',
        row: {'id': 's1', 'owner': 'sam', 'title': 'From Sam', 'extra': 'ignored'},
        deleted: false,
      ),
    );
    server.put(const SyncRow(table: 'unknown_table', id: 'u1', row: {'id': 'u1'}, deleted: false));
    await engine.syncNow();
    expect((await db.query('things', where: 'id = ?', whereArgs: ['s1'])).single['title'], 'From Sam');
    expect(await outbox(), 0, reason: 'not recorded as a local change');
    expect(applied, contains('things'));

    server.put(const SyncRow(table: 'things', id: 's1', row: null, deleted: true));
    await engine.syncNow();
    expect(await db.query('things', where: 'id = ?', whereArgs: ['s1']), isEmpty);
  });

  test('a refused change is replaced by the server copy', () async {
    await engine.signedIn('amira', server);
    server.put(
      const SyncRow(
        table: 'things',
        id: 't9',
        row: {'id': 't9', 'owner': 'amira', 'title': 'Real title'},
        deleted: false,
      ),
    );
    await engine.syncNow();
    await db.update('things', {'title': 'no: not allowed'}, where: 'id = ?', whereArgs: ['t9']);
    await db.insert('things', {'id': 'new', 'owner': 'amira', 'title': 'no: refused new row'});
    await engine.syncNow();
    expect((await db.query('things', where: 'id = ?', whereArgs: ['t9'])).single['title'], 'Real title');
    expect(
      await db.query('things', where: 'id = ?', whereArgs: ['new']),
      isEmpty,
      reason: 'unknown to the server: removed',
    );
    expect(await outbox(), 0);
  });

  test('a table the server does not know yet: the row stays on the phone and goes up once it does', () async {
    server.unknown.add('notes');
    await engine.signedIn('amira', server);
    await engine.syncNow();
    await db.insert('notes', {'id': 'n1', 'owner': 'amira', 'body': 'A review'});
    await db.insert('things', {'id': 't1', 'owner': 'amira', 'title': 'Known'});
    await engine.syncNow();
    expect((await db.query('notes')).single['body'], 'A review', reason: 'not deleted: the server has no opinion');
    expect(server.rows.containsKey('things:t1'), isTrue, reason: 'the other tables sync as usual');
    expect(server.rows.containsKey('notes:n1'), isFalse);
    expect(await outbox(), 1, reason: 'kept for the next sync');

    // The server is updated.
    server.unknown.clear();
    await engine.syncNow();
    expect(server.rows['notes:n1']!.row!['body'], 'A review');
    expect(await outbox(), 0);
  });

  test('offline: changes wait; signed out: nothing is recorded', () async {
    await engine.signedIn('amira', server);
    await engine.syncNow();
    server.down = true;
    await db.insert('things', {'id': 'w1', 'owner': 'amira', 'title': 'Waiting'});
    await engine.syncNow();
    expect(engine.lastError, isNotNull);
    expect(await outbox(), 1);
    server.down = false;
    await engine.syncNow();
    expect(server.rows.containsKey('things:w1'), isTrue);
    expect(engine.lastError, isNull);

    await engine.signedOut();
    await db.insert('things', {'id': 'o1', 'owner': 'amira', 'title': 'Signed out'});
    expect(await outbox(), 0);
  });

  test('groups no longer listed by the server are handed to onGroupsLeft', () async {
    server.groups = ['g1', 'g2'];
    await engine.signedIn('amira', server);
    await engine.syncNow();
    server.groups = ['g2'];
    server.put(
      const SyncRow(table: 'things', id: 'tick', row: {'id': 'tick', 'owner': 'x', 'title': 't'}, deleted: false),
    );
    await engine.syncNow();
    expect(left, ['g1']);
  });
}
