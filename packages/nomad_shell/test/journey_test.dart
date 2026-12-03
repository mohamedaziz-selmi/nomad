// Phase 2 acceptance (handoff §11): 200 % text, 360 dp, dark/light, empty and
// first-launch states render without clipping; P2 focus + reorganisation.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_shell/nomad_shell.dart';
import 'package:nomad_shell/src/demo/demo_journey.dart';
import 'package:nomad_shell/src/journey/hero_region.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'shell_test.dart' show FakeDevice, FakeLocation;

final t = DateTime(2026, 10, 10, 14, 10); // Saturday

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

Future<DemoJourney> pumpJourney(
  WidgetTester tester, {
  DemoScenario scenario = DemoScenario.travelling,
  double width = 360,
  double height = 760,
  double textScale = 1,
  ThemeMode theme = ThemeMode.dark,
  bool reduceMotion = false,
}) async {
  tester.view
    ..physicalSize = Size(width * 3, height * 3)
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
      services: ShellServices(device: FakeDevice(), location: FakeLocation(), clock: () => t),
      themeMode: theme,
      reduceMotion: reduceMotion,
      demo: demo,
    ),
  );
  await tester.pumpAndSettle();
  return demo;
}

/// Unmount so periodic timers (clock tick) stop before the test ends.
Future<void> finish(WidgetTester tester) => tester.pumpWidget(const SizedBox());

Finder text(String s) => find.text(s, skipOffstage: false);

