import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_events/module_events.dart';
import 'package:module_events/src/events_timeline.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Database db;
  late EventsRepository repository;
  final from = DateTime(2026, 11, 1);
  final to = DateTime(2027, 3, 1);

  NomadEvent event(
    String id,
    String user, {
    NomadEventStatus status = NomadEventStatus.confirmed,
    DateTime? start,
    String location = 'Bab Bhar, Sfax',
  }) => NomadEvent(
    id: id,
    userId: user,
    title: 'QA Medina walk',
    type: NomadEventType.touristActivity,
    startsAt: start ?? DateTime(2026, 11, 17, 10),
    endsAt: (start ?? DateTime(2026, 11, 17, 10)).add(const Duration(hours: 2)),
    location: location,
    status: status,
  );

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    repository = EventsRepository(db);
  });
  tearDown(() => db.close());

  test('an event becomes a timed stop in its place, labelled by type', () {
    final e = EventsTimeline.entriesFor([event('e1', 'qa')], from, to).single;
    expect(e.id, 'events:e1');
    expect(e.title, 'QA Medina walk');
    expect(e.subtitle, 'Activity · Bab Bhar, Sfax');
    expect(e.start, DateTime(2026, 11, 17, 10));
    expect(e.end, DateTime(2026, 11, 17, 12));
    expect(e.domainLabel, 'Events · Activity');
    expect(e.place, 'Bab Bhar');
    expect(e.deepLink, '/events');
  });

  test('status: planned is tentative, cancelled stays cancelled; outside the window is left out', () {
    final entries = EventsTimeline.entriesFor(
      [
        event('p', 'qa', status: NomadEventStatus.planned),
        event('c', 'qa', status: NomadEventStatus.cancelled),
        event('late', 'qa', start: DateTime(2027, 6, 1)),
      ],
      from,
      to,
    );
    expect(
      {for (final e in entries) e.id: e.status},
      {'events:p': TimelineStatus.tentative, 'events:c': TimelineStatus.cancelled},
    );
  });

  test('the stream shows only the signed-in account and follows writes and sign-ins', () async {
    // The table doesn't exist yet: the timeline creates it (init) before reading.
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'qa-a', displayName: 'QA A'));
    final seen = <List<String>>[];
    final sub = EventsTimeline(
      repository,
      session: session,
    ).entriesBetween(from, to).listen((list) => seen.add([for (final e in list) e.id]));
    await _settle();
    expect(seen.last, isEmpty);

    await repository.save(event('mine', 'qa-a'));
    await repository.save(event('theirs', 'qa-b'));
    await _settle();
    expect(seen.last, ['events:mine']);

    session.value = const NomadSession(userId: 'qa-b', displayName: 'QA B');
    await _settle();
    expect(seen.last, ['events:theirs']);

    await repository.delete('theirs', 'qa-b');
    await _settle();
    expect(seen.last, isEmpty);
    await sub.cancel();
  });
}

/// SQLite (ffi) answers on another isolate: give it real time, not just microtasks.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
