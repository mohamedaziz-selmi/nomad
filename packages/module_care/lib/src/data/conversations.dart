import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// One line of a conversation with Iroh.
@immutable
class SavedLine {
  const SavedLine({required this.fromIroh, required this.text, required this.at});

  final bool fromIroh;
  final String text;
  final DateTime at;
}

/// A conversation with Iroh, kept on this phone: what was said, a short
/// digest (built on the phone from what the person said and what he did, no
/// model call), and whether it touched medical details (then reopening it,
/// or Iroh recalling it, asks for the fingerprint).
@immutable
class SavedConversation {
  const SavedConversation({
    required this.id,
    required this.userId,
    required this.startedAt,
    required this.updatedAt,
    required this.title,
    required this.lines,
    this.digest,
    this.medical = false,
  });

  final String id;
  final String userId;
  final DateTime startedAt, updatedAt;

  /// The person's first words, shortened.
  final String title;
  final String? digest;
  final bool medical;
  final List<SavedLine> lines;

  SavedConversation copyWith({DateTime? updatedAt, String? digest, bool? medical, List<SavedLine>? lines}) =>
      SavedConversation(
        id: id,
        userId: userId,
        startedAt: startedAt,
        updatedAt: updatedAt ?? this.updatedAt,
        title: title,
        lines: lines ?? this.lines,
        digest: digest ?? this.digest,
        medical: medical ?? this.medical,
      );
}

/// Iroh's memory of past conversations, per person. Held in memory as well
/// (a few hundred lines a month): searching never waits on disk, and the
/// text can be stored encrypted.
class ConversationStore extends ChangeNotifier {
  ConversationStore(this._db, {String Function(String)? seal, String Function(String)? open})
    : _seal = seal ?? _same,
      _open = open ?? _same;

  static String _same(String s) => s;

  static const conversationsTable = 'iroh_conversations';
  static const linesTable = 'iroh_lines';

  final Database? _db;

  /// Encrypt / decrypt the stored text (step in from CareStore's key).
  final String Function(String) _seal, _open;
  final Map<String, SavedConversation> _all = {};

