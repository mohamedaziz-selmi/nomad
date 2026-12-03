import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_shell/nomad_shell.dart';
import 'package:nomad_shell/src/plan/plan_store.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'shell_test.dart' show FakeDevice, FakeLocation;

final t = DateTime(2026, 10, 10, 14, 10);

NomadModule _tab(String id, String label) => NomadModule(
  id: id,
  navigation: NavDestination(
    label: (_) => label,
    shortLabel: (_) => label,
    icon: const NomadIcon(NomadGlyphs.events),
    routePath: '/$id',
    rootBuilder: (_) => Material(child: Center(child: Text('$label root'))),
    order: 0,
  ),
);

Future<MemoryKeyValueStore> pumpApp(WidgetTester tester, {MemoryKeyValueStore? kv}) async {
  tester.view
    ..physicalSize = const Size(360 * 3, 760 * 3)
    ..devicePixelRatio = 3
    ..padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
  addTearDown(tester.view.reset);
  final store = kv ?? MemoryKeyValueStore();
  await tester.pumpWidget(
    NomadApp(
      modules: [_tab('bookings', 'Bookings'), _tab('events', 'Events'), _tab('groups', 'Groups'), _tab('care', 'Care')],
      services: ShellServices(device: FakeDevice(), location: FakeLocation(), clock: () => t),
      storage: store,
      themeMode: ThemeMode.dark,
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

Future<void> finish(WidgetTester tester) => tester.pumpWidget(const SizedBox());

Future<void> enter(WidgetTester tester, String label, String value) async {
  final field = find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
    matching: find.byType(TextField),
  );
  await tester.enterText(field, value);
}

/// Taps inside the open sheet, scrolling its list (not a text field's own scroller).
Future<void> tapText(WidgetTester tester, String s) async {
  final list = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
  await tester.scrollUntilVisible(find.text(s), 120, scrollable: list, maxScrolls: 20);
  await tester.ensureVisible(find.text(s)); // built is not the same as on screen
  await tester.pumpAndSettle();
  await tester.tap(find.text(s));
  await tester.pumpAndSettle();
}

void main() {
  group('PlanStop', () {
    test('timed stop → entry with start and end; overnight ends next day', () {
      final s = PlanStop(
        id: 'a',
        title: 'Night train',
        place: 'Lisbon',
        day: DateTime(2026, 10, 10),
        start: const TimeOfDay(hour: 22, minute: 30),
        end: const TimeOfDay(hour: 6, minute: 0),
        kind: PlanKind.transport,
      );
      final e = s.toEntry();
      expect(e.id, 'plan:a');
      expect(e.start, DateTime(2026, 10, 10, 22, 30));
      expect(e.end, DateTime(2026, 10, 11, 6));
      expect(e.domainLabel, 'My plan · Transport');
      expect(e.place, 'Lisbon');
    });

    test('no time → all day; no date → undated (beside the line)', () {
      final allDay = PlanStop(id: 'b', title: 'Sintra', day: DateTime(2026, 10, 11)).toEntry();
      expect(allDay.allDay, isTrue);
      expect(allDay.end, DateTime(2026, 10, 12));
      expect(const PlanStop(id: 'c', title: 'Someday').toEntry().isUndated, isTrue);
    });

    test('store persists and survives unreadable data', () async {
      final kv = MemoryKeyValueStore();
      final store = PlanStore(kv)..save(PlanStop(id: 'x', title: 'Dinner', day: DateTime(2026, 10, 10)));
      await Future<void>.delayed(Duration.zero);
      expect(PlanStore(kv).stops.single.title, 'Dinner');
      expect(store.byLink('plan:x')?.title, 'Dinner');
      expect(store.byLink('/bookings'), isNull);
      expect(PlanStore(MemoryKeyValueStore({'core.plan.stops': '{'})).stops, isEmpty);
    });
  });

  testWidgets('first launch: Plan a journey adds a stop and the line appears', (tester) async {
    final kv = await pumpApp(tester);
    expect(find.text('Nothing planned yet.'), findsOneWidget);
    // The empty stage keeps the actions on screen, above the Kit tag.
    final button = tester.getRect(find.text('Plan a journey'));
    final tag = tester.getRect(find.byType(KitTag));
    expect(button.bottom, lessThan(tag.top));

    await tester.tap(find.text('Plan a journey'));
    await tester.pumpAndSettle();
    expect(find.text('Add a stop'), findsOneWidget);

    await tapText(tester, 'Add to my line');
    expect(find.text('Give the stop a name.'), findsOneWidget, reason: 'a name is required');

    await enter(tester, 'What', 'Alfama walking tour');
    await enter(tester, 'City', 'Lisbon');
    await tapText(tester, 'Event');
    await tapText(tester, 'Add to my line');

    // All day today → the journey is on: the line and its title appear.
    expect(find.text('Lisbon'), findsOneWidget);
    expect(find.text('Alfama walking tour', skipOffstage: false), findsOneWidget);
    expect(find.text('Add a stop', skipOffstage: false), findsOneWidget);
    await finish(tester);

    // Saved on the phone.
    await pumpApp(tester, kv: kv);
    expect(find.text('Alfama walking tour', skipOffstage: false), findsOneWidget);
    await finish(tester);
  });

  testWidgets('long-press your own stop to edit or delete it', (tester) async {
    final kv = MemoryKeyValueStore();
    PlanStore(kv).save(PlanStop(id: 's1', title: 'Dinner at Ramiro', place: 'Lisbon', day: DateTime(2026, 10, 10)));
    await pumpApp(tester, kv: kv);
    final row = find.text('Dinner at Ramiro');
    await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.longPress(row);
    await tester.pumpAndSettle();
    expect(find.text('Edit stop'), findsOneWidget);

    await enter(tester, 'What', 'Dinner at Cervejaria Ramiro');
    await tapText(tester, 'Save changes');
    expect(find.text('Dinner at Cervejaria Ramiro', skipOffstage: false), findsOneWidget);

    await Scrollable.ensureVisible(tester.element(find.text('Dinner at Cervejaria Ramiro')), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Dinner at Cervejaria Ramiro'));
    await tester.pumpAndSettle();
    await tapText(tester, 'Delete stop');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing planned yet.'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a stop earlier today with no end keeps you travelling (not "Welcome back")', (tester) async {
    final kv = MemoryKeyValueStore();
    PlanStore(kv).save(
      PlanStop(
        id: 'tour',
        title: 'Alfama walking tour',
        place: 'Lisbon',
        day: DateTime(2026, 10, 10),
        start: const TimeOfDay(hour: 10, minute: 0),
      ),
    );
    await pumpApp(tester, kv: kv); // it's 14:10
    expect(find.text('Welcome back.'), findsNothing);
    expect(find.text('Lisbon'), findsOneWidget);
    expect(find.text('JOURNEY ENDS · SAT 10 OCT', skipOffstage: false), findsOneWidget);
    await finish(tester);
  });

  testWidgets('no date yet: the stop waits beside the line', (tester) async {
    final kv = MemoryKeyValueStore();
    final store = PlanStore(kv)
      ..save(
        PlanStop(
          id: 'a',
          title: 'Lunch',
          place: 'Lisbon',
          day: DateTime(2026, 10, 10),
          start: const TimeOfDay(hour: 18, minute: 0),
        ),
      )
      ..save(const PlanStop(id: 'b', title: 'Sintra day trip'));
    expect(store.stops, hasLength(2));
    await pumpApp(tester, kv: kv);
    expect(find.text('NO DATE · MY PLAN · VISIT', skipOffstage: false), findsOneWidget);
    expect(find.text('Sintra day trip', skipOffstage: false), findsOneWidget);
    await finish(tester);
  });
}
