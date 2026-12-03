import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';

final now = DateTime(2026, 10, 10, 14, 12);

TimelineEntry e(
  String id,
  Duration from, {
  Duration? length,
  TimelineStatus status = TimelineStatus.confirmed,
  String? place,
}) => TimelineEntry(
  id: 'test:$id',
  moduleId: 'test',
  title: id,
  domainLabel: 'TEST',
  deepLink: '/',
  start: now.add(from),
  end: length == null ? null : now.add(from + length),
  status: status,
  place: place,
);

TimelineEntry undated(String id) =>
    TimelineEntry(id: 'test:$id', moduleId: 'test', title: id, domainLabel: 'TEST', deepLink: '/');

void main() {
  test('no records at all → first launch', () {
    expect(deriveJourney([], now).state, JourneyState.firstLaunch);
  });

  test('only undated records → between journeys, undated kept', () {
    final s = deriveJourney([undated('sintra')], now);
    expect(s.state, JourneyState.none);
    expect(s.undated, hasLength(1));
  });

  test('inside a journey → travelling, including the night between two days', () {
    final s = deriveJourney([
      e('lunch', const Duration(hours: -2), length: const Duration(hours: 1), place: 'Lisbon'),
      e('train', const Duration(hours: 17), place: 'Porto'),
    ], now.add(const Duration(hours: 8)));
    expect(s.state, JourneyState.travelling);
    expect(s.places, ['Lisbon', 'Porto']);
  });

  test('first entry within 48 h → preparing; further away → none', () {
    expect(deriveJourney([e('flight', const Duration(hours: 17))], now).state, JourneyState.preparing);
    expect(deriveJourney([e('flight', const Duration(hours: 49))], now).state, JourneyState.none);
  });

  test('between journeys: the next one is offered, never invented', () {
    final s = deriveJourney([
      e('trip', const Duration(days: 6), length: const Duration(days: 4), place: 'Lisbon'),
      e('walk', const Duration(days: 7), length: const Duration(hours: 2), place: 'Lisbon'),
      e('later', const Duration(days: 30), place: 'Porto'),
    ], now);
    expect(s.state, JourneyState.none);
    expect(s.upcoming.map((x) => x.title), ['trip', 'walk'], reason: 'only the next journey, not later ones');
    expect(deriveJourney([e('past', const Duration(days: -5))], now).upcoming, isEmpty);
  });

  test('ended within 24 h → completed; later → none', () {
    const flight = Duration(hours: 2);
    expect(deriveJourney([e('back', const Duration(hours: -5), length: flight)], now).state, JourneyState.completed);
    expect(deriveJourney([e('back', const Duration(hours: -27), length: flight)], now).state, JourneyState.none);
  });

  test('no end time → it lasts until the end of its day, not an instant', () {
    // 10:00 tour, no end; it's 14:12 the same day → still travelling.
    final tour = e('tour', const Duration(hours: -4, minutes: -12), place: 'Lisbon');
    final s = deriveJourney([tour], now);
    expect(s.state, JourneyState.travelling);
    expect(s.end, DateTime(2026, 10, 11));
    expect(s.lastDay, DateTime(2026, 10, 10), reason: 'labels say the 10th, not the next midnight');
    // The next morning it is complete.
    expect(deriveJourney([tour], DateTime(2026, 10, 11, 8)).state, JourneyState.completed);
  });

  test('last day: an end exactly at midnight belongs to the day before', () {
    final s = JourneySnapshot(
      state: JourneyState.travelling,
      start: DateTime(2026, 10, 10, 9),
      end: DateTime(2026, 10, 12),
    );
    expect(s.lastDay, DateTime(2026, 10, 11));
    expect(
      JourneySnapshot(state: JourneyState.travelling, start: now, end: DateTime(2026, 10, 12, 7)).lastDay,
      DateTime(2026, 10, 12),
    );
  });

  test('a gap over 48 h splits journeys', () {
    final s = deriveJourney([
      e('a', const Duration(hours: -1), length: const Duration(hours: 2)),
      e('b', const Duration(days: 5)),
    ], now);
    expect(s.state, JourneyState.travelling);
    expect(s.entries.map((x) => x.title), ['a']);
  });

  test('cancelled entries never define a journey but are shown inside one', () {
    expect(
      deriveJourney([e('x', const Duration(hours: 1), status: TimelineStatus.cancelled)], now).state,
      JourneyState.none,
    );
    final s = deriveJourney([
      e('a', const Duration(hours: -1), length: const Duration(hours: 4)),
      e('x', const Duration(hours: 1), status: TimelineStatus.cancelled),
    ], now);
    expect(s.entries.map((x) => x.title), ['a', 'x']);
  });

  test('day number counts calendar days from the start', () {
    final s = deriveJourney([
      e('a', const Duration(days: -2)),
      e('b', const Duration(days: -1)),
      e('c', const Duration(days: 1)),
    ], now);
    expect(s.state, JourneyState.travelling);
    expect(s.dayNumber(now), 3);
  });
}