void main() {
  testWidgets('travelling: title, kicker, Now and the focus stop', (tester) async {
    await pumpJourney(tester);
    expect(find.text('Lisbon'), findsOneWidget);
    expect(find.text('SAT 10 OCT · LISBON – PORTO · DAY 1'), findsOneWidget);
    expect(text('NOW · 14:10'), findsOneWidget);
    expect(text('1 h 50 m free'), findsOneWidget);
    expect(text('Show ticket'), findsOneWidget, reason: 'the next stop is focused, with its primary action');
    expect(find.byType(HeroRegion), findsOneWidget);
    await finish(tester);
  });

  testWidgets('tap a future stop: focus moves; long-press opens the module', (tester) async {
    await pumpJourney(tester);
    await tester.ensureVisible(find.text('Dinner · Cervejaria Ramiro'));
    await tester.tap(find.text('Dinner · Cervejaria Ramiro'));
    await tester.pumpAndSettle();
    expect(text('Show ticket'), findsNothing);
    expect(text('IN 5 H 20 M'), findsOneWidget);

    await Scrollable.ensureVisible(tester.element(find.text('Alfama walking tour')), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Alfama walking tour'));
    await tester.pumpAndSettle();
    expect(find.text('Events root'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('incomplete data: overlap, cancelled, undated, reference only', (tester) async {
    await pumpJourney(tester, scenario: DemoScenario.incomplete);
    await tester.pump();
    expect(text('OVERLAPS 1 H · WITH FADO AT CLUBE DE FADO'), findsOneWidget);
    expect(text('OVERLAPS 1 H · WITH DINNER · CERVEJARIA RAMIRO'), findsOneWidget);
    expect(text('CANCELLED'), findsOneWidget);
    expect(text('NO DATE · BOOKINGS'), findsOneWidget);
    expect(text('Add a date'), findsOneWidget);
    expect(text('Opens online only · reference saved'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('module data changes reorganise the line without errors', (tester) async {
    final demo = await pumpJourney(tester);
    double y(String s) => tester.getTopLeft(text(s)).dy;

    demo.toggleExtraStop();
    await tester.pumpAndSettle();
    expect(text('Miradouro da Graça at sunset'), findsOneWidget);

    demo.toggleDinnerEarlier();
    await tester.pumpAndSettle();
    expect(y('Dinner · Cervejaria Ramiro'), lessThan(y('Alfama walking tour')), reason: 'dinner moved above the tour');
    expect(text('1 h free'), findsOneWidget, reason: 'Now recomputes');

    demo.toggleDinnerCancelled();
    await tester.pumpAndSettle();
    expect(text('CANCELLED'), findsOneWidget);
    expect(text('1 h 50 m free'), findsOneWidget, reason: 'cancelled dinner no longer counts');

    demo.toggleExtraStop();
    await tester.pumpAndSettle();
    expect(text('Miradouro da Graça at sunset'), findsNothing, reason: 'removed row collapsed and left');
    await finish(tester);
  });

  testWidgets('reduced motion: changes cut and are tinted for 1 s', (tester) async {
    final demo = await pumpJourney(tester, reduceMotion: true);
    demo.toggleExtraStop();
    await tester.pump(); // stream delivery
    await tester.pump(); // one frame: the row is there at full size
    expect(text('Miradouro da Graça at sunset'), findsOneWidget, reason: 'no expand animation');
    expect(tester.getSize(text('Miradouro da Graça at sunset')).height, greaterThan(0));
    final selected = NomadColors.dark.stateSelectedBg;
    bool tinted() =>
        tester.widgetList<ColoredBox>(find.byType(ColoredBox, skipOffstage: false)).any((b) => b.color == selected);
    expect(tinted(), isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(tinted(), isFalse);
    await finish(tester);
  });

  testWidgets('tapping the active Journey tab scrolls to Now', (tester) async {
    // Large text makes the line taller than the screen.
    await pumpJourney(tester, textScale: 1.6);
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    bool nowOnScreen() {
      final r = tester.getRect(text('NOW · 14:10'));
      return r.top >= 0 && r.bottom <= screen;
    }

    expect(nowOnScreen(), isTrue, reason: 'anchored on first open');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(nowOnScreen(), isFalse);
    await tester.tap(find.descendant(of: find.byType(NomadNavBar), matching: find.text('Journey')));
    await tester.pumpAndSettle();
    expect(nowOnScreen(), isTrue);
    await finish(tester);
  });

  for (final (scenario, title, extra) in [
    (DemoScenario.preparing, 'Lisbon in 17 h.', 'FIRST DAY · SUN 11 OCT'),
    (DemoScenario.completed, 'Welcome back.', 'Open in Me'),
    (DemoScenario.none, 'Marrakech in 20 days.', 'Add a booking'),
    (DemoScenario.firstLaunch, 'Nothing planned yet.', 'Pack your kit'),
  ]) {
    testWidgets('${scenario.name}: "$title"', (tester) async {
      await pumpJourney(tester, scenario: scenario);
      expect(find.text(title), findsOneWidget);
      expect(text(extra), findsOneWidget);
      await finish(tester);
    });
  }

  testWidgets('first launch: Pack your kit opens the Kit', (tester) async {
    await pumpJourney(tester, scenario: DemoScenario.firstLaunch);
    await tester.tap(find.text('Pack your kit'));
    await tester.pumpAndSettle();
    expect(find.text('Close kit'), findsOneWidget);
    expect(find.text('ALWAYS PACKED'), findsOneWidget, reason: 'demo pre-carries passport and medical card');
    await finish(tester);
  });

  // 200 % text, both widths, both themes, every state: no overflow, hero hidden.
  for (final scenario in DemoScenario.values) {
    for (final (w, h, mode) in [(360.0, 760.0, ThemeMode.dark), (430.0, 932.0, ThemeMode.light)]) {
      testWidgets('${scenario.name} at ${w.toInt()} dp, ${mode.name}, 200 % text', (tester) async {
        await pumpJourney(tester, scenario: scenario, width: w, height: h, theme: mode, textScale: 2);
        expect(tester.takeException(), isNull);
        expect(find.byType(HeroRegion), findsNothing, reason: 'art yields to text at ≥ 1.3');
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await finish(tester);
      });
    }
  }

  testWidgets('hero sizes: 168 dp compact, 260 dp regular', (tester) async {
    await pumpJourney(tester, width: 360);
    expect(tester.getSize(find.byType(HeroRegion)).height, 168);
    await finish(tester);
    await pumpJourney(tester, width: 430, height: 932, theme: ThemeMode.light);
    expect(tester.getSize(find.byType(HeroRegion)).height, 260);
    await finish(tester);
  });
}