  static Future<void> createTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $conversationsTable (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        started_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        title TEXT NOT NULL,
        digest TEXT,
        medical INTEGER NOT NULL DEFAULT 0 CHECK (medical IN (0, 1))
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $linesTable (
        conversation_id TEXT NOT NULL REFERENCES $conversationsTable(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        from_iroh INTEGER NOT NULL CHECK (from_iroh IN (0, 1)),
        text TEXT NOT NULL,
        at INTEGER NOT NULL,
        PRIMARY KEY (conversation_id, position)
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS ${conversationsTable}_user ON $conversationsTable(user_id)');
  }

  Future<void> load() async {
    final db = _db;
    if (db == null) return;
    DateTime at(Object? v) => DateTime.fromMillisecondsSinceEpoch(v! as int);
    final lines = <String, List<SavedLine>>{};
    for (final r in await db.query(linesTable, orderBy: 'conversation_id, position')) {
      (lines[r['conversation_id']! as String] ??= []).add(
        SavedLine(fromIroh: r['from_iroh'] == 1, text: _open(r['text']! as String), at: at(r['at'])),
      );
    }
    for (final r in await db.query(conversationsTable)) {
      final id = r['id']! as String;
      _all[id] = SavedConversation(
        id: id,
        userId: r['user_id']! as String,
        startedAt: at(r['started_at']),
        updatedAt: at(r['updated_at']),
        title: _open(r['title']! as String),
        digest: switch (r['digest']) {
          final String d => _open(d),
          _ => null,
        },
        medical: r['medical'] == 1,
        lines: List.unmodifiable(lines[id] ?? const <SavedLine>[]),
      );
    }
  }

  /// The person's conversations, the latest first.
  List<SavedConversation> forUser(String userId) =>
      _all.values.where((c) => c.userId == userId).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  SavedConversation? byId(String id) => _all[id];

  /// Adds a line; the conversation is kept from the person's first words.
  Future<void> addLine(String id, String userId, {required bool fromIroh, required String text, DateTime? at}) async {
    final t = at ?? DateTime.now();
    final old = _all[id];
    if (old == null && fromIroh) return;
    final line = SavedLine(fromIroh: fromIroh, text: text, at: t);
    final c =
        old?.copyWith(updatedAt: t, lines: List.unmodifiable([...old.lines, line])) ??
        SavedConversation(
          id: id,
          userId: userId,
          startedAt: t,
          updatedAt: t,
          title: text.length <= 60 ? text : '${text.substring(0, 57).trimRight()}…',
          lines: List.unmodifiable([line]),
        );
    await _db?.transaction((tx) async {
      await tx.insert(conversationsTable, _row(c), conflictAlgorithm: ConflictAlgorithm.replace);
      await tx.insert(linesTable, {
        'conversation_id': id,
        'position': c.lines.length - 1,
        'from_iroh': fromIroh ? 1 : 0,
        'text': _seal(text),
        'at': t.millisecondsSinceEpoch,
      });
    });
    _all[id] = c;
    notifyListeners();
  }

  /// At the end of a conversation: its digest, and whether it was medical.
  Future<void> finish(String id, {String? digest, bool medical = false}) async {
    final c = _all[id];
    if (c == null) return;
    final done = c.copyWith(digest: digest, medical: c.medical || medical);
    await _db?.update(conversationsTable, _row(done), where: 'id = ?', whereArgs: [id]);
    _all[id] = done;
    notifyListeners();
  }

  /// Marks a conversation medical as soon as it touches medical details.
  Future<void> markMedical(String id) async {
    final c = _all[id];
    if (c == null || c.medical) return;
    await finish(id, medical: true);
  }

  Map<String, Object?> _row(SavedConversation c) => {
    'id': c.id,
    'user_id': c.userId,
    'started_at': c.startedAt.millisecondsSinceEpoch,
    'updated_at': c.updatedAt.millisecondsSinceEpoch,
    'title': _seal(c.title),
    'digest': c.digest == null ? null : _seal(c.digest!),
    'medical': c.medical ? 1 : 0,
  };

  /// Past lines that share words with [query], the latest first: for Iroh to
  /// recall "what I told you about my ankle".
  List<({SavedConversation conversation, SavedLine line})> search(
    String userId,
    String query, {
    String? except,
    bool medical = true,
    int limit = 6,
  }) {
    final words = query
        .toLowerCase()
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.length > 2 && !_common.contains(w))
        .toSet();
    if (words.isEmpty) return const [];
    final hits = <({SavedConversation conversation, SavedLine line, int score})>[];
    for (final c in forUser(userId)) {
      if (c.id == except || (c.medical && !medical)) continue;
      for (final l in c.lines) {
        final text = l.text.toLowerCase();
        final score = words.where(text.contains).length;
        if (score > 0) hits.add((conversation: c, line: l, score: score));
      }
    }
    hits.sort((a, b) => b.score != a.score ? b.score.compareTo(a.score) : b.line.at.compareTo(a.line.at));
    return [for (final h in hits.take(limit)) (conversation: h.conversation, line: h.line)];
  }

  static const _common = {
    'the',
    'and',
    'you',
    'what',
    'about',
    'did',
    'told',
    'tell',
    'that',
    'this',
    'with',
    'for',
    'was',
    'have',
    'my',
    'me',
  };

  /// Rewrites every conversation with the current [_seal] (the first time a
  /// key exists: earlier conversations were stored as they were).
  Future<void> sealAll(DatabaseExecutor tx) async {
    for (final c in _all.values) {
      await tx.insert(conversationsTable, _row(c), conflictAlgorithm: ConflictAlgorithm.replace);
      await tx.delete(linesTable, where: 'conversation_id = ?', whereArgs: [c.id]);
      for (final (n, l) in c.lines.indexed) {
        await tx.insert(linesTable, {
          'conversation_id': c.id,
          'position': n,
          'from_iroh': l.fromIroh ? 1 : 0,
          'text': _seal(l.text),
          'at': l.at.millisecondsSinceEpoch,
        });
      }
    }
  }

  Future<void> delete(String id) async {
    await _db?.transaction((tx) async {
      await tx.delete(linesTable, where: 'conversation_id = ?', whereArgs: [id]);
      await tx.delete(conversationsTable, where: 'id = ?', whereArgs: [id]);
    });
    _all.remove(id);
    notifyListeners();
  }

  Future<void> deleteAll(String userId) async {
    for (final c in forUser(userId)) {
      await delete(c.id);
    }
  }
}
