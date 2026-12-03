import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_shell/src/demo/demo_journey.dart';
import 'package:nomad_shell/src/journey/journey_format.dart';
import 'package:nomad_shell/src/journey/timeline_model.dart';

final t = DateTime(2026, 10, 10, 14, 10); // Saturday

List<TimelineRow> rowsFor(DemoScenario s, {void Function(DemoJourney d)? change, String? focusId}) {
  final demo = DemoJourney(clock: () => t, scenario: s);
  change?.call(demo);
  final snap = deriveJourney(demo.entries(), t);
  expect(snap.state, JourneyState.travelling);
  return TimelineModel.travelling(snap, t, focusId: focusId);
}

TimelineRow byTitle(List<TimelineRow> rows, String title) => rows.firstWhere((r) => r.entry?.title == title);

void main() {
  test('order: past, Now, today, undated, day divider, tomorrow, end', () {
    final rows = rowsFor(DemoScenario.incomplete);
    expect(rows.map((r) => r.kind).toList(), [
      RowKind.past,
      RowKind.past,
      RowKind.now,
      RowKind.stop, // tour
      RowKind.stop, // kayak (cancelled)
      RowKind.stop, // dinner
      RowKind.stop, // fado
      RowKind.undated,
      RowKind.day,
      RowKind.stop, // train
      RowKind.stop, // cellar
      RowKind.end,
    ]);
    expect(rows.firstWhere((r) => r.kind == RowKind.day).label, 'Tomorrow · Sun 11 Oct');
    expect(rows.last.label, 'Journey ends · Sun 11 Oct');
  });

  test('Now: free time until the next live stop', () {
    final now = rowsFor(DemoScenario.travelling).firstWhere((r) => r.kind == RowKind.now).now!;
    expect(now.headline, '1 h 50 m free');
    expect(now.sentence, 'Until Alfama walking tour at 16:00.');
  });

  test('focus defaults to the next stop; a tapped future stop takes it', () {
    final rows = rowsFor(DemoScenario.travelling);
    expect(byTitle(rows, 'Alfama walking tour').focus, isTrue);
    final moved = rowsFor(DemoScenario.travelling, focusId: 'demo:dinner');
    expect(byTitle(moved, 'Alfama walking tour').focus, isFalse);
    expect(byTitle(moved, 'Dinner · Cervejaria Ramiro').focus, isTrue);
  });

  test('the path between Now and the focus stop is highlighted', () {
    final rows = rowsFor(DemoScenario.travelling, focusId: 'demo:dinner');
    final now = rows.firstWhere((r) => r.kind == RowKind.now);
    final tour = byTitle(rows, 'Alfama walking tour');
    final dinner = byTitle(rows, 'Dinner · Cervejaria Ramiro');
    expect(now.below, PathZone.highlighted);
    expect(tour.above, PathZone.highlighted);
    expect(tour.below, PathZone.highlighted);
    expect(dinner.above, PathZone.highlighted);
    expect(dinner.below, PathZone.future);
    expect(rows.first.above, PathZone.none);
    expect(rows.first.below, PathZone.travelled);
  });

  test('overlaps are computed by the shell, on both entries, with a strand', () {
    final rows = rowsFor(DemoScenario.incomplete);
    final dinner = byTitle(rows, 'Dinner · Cervejaria Ramiro');
    final fado = byTitle(rows, 'Fado at Clube de Fado');
    expect(dinner.overlap!.duration, const Duration(hours: 1));
    expect(dinner.overlap!.other.title, 'Fado at Clube de Fado');
    expect(fado.overlap!.other.title, 'Dinner · Cervejaria Ramiro');
    expect(dinner.strand, StrandPart.start);
    expect(fado.strand, StrandPart.end);
  });

  test('cancelled: stitched, never the focus, never overlapping, free time recomputed', () {
    final rows = rowsFor(
      DemoScenario.travelling,
      change: (d) => d
        ..toggleDinnerEarlier()
        ..toggleDinnerCancelled(),
    );
    final dinner = byTitle(rows, 'Dinner · Cervejaria Ramiro');
    expect(dinner.cancelled, isTrue);
    expect(dinner.above, PathZone.stitched);
    expect(dinner.focus, isFalse);
    // The cancelled 15:10 dinner no longer counts: the next stop is the tour.
    expect(rows.firstWhere((r) => r.kind == RowKind.now).now!.headline, '1 h 50 m free');
  });

  test('an ongoing entry sits before Now and Now says until when', () {
    final demo = DemoJourney(clock: () => t, scenario: DemoScenario.travelling);
    final later = t.add(const Duration(hours: 2)); // during the tour
    final rows = TimelineModel.travelling(deriveJourney(demo.entries(), later), later);
    final tour = byTitle(rows, 'Alfama walking tour');
    expect(tour.ongoing, isTrue);
    expect(rows.indexOf(tour), lessThan(rows.indexWhere((r) => r.kind == RowKind.now)));
    expect(rows.firstWhere((r) => r.kind == RowKind.now).now!.headline, 'Until 18:30');
  });

  test('a trip over several days is labelled by its dates and never makes Now "until 00:00"', () {
    TimelineEntry entry(String id, DateTime start, DateTime end, {bool allDay = false}) => TimelineEntry(
      id: 'test:$id',
      moduleId: 'test',
      title: id,
      domainLabel: 'TEST',
      deepLink: '/',
      start: start,
      end: end,
      allDay: allDay,
    );
    final trip = entry('Lisbon city break', DateTime(2026, 10, 9), DateTime(2026, 10, 13), allDay: true);
    expect(JourneyFormat.span(trip), '9–12 Oct');
    expect(JourneyFormat.span(entry('Picnic', DateTime(2026, 10, 10), DateTime(2026, 10, 11), allDay: true)), 'All day');
    expect(
      JourneyFormat.span(entry('Night train', DateTime(2026, 10, 10, 22), DateTime(2026, 10, 11, 23))),
      'Sat 10 Oct 22:00 – Sun 11 Oct 23:00',
    );

    final dinner = entry('Dinner', DateTime(2026, 10, 10, 20), DateTime(2026, 10, 10, 22));
    var rows = TimelineModel.travelling(deriveJourney([trip, dinner], t), t);
    expect(rows.firstWhere((r) => r.kind == RowKind.now).now!.sentence, 'Until Dinner at 20:00.');

    rows = TimelineModel.travelling(deriveJourney([trip], t), t);
    final nowRow = rows.firstWhere((r) => r.kind == RowKind.now).now!;
    expect(nowRow.headline, 'Nothing else planned');
    expect(nowRow.sentence, 'Lisbon city break goes on until Mon 12 Oct.');
  });

  test('preparing shows only the first day', () {
    final demo = DemoJourney(clock: () => t, scenario: DemoScenario.preparing);
    final snap = deriveJourney(demo.entries(), t);
    expect(snap.state, JourneyState.preparing);
    final rows = TimelineModel.firstDay(snap);
    expect(rows.first.label, 'First day · Sun 11 Oct');
    expect(rows.where((r) => r.kind == RowKind.stop).map((r) => r.entry!.title), [
      'Flight TU 0712 to Lisbon',
      'Check in · Casa do Alecrim',
      'Dinner · Taberna da Rua das Flores',
    ]);
  });
}
