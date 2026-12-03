import 'dart:async';

import 'package:nomad_core/nomad_core.dart' show SyncTable;
import 'package:sqflite/sqflite.dart';

import 'models.dart';

class EventsRepositoryException implements Exception {
  const EventsRepositoryException(this.message);
  final String message;
  @override
  String toString() => message;
}

class EventsRepository {
  EventsRepository(this.db);
  final Database db;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Fires after every event write, so other screens (the Journey line) reload.
  Stream<void> get changes => _changes.stream;

  /// Events changed on the phone by sync: screens reload.
  void refresh() => _changed();

  /// The tables that sync (text only; receipt photos never do).
  static const syncTables = [
    SyncTable('events_records', ownedBy: 'user_id = ?'),
    SyncTable('event_memories', ownedBy: 'user_id = ?'),
  ];
  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void>? _ready;

  /// Creates the tables once; safe to call from several screens at the same time.
  Future<void> init() => _ready ??= _init().then(
    (_) {},
    onError: (Object e, StackTrace s) {
      _ready = null;
      Error.throwWithStackTrace(e, s);
    },
  );
  Future<void> _init() async {
    await db.execute(
      'CREATE TABLE IF NOT EXISTS events_records (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, title TEXT NOT NULL, description TEXT NOT NULL, type TEXT NOT NULL, starts_at INTEGER NOT NULL, ends_at INTEGER NOT NULL, location TEXT NOT NULL, latitude REAL, longitude REAL, category TEXT NOT NULL, status TEXT NOT NULL, trip_plan_id TEXT, estimated_cost REAL NOT NULL, actual_cost REAL, currency TEXT NOT NULL, notes TEXT NOT NULL, time_zone TEXT NOT NULL, provider_id TEXT, source TEXT, website TEXT)',
    );
    for (final column in {'provider_id': 'TEXT', 'source': 'TEXT', 'website': 'TEXT'}.entries) {
      final info = await db.rawQuery('PRAGMA table_info(events_records)');
      if (!info.any((r) => r['name'] == column.key)) {
        await db.execute('ALTER TABLE events_records ADD COLUMN ${column.key} ${column.value}');
      }
    }
    await db.execute('CREATE INDEX IF NOT EXISTS events_user_time ON events_records(user_id, starts_at)');
    await db.execute(
      'CREATE TABLE IF NOT EXISTS event_memories (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, event_id TEXT NOT NULL, experience TEXT NOT NULL, visit_date INTEGER NOT NULL, rating INTEGER, practical_notes TEXT NOT NULL, UNIQUE(user_id, event_id))',
    );
    await db.execute('CREATE INDEX IF NOT EXISTS memories_user_date ON event_memories(user_id, visit_date)');
  }

  Future<void> save(NomadEvent e) async {
    if (e.title.trim().isEmpty) throw const EventsRepositoryException('Title is required.');
    if (!e.validRange) throw const EventsRepositoryException('End time must be after start time.');
    await db.insert('events_records', _values(e), conflictAlgorithm: ConflictAlgorithm.replace);
    _changed();
  }

  Future<bool> saveDiscovered({
    required String providerId,
    required String userId,
    required String title,
    required String category,
    required double latitude,
    required double longitude,
    String? source,
    String? website,
    required DateTime startsAt,
    required DateTime endsAt,
    String notes = '',
  }) async {
    final existing = await db.query(
      'events_records',
      columns: ['id'],
      where: 'user_id = ? AND provider_id = ?',
      whereArgs: [userId, providerId],
      limit: 1,
    );
    if (existing.isNotEmpty) return false;
    await save(
      NomadEvent(
        id: 'provider-$providerId',
        userId: userId,
        title: title,
        category: category,
        type: NomadEventType.touristActivity,
        startsAt: startsAt,
        endsAt: endsAt,
        latitude: latitude,
        longitude: longitude,
        providerId: providerId,
        source: source,
        website: website,
        notes: notes,
      ),
    );
    return true;
  }

  Future<void> delete(String id, String userId) async {
    await db.delete('events_records', where: 'id = ? AND user_id = ?', whereArgs: [id, userId]);
    _changed();
  }

  Future<List<NomadEvent>> list(String userId, {DateTime? day}) async {
    final rows = await db.query(
      'events_records',
      where: day == null ? 'user_id = ?' : 'user_id = ? AND starts_at < ? AND ends_at > ?',
      whereArgs: day == null ? [userId] : [userId, _ms(day.add(const Duration(days: 1))), _ms(day)],
      orderBy: 'starts_at ASC',
    );
    return rows.map(_from).toList();
  }

