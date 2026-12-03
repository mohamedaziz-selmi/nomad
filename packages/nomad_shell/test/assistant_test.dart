import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_shell/nomad_shell.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'shell_test.dart' show FakeDevice, FakeLocation;

final t = DateTime(2026, 10, 10, 14, 10);

class FakeWake implements WakeWord {
  @override
  final ValueNotifier<bool> enabled = ValueNotifier(true);
  final StreamController<void> said = StreamController.broadcast();
  bool running = false;

  @override
  Stream<void> get heard => said.stream;

  @override
  Future<void> start() async => running = true;

  @override
  Future<void> stop() async => running = false;
}

NomadModule _tab(String id, {AssistantEntry? assistant, List<AssistantTool> tools = const []}) => NomadModule(
  id: id,
  navigation: NavDestination(
    label: (_) => id,
    shortLabel: (_) => id,
    icon: const NomadIcon(NomadGlyphs.events),
    routePath: '/$id',
    rootBuilder: (_) => Material(child: Center(child: Text('$id root'))),
    order: 0,
  ),
  assistant: assistant,
  assistantTools: tools,
);

void main() {
  late List<(bool listen, ShellHost? host)> opened;
  late FakeWake wake;

  Future<void> pump(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(360 * 3, 760 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    opened = [];
    wake = FakeWake();
    final entry = AssistantEntry(
      name: 'Uncle Iroh',
      open: (context, {listen = false}) => opened.add((listen, ShellHost.maybeOf(context))),
      wakeWord: wake,
    );
    await tester.pumpWidget(
      NomadApp(
        modules: [
          _tab('bookings'),
          _tab(
            'care',
            assistant: entry,
            tools: [
              AssistantTool(name: 'care_ping', description: 'test', run: (_, _) async => const AssistantResult('pong')),
            ],
          ),
        ],
        services: ShellServices(device: FakeDevice(), location: FakeLocation(), clock: () => t),
        storage: MemoryKeyValueStore(),
        themeMode: ThemeMode.dark,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the assistant key: tap opens, long-press opens listening, with the shell as host', (tester) async {
    await pump(tester);
    final key = find.bySemanticsLabel('Ask Uncle Iroh');
    expect(key, findsOneWidget);
    await tester.tap(key);
    await tester.longPress(key);
    expect(opened.map((o) => o.$1), [false, true]);
    expect(opened.first.$2, isNotNull, reason: 'opened from inside the shell, so it gets the tools');
  });

  testWidgets('tools: the shell\'s own plus only modules that opted in', (tester) async {
    await pump(tester);
    await tester.tap(find.bySemanticsLabel('Ask Uncle Iroh'));
    final names = opened.single.$2!.assistantTools.map((t) => t.name).toList();
    expect(
      names,
      containsAll(['journey_add_stop', 'journey_list_stops', 'kit_list', 'settings_set_theme', 'app_open']),
    );
    expect(names, contains('care_ping'));
    expect(names.where((n) => n.startsWith('bookings')), isEmpty, reason: 'bookings registered nothing');
  });

  testWidgets('journey tools add and list the person\'s own stops', (tester) async {
    await pump(tester);
    await tester.tap(find.bySemanticsLabel('Ask Uncle Iroh'));
    final host = opened.single.$2!;
    AssistantTool tool(String n) => host.assistantTools.firstWhere((t) => t.name == n);
    final ctx = AssistantContext(
      session: const NomadSession(userId: 'u', displayName: 'Amina'),
      buildContext: tester.element(find.byType(NomadNavBar)),
      now: t,
    );
    final add = tool('journey_add_stop');
    final args = {'title': 'Dinner at Ramiro', 'city': 'Lisbon', 'date': '2026-10-10', 'start': '20:00'};
    expect(add.confirm!(args), 'Add "Dinner at Ramiro" to your Journey on 2026-10-10 at 20:00?');
    await tester.runAsync(() => add.run(args, ctx));
    await tester.pumpAndSettle();
    final listed = await tester.runAsync(() => tool('journey_list_stops').run({'when': 'today'}, ctx));
    expect(listed!.summary, contains('Dinner at Ramiro · 2026-10-10 · from 20:00 · Lisbon'));
    expect(find.text('Dinner at Ramiro', skipOffstage: false), findsOneWidget, reason: 'the Journey shows it');
  });

  testWidgets('"Hey Iroh": listens with the app in front, opens listening, never in the background', (tester) async {
    await pump(tester);
    expect(wake.running, isTrue);
    wake.said.add(null);
    await tester.pump();
    expect(opened.single.$1, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(wake.running, isFalse, reason: 'never listens in the background');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(wake.running, isTrue);
  });
}
