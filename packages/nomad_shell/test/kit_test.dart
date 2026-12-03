// Phase 3 acceptance (handoff §11): CarryRef store, Kit tag states, Kit
// sections, P1 flight + reverse, queueing, reduced motion; "rapid 10× taps
// produce one item and no stacked tokens".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_shell/nomad_shell.dart';
import 'package:nomad_shell/src/demo/demo_journey.dart';
import 'package:nomad_shell/src/journey/hero_region.dart';
import 'package:nomad_shell/src/journey/timeline_rows.dart';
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

/// [now] can run ahead of the demo's anchor (lean-forward test).
Future<DemoJourney> pumpKit(
  WidgetTester tester, {
  Duration ahead = Duration.zero,
  bool reduceMotion = false,
  DemoScenario scenario = DemoScenario.travelling,
  double textScale = 1,
}) async {
  tester.view
    ..physicalSize = const Size(360 * 3, 760 * 3)
    ..devicePixelRatio = 3
    ..padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final demo = DemoJourney(clock: () => t, scenario: scenario);
  addTearDown(demo.dispose);
  await tester.pumpWidget(
    NomadApp(
      modules: [_tab('bookings', 'Bookings'), _tab('events', 'Events'), _tab('groups', 'Groups'), _tab('care', 'Care')],
      services: ShellServices(device: FakeDevice(), location: FakeLocation(), clock: () => t.add(ahead)),
      themeMode: ThemeMode.dark,
      reduceMotion: reduceMotion,
      demo: demo,
    ),
  );
  await tester.pumpAndSettle();
  return demo;
}

Future<void> finish(WidgetTester tester) => tester.pumpWidget(const SizedBox());

Finder text(String s) => find.text(s, skipOffstage: false);
final flying = find.byWidgetPredicate((w) => w is KitToken && w.variant == KitTokenVariant.flying);
int tagCount(WidgetTester tester) => tester.widget<KitTag>(find.byType(KitTag)).count;

/// Scroll the row to mid-screen (the bottom edge sits under the Kit tag).
Future<void> centre(WidgetTester tester, Finder f) async {
  await Scrollable.ensureVisible(tester.element(f), alignment: 0.5);
  await tester.pumpAndSettle();
}

Finder carryOn(String title) => find.descendant(
  of: find.ancestor(of: find.text(title), matching: find.byType(StopRow)),
  matching: find.byType(CarryButton),
);
Finder markOn(String title) => find.descendant(
  of: find.ancestor(of: find.text(title), matching: find.byType(StopRow)),
  matching: find.byType(InKitMark),
);

