import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Small synchronous key–value store. Everything is loaded into memory when it
/// opens, so reads are plain map lookups (the emergency screen and the first
/// frame never wait on disk). Writes update memory first, then persist.
abstract interface class KeyValueStore {
  String? read(String key);

  /// `null` deletes the key.
  Future<void> write(String key, String? value);

  Map<String, String> get all;
}

/// For tests and platforms without SQLite.
class MemoryKeyValueStore implements KeyValueStore {
  MemoryKeyValueStore([Map<String, String>? initial]) : _data = {...?initial};

  final Map<String, String> _data;

  @override
  String? read(String key) => _data[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      _data.remove(key);
    } else {
      _data[key] = value;
    }
  }

  @override
  Map<String, String> get all => Map.unmodifiable(_data);
}

/// The one local SQLite database (handoff §9). Shared tables are owned by
/// nomad_core and prefixed `core_`; each module owns tables prefixed with its
/// id (`bookings_…`, `care_…`) and creates them itself through [raw].
///
/// Open once in main() before runApp: `final db = await NomadDatabase.open();`
class NomadDatabase {
  NomadDatabase._(this.raw, this.keyValue);

  static NomadDatabase? _instance;

  /// Available after [open] completes.
  static NomadDatabase get instance {
    final i = _instance;
    if (i == null) throw StateError('NomadDatabase.open() has not completed');
    return i;
  }

  final Database raw;

  /// `core_kv`: settings, session, Kit refs.
  final KeyValueStore keyValue;

  static Future<NomadDatabase> open({String name = 'nomad.db'}) async {
    if (_instance case final i?) return i;
    final path = p.join(await getDatabasesPath(), name);
    final db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('CREATE TABLE core_kv (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
      },
    );
    final rows = await db.query('core_kv');
    final kv = _SqliteKeyValueStore(db, {for (final r in rows) r['key']! as String: r['value']! as String});
    return _instance = NomadDatabase._(db, kv);
  }
}

class _SqliteKeyValueStore implements KeyValueStore {
  _SqliteKeyValueStore(this._db, this._data);

  final Database _db;
  final Map<String, String> _data;

  @override
  String? read(String key) => _data[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      _data.remove(key);
      await _db.delete('core_kv', where: 'key = ?', whereArgs: [key]);
    } else {
      _data[key] = value;
      await _db.insert('core_kv', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  @override
  Map<String, String> get all => Map.unmodifiable(_data);
}

/// Fire-and-forget persistence with errors logged, never thrown into the UI.
void persist(Future<void> write) {
  unawaited(write.catchError((Object e) => debugPrint('NOMAD storage write failed: $e')));
}