  Future<void> eraseUserData(String userId) async {
    await db.delete('event_memories', where: 'user_id = ?', whereArgs: [userId]);
    await db.delete('events_records', where: 'user_id = ?', whereArgs: [userId]);
    _changed();
  }

  Future<ActivityMemory?> memoryForEvent(String userId, String eventId) async {
    final rows = await db.query(
      'event_memories',
      where: 'user_id = ? AND event_id = ?',
      whereArgs: [userId, eventId],
      limit: 1,
    );
    return rows.isEmpty ? null : _memoryFrom(rows.single);
  }

  Future<List<ActivityMemory>> memories(String userId) async {
    final rows = await db.query(
      'event_memories',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'visit_date DESC',
    );
    return rows.map(_memoryFrom).toList();
  }

  Future<void> saveMemory(ActivityMemory memory) async {
    final event = await db.query(
      'events_records',
      columns: ['id'],
      where: 'id = ? AND user_id = ?',
      whereArgs: [memory.eventId, memory.userId],
      limit: 1,
    );
    if (event.isEmpty) throw const EventsRepositoryException('Activity does not belong to this account.');
    if (memory.experience.trim().isEmpty && memory.practicalNotes.trim().isEmpty) {
      throw const EventsRepositoryException('Add a memory or practical note.');
    }
    if (memory.rating != null && (memory.rating! < 1 || memory.rating! > 5)) {
      throw const EventsRepositoryException('Rating must be between 1 and 5.');
    }
    await db.insert('event_memories', {
      'id': memory.id,
      'user_id': memory.userId,
      'event_id': memory.eventId,
      'experience': memory.experience.trim(),
      'visit_date': _ms(memory.visitDate),
      'rating': memory.rating,
      'practical_notes': memory.practicalNotes.trim(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteMemory(String id, String userId) =>
      db.delete('event_memories', where: 'id = ? AND user_id = ?', whereArgs: [id, userId]);
  Map<String, Object?> _values(NomadEvent e) => {
    'id': e.id,
    'user_id': e.userId,
    'title': e.title.trim(),
    'description': e.description,
    'type': e.type.name,
    'starts_at': _ms(e.startsAt),
    'ends_at': _ms(e.endsAt),
    'location': e.location,
    'latitude': e.latitude,
    'longitude': e.longitude,
    'category': e.category,
    'status': e.status.name,
    'trip_plan_id': e.tripPlanId,
    'estimated_cost': e.estimatedCost,
    'actual_cost': e.actualCost,
    'currency': e.currency,
    'notes': e.notes,
    'time_zone': e.timeZone,
    'provider_id': e.providerId,
    'source': e.source,
    'website': e.website,
  };
  NomadEvent _from(Map<String, Object?> r) => NomadEvent(
    id: r['id']! as String,
    userId: r['user_id']! as String,
    title: r['title']! as String,
    description: r['description']! as String,
    // A type this version no longer has (medicines and medical appointments moved
    // to Care): shown as a plain activity, never a crash.
    type: NomadEventType.values.where((t) => t.name == r['type']).firstOrNull ?? NomadEventType.touristActivity,
    startsAt: DateTime.fromMillisecondsSinceEpoch(r['starts_at']! as int),
    endsAt: DateTime.fromMillisecondsSinceEpoch(r['ends_at']! as int),
    location: r['location']! as String,
    latitude: (r['latitude'] as num?)?.toDouble(),
    longitude: (r['longitude'] as num?)?.toDouble(),
    category: r['category']! as String,
    status: NomadEventStatus.values.byName(r['status']! as String),
    tripPlanId: r['trip_plan_id'] as String?,
    estimatedCost: (r['estimated_cost']! as num).toDouble(),
    actualCost: (r['actual_cost'] as num?)?.toDouble(),
    currency: r['currency']! as String,
    notes: r['notes']! as String,
    timeZone: r['time_zone']! as String,
    providerId: r['provider_id'] as String?,
    source: r['source'] as String?,
    website: r['website'] as String?,
  );
  ActivityMemory _memoryFrom(Map<String, Object?> r) => ActivityMemory(
    id: r['id']! as String,
    userId: r['user_id']! as String,
    eventId: r['event_id']! as String,
    experience: r['experience']! as String,
    visitDate: DateTime.fromMillisecondsSinceEpoch(r['visit_date']! as int),
    rating: r['rating'] as int?,
    practicalNotes: r['practical_notes']! as String,
  );
  int _ms(DateTime d) => d.millisecondsSinceEpoch;
}