void main() {
  testWidgets('carry: token flies to the tag, lands, count ticks, row says In kit', (tester) async {
    await pumpKit(tester);
    expect(tagCount(tester), 4, reason: 'demo pre-carries ticket, hotel, passport, medical card');
    await centre(tester, carryOn('Dinner · Cervejaria Ramiro'));
    await tester.tap(carryOn('Dinner · Cervejaria Ramiro'));
    await tester.pump();
    await tester.pump();
    expect(flying, findsOneWidget);
    expect(tagCount(tester), 4, reason: 'count ticks on landing, not on tap');
    expect(carryOn('Dinner · Cervejaria Ramiro'), findsOneWidget, reason: 'button morphs only on landing');

    await tester.pump(const Duration(milliseconds: 700));
    expect(flying, findsNothing);
    expect(tagCount(tester), 5);
    expect(markOn('Dinner · Cervejaria Ramiro'), findsOneWidget);
    expect(find.text('Added · Dinner reservation'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2500));
    expect(find.text('Added · Dinner reservation'), findsNothing, reason: 'flash lasts 2.4 s');
    await finish(tester);
  });

  testWidgets('rapid 10× taps produce one item and no stacked tokens', (tester) async {
    await pumpKit(tester);
    await centre(tester, carryOn('Dinner · Cervejaria Ramiro'));
    final button = carryOn('Dinner · Cervejaria Ramiro');
    for (var i = 0; i < 10; i++) {
      if (button.evaluate().isEmpty) break;
      await tester.tap(button, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 16));
      expect(flying.evaluate().length, lessThanOrEqualTo(1));
    }
    await tester.pumpAndSettle();
    expect(tagCount(tester), 5);
    await finish(tester);
  });

  testWidgets('reduced motion: no flight, In kit appears and the count ticks', (tester) async {
    await pumpKit(tester, reduceMotion: true);
    await centre(tester, carryOn('Dinner · Cervejaria Ramiro'));
    await tester.tap(carryOn('Dinner · Cervejaria Ramiro'));
    await tester.pump();
    await tester.pump();
    expect(flying, findsNothing);
    expect(markOn('Dinner · Cervejaria Ramiro'), findsOneWidget);
    expect(tagCount(tester), 5);
    await tester.pump(const Duration(seconds: 3));
    await finish(tester);
  });

  testWidgets('navigating away mid-flight completes it instantly', (tester) async {
    await pumpKit(tester);
    await centre(tester, carryOn('Dinner · Cervejaria Ramiro'));
    await tester.tap(carryOn('Dinner · Cervejaria Ramiro'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(flying, findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(NomadNavBar), matching: find.text('Events')));
    await tester.pump();
    expect(flying, findsNothing);
    expect(tagCount(tester), 5);
    await tester.pump(const Duration(seconds: 3));
    await finish(tester);
  });

  testWidgets('Kit sections in fixed order, from the line and the hints', (tester) async {
    await pumpKit(tester);
    await tester.tap(find.byType(KitTag));
    await tester.pumpAndSettle();
    double y(String s) => tester.getTopLeft(find.text(s)).dy;
    expect(find.text('NEEDED NEXT · FROM YOUR LINE'), findsOneWidget);
    expect(y('Alfama ticket'), greaterThan(y('NEEDED NEXT · FROM YOUR LINE')));
    expect(y('TODAY'), greaterThan(y('Alfama ticket')));
    expect(y('Casa do Alecrim'), greaterThan(y('TODAY')));
    expect(y('ALWAYS PACKED'), greaterThan(y('Casa do Alecrim')));
    expect(find.text('Passport'), findsOneWidget);
    expect(find.text('Medical card'), findsOneWidget);
    expect(find.text('On your line · 16:00'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('↳ on your line: Kit closes, the row comes into view and is tinted', (tester) async {
    await pumpKit(tester);
    await tester.tap(find.byType(KitTag));
    await tester.pumpAndSettle();
    await tester.tap(find.text('On your line · 16:00'));
    await tester.pumpAndSettle();
    expect(find.text('Close kit'), findsNothing);
    final selected = NomadColors.dark.stateSelectedBg;
    bool tinted() =>
        tester.widgetList<ColoredBox>(find.byType(ColoredBox, skipOffstage: false)).any((b) => b.color == selected);
    expect(tinted(), isTrue);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tinted(), isFalse);
    await finish(tester);
  });

  testWidgets('remove from kit (long-press, confirm)', (tester) async {
    await pumpKit(tester);
    await tester.tap(find.byType(KitTag));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Passport'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Passport'), findsNothing);
    expect(tagCount(tester), 3);
    await finish(tester);
  });

  testWidgets('Kit leans forward 30 min before a carried stop', (tester) async {
    // Tour starts 110 min after the anchor; 95 min in, it's 15 min away.
    await pumpKit(tester, ahead: const Duration(minutes: 95));
    expect(find.text('Alfama ticket · Show'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('P3 lift-off: preparing → travelling pans the hero, a touch completes it', (tester) async {
    final demo = await pumpKit(tester, scenario: DemoScenario.preparing);
    demo.setScenario(DemoScenario.travelling);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Travelling anchors Now ~40 % down; with content below the line (trip
    // plans) that can scroll the hero away, so bring it back mid-transition.
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await tester.pump();
    expect(find.byType(HeroRegion), findsOneWidget);
    await tester.tapAt(tester.getCenter(find.byType(HeroRegion)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('Now compass appears when Now leaves the screen and brings it back', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpKit(tester, textScale: 1.6);
    expect(find.bySemanticsLabel('Back to Now'), findsNothing);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Back to Now'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back to Now'));
    await tester.pumpAndSettle();
    // Hidden again: transparent and out of the semantics tree. (bySemanticsLabel
    // reads a render object's cached node, which outlives an exclusion.)
    final compass = find.byType(AnimatedRotation);
    expect(
      tester.widget<AnimatedOpacity>(find.ancestor(of: compass, matching: find.byType(AnimatedOpacity))).opacity,
      0,
    );
    expect(
      tester
          .widgetList<ExcludeSemantics>(find.ancestor(of: compass, matching: find.byType(ExcludeSemantics)))
          .first
          .excluding,
      isTrue,
    );
    final now = tester.getRect(find.text('NOW · 14:10', skipOffstage: false));
    expect(now.top, greaterThan(0), reason: 'Now is back on screen');
    semantics.dispose();
    await finish(tester);
  });

  testWidgets('an item whose module is gone shows as No longer available, and can be removed', (tester) async {
    tester.view
      ..physicalSize = const Size(360 * 3, 760 * 3)
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
    addTearDown(tester.view.reset);
    final kv = MemoryKeyValueStore({'core.kit.refs': '[{"ref":"ghost:1","at":0},{"ref":"demo:tour","at":1}]'});
    await tester.pumpWidget(
      NomadApp(
        modules: [
          _tab('bookings', 'Bookings'),
          _tab('events', 'Events'),
          _tab('groups', 'Groups'),
          _tab('care', 'Care'),
        ],
        services: ShellServices(device: FakeDevice(), location: FakeLocation(), clock: () => t),
        storage: kv,
      ),
    );
    await tester.pumpAndSettle();
    expect(tagCount(tester), 1, reason: 'demo leftovers are dropped in a real build');
    await tester.tap(find.byType(KitTag));
    await tester.pumpAndSettle();
    expect(find.text('No longer available'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(tagCount(tester), 0);
    await finish(tester);
  });
}
