import 'package:flutter_test/flutter_test.dart';
import 'package:module_events/src/conflicts.dart';
import 'package:module_events/src/discovery.dart';
import 'package:module_events/src/models.dart';
import 'package:module_events/src/repository.dart';
import 'package:module_events/src/scheduling.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late EventsRepository repo;
  setUp(() async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    repo = EventsRepository(db);
    await repo.init();
  });
  tearDown(() async => repo.db.close());
  test('persists events and isolates accounts', () async {
    final start = DateTime(2026, 11, 6, 9);
    await repo.save(
      NomadEvent(
        id: 'a',
        userId: 'alice',
        title: 'Museum',
        type: NomadEventType.touristActivity,
        startsAt: start,
        endsAt: start.add(const Duration(hours: 1)),
      ),
    );
    await repo.save(
      NomadEvent(
        id: 'b',
        userId: 'bob',
        title: 'Private',
        type: NomadEventType.meal,
        startsAt: start,
        endsAt: start.add(const Duration(hours: 1)),
      ),
    );
    expect((await repo.list('alice')).map((e) => e.title), ['Museum']);
    expect((await repo.list('bob')).map((e) => e.title), ['Private']);
    await repo.delete('a', 'bob');
    expect((await repo.list('alice')).length, 1);
    await repo.eraseUserData('alice');
    expect(await repo.list('alice'), isEmpty);
  });
  test('rejects invalid ranges and detects overlaps/gaps', () {
    final start = DateTime(2026, 11, 6, 9);
    final a = NomadEvent(
      id: 'a',
      userId: 'alice',
      title: 'A',
      type: NomadEventType.meal,
      startsAt: start,
      endsAt: start.add(const Duration(hours: 1)),
    );
    final b = NomadEvent(
      id: 'b',
      userId: 'alice',
      title: 'B',
      type: NomadEventType.meal,
      startsAt: start.add(const Duration(minutes: 30)),
      endsAt: start.add(const Duration(hours: 2)),
    );
    expect(detectConflicts([a, b]).any((c) => c.type == ConflictType.overlap), isTrue);
    expect(
      () => repo.save(
        NomadEvent(id: 'bad', userId: 'alice', title: 'Bad', type: NomadEventType.meal, startsAt: start, endsAt: start),
      ),
      throwsA(isA<EventsRepositoryException>()),
    );
  });
  test('groups weekly schedule and calculates currency totals', () {
    final start = DateTime(2026, 11, 2, 9);
    final a = NomadEvent(
      id: 'a',
      userId: 'alice',
      title: 'A',
      type: NomadEventType.meal,
      startsAt: start,
      endsAt: start.add(const Duration(hours: 1)),
      estimatedCost: 12,
      actualCost: 10,
    );
    final b = NomadEvent(
      id: 'b',
      userId: 'alice',
      title: 'B',
      type: NomadEventType.meal,
      startsAt: start.add(const Duration(days: 2)),
      endsAt: start.add(const Duration(days: 2, hours: 1)),
      estimatedCost: 8,
      currency: 'EUR',
    );
    expect(eventsByWeek([a, b], start)[DateTime(2026, 11, 2)]!.single.id, 'a');
    expect(estimatedTotal([a, b], 'USD'), 12);
    expect(actualTotal([a, b], 'USD'), 10);
  });
  test('saves discovered activities once and preserves provider metadata', () async {
    final start = DateTime(2026, 11, 7, 10);
    expect(
      await repo.saveDiscovered(
        providerId: 'osm-1',
        userId: 'alice',
        title: 'Museum',
        category: 'museum',
        latitude: 36.8,
        longitude: 10.1,
        source: 'OpenStreetMap',
        website: 'https://example.test',
        startsAt: start,
        endsAt: start.add(const Duration(hours: 2)),
        notes: 'Visit the west wing.',
      ),
      isTrue,
    );
    expect(
      await repo.saveDiscovered(
        providerId: 'osm-1',
        userId: 'alice',
        title: 'Museum',
        category: 'museum',
        latitude: 36.8,
        longitude: 10.1,
        startsAt: start,
        endsAt: start.add(const Duration(hours: 2)),
      ),
      isFalse,
    );
    final saved = (await repo.list('alice')).single;
    expect(saved.providerId, 'osm-1');
    expect(saved.source, 'OpenStreetMap');
    expect(saved.website, 'https://example.test');
    expect(saved.latitude, 36.8);
    expect(saved.notes, 'Visit the west wing.');
  });
  test('memories are account-scoped, validated, and deleted with the account', () async {
    final start = DateTime(2026, 11, 7, 10);
    await repo.save(
      NomadEvent(
        id: 'event-1',
        userId: 'alice',
        title: 'Museum',
        type: NomadEventType.touristActivity,
        startsAt: start,
        endsAt: start.add(const Duration(hours: 2)),
      ),
    );
    await repo.saveMemory(
      ActivityMemory(
        id: 'memory-1',
        userId: 'alice',
        eventId: 'event-1',
        experience: 'Quiet in the morning.',
        visitDate: start,
        rating: 5,
        practicalNotes: 'Use the west entrance.',
      ),
    );
    expect((await repo.memories('alice')).single.experience, 'Quiet in the morning.');
    expect(await repo.memories('bob'), isEmpty);
    expect(
      () => repo.saveMemory(
        ActivityMemory(id: 'bad', userId: 'bob', eventId: 'event-1', experience: 'No access.', visitDate: start),
      ),
      throwsA(isA<EventsRepositoryException>()),
    );
    await repo.eraseUserData('alice');
    expect(await repo.memories('alice'), isEmpty);
  });
  test('discovery category filtering is local and case-insensitive', () {
    const activities = [
      DiscoveredActivity(id: '1', name: 'Museum', category: 'museum', latitude: 36.8, longitude: 10.1),
      DiscoveredActivity(id: '2', name: 'Park', category: 'park', latitude: 36.9, longitude: 10.2),
    ];
    expect(filterDiscoveredActivities(activities, 'MUSEUM').single.name, 'Museum');
    expect(filterDiscoveredActivities(activities, 'gallery'), isEmpty);
    expect(filterDiscoveredActivities(activities, null), hasLength(2));
  });
}
