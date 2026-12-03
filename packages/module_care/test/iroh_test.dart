import 'dart:math';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/iroh/care_tools.dart';
import 'package:module_care/src/iroh/iroh_agent.dart';
import 'package:module_care/src/iroh/iroh_art.dart';
import 'package:module_care/src/iroh/iroh_brain.dart';
import 'package:module_care/src/iroh/iroh_offline.dart';
import 'package:module_care/src/iroh/iroh_screen.dart';
import 'package:module_care/src/iroh/iroh_settings_sheet.dart';
import 'package:module_care/src/iroh/iroh_wake_word.dart';
import 'package:module_care/src/iroh/iroh_widgets.dart';
import 'package:module_care/src/iroh/iroh_wisdom.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

final evening = DateTime(2026, 10, 30, 20, 15);
final t0 = DateTime(2026, 10, 30, 9);
const amina = NomadSession(userId: 'amina', displayName: 'Amina Ben Salah');

Future<CareStore> seeded() async {
  final s = CareStore.inMemory();
  await s.savePlan(
    CarePlan(
      id: 'p',
      userId: 'amina',
      title: 'Asthma attack',
      steps: const ['Sit upright', 'Two puffs of the blue inhaler'],
      updatedAt: t0,
      reviewedAt: t0,
    ),
  );
  await s.saveMedication(Medication(id: 'm', userId: 'amina', name: 'Ventolin', dose: '100 µg', createdAt: t0));
  await s.saveBasics('amina', bloodType: 'O+');
  return s;
}

/// A fake OpenAI-compatible server: answers in order, records requests.
MockClient fakeServer(List<Object> answers, List<Map<String, Object?>> seen) {
  var i = 0;
  return MockClient((req) async {
    seen.add({'auth': req.headers['Authorization'], 'url': '${req.url}', 'body': jsonDecode(req.body)});
    final a = answers[i++];
    if (a is int) return http.Response('{}', a);
    if (a is http.Response) return a;
    if (a is Exception) throw a;
    return http.Response(
      jsonEncode({
        'choices': [
          {'message': a},
        ],
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
}

/// A context for tools that open screens.
Future<BuildContext> hostContext(WidgetTester tester) async {
  late BuildContext ctx;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (c) {
          ctx = c;
          return const SizedBox();
        },
      ),
    ),
  );
  return ctx;
}

void main() {
  group('online brain (OpenAI-compatible)', () {
    test('sends system, history and tools; reads tool calls', () async {
      final seen = <Map<String, Object?>>[];
      final brain = OnlineBrain(
        provider: IrohProvider.groq,
        apiKey: 'k-123',
        client: fakeServer([
          {
            'content': '',
            'tool_calls': [
              {
                'id': 'c1',
                'type': 'function',
                'function': {'name': 'care_log_dose', 'arguments': '{"medicine":"Ventolin"}'},
              },
            ],
          },
        ], seen),
      );
      final tools = careAssistantTools(CareStore.inMemory());
      final r = await brain.next(
        system: 'You are Iroh',
        history: const [PersonSaid('I took my inhaler')],
        tools: tools,
      );
      expect(r.calls.single.name, 'care_log_dose');
      expect(r.calls.single.args, {'medicine': 'Ventolin'});

      final req = seen.single;
      expect(req['url'], 'https://api.groq.com/openai/v1/chat/completions');
      expect(req['auth'], 'Bearer k-123');
      final body = req['body']! as Map<String, Object?>;
      expect(body['model'], 'openai/gpt-oss-120b');
      final messages = body['messages']! as List<Object?>;
      expect((messages.first! as Map)['role'], 'system');
      expect((messages.last! as Map)['content'], 'I took my inhaler');
      expect((body['tools']! as List).length, tools.length);
    });

    test('a rejected tool call (Groq 400 tool_use_failed) is corrected once, with the reason', () async {
      final bodies = <Map<String, Object?>>[];
      var n = 0;
      final rejection = jsonEncode({
        'error': {
          'message': "tool call validation failed: parameters for tool care_add_medicine did not match schema: errors: [additionalProperties 'frequency' not allowed]",
          'type': 'invalid_request_error',
          'code': 'tool_use_failed',
        },
      });
      final brain = OnlineBrain(
        provider: IrohProvider.groq,
        apiKey: 'k',
        client: MockClient((r) async {
          bodies.add(jsonDecode(r.body) as Map<String, Object?>);
          if (n++ == 0) return http.Response(rejection, 400);
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': '',
                    'tool_calls': [
                      {
                        'id': 'c1',
                        'type': 'function',
                        'function': {
                          'name': 'care_add_medicine',
                          'arguments': '{"name":"Ventolin","when":"Twice a day"}',
                        },
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }),
      );
      final r = await brain.next(
        system: 'You are Iroh',
        history: const [PersonSaid('I take Ventolin twice a day')],
        tools: careAssistantTools(CareStore.inMemory()),
      );
      expect(r.calls.single.args, {'name': 'Ventolin', 'when': 'Twice a day'});
      expect(bodies, hasLength(2));
      final note = (bodies.last['messages']! as List).last as Map;
      expect(note['role'], 'system');
      expect('${note['content']}', contains("additionalProperties 'frequency' not allowed"));
    });

    test('rejected twice: offline, saying why', () async {
      final brain = OnlineBrain(
        provider: IrohProvider.groq,
        apiKey: 'k',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': {
                'message': 'tool call validation failed: unknown tool care_add_medication',
                'code': 'tool_use_failed',
              },
            }),
            400,
          ),
        ),
      );
      await expectLater(
        brain.next(system: 's', history: const [PersonSaid('x')], tools: careAssistantTools(CareStore.inMemory())),
        throwsA(
          isA<BrainUnavailable>().having((e) => e.reason, 'reason', contains('unknown tool care_add_medication')),
        ),
      );
    });

    test('a short "retry after" (per-minute limit): waits and tries once more', () async {
      final seen = <Map<String, Object?>>[];
      final brain = OnlineBrain(
        provider: IrohProvider.groq,
        apiKey: 'k',
        client: fakeServer([
          http.Response('{}', 429, headers: {'retry-after': '0.05'}),
          {'content': 'Tea first, then answers.'},
        ], seen),
      );
      final r = await brain.next(system: '', history: const [PersonSaid('hi')], tools: const []);
      expect(r.text, 'Tea first, then answers.');
      expect(seen, hasLength(2));
    });

    test('refused key, limits and no internet become BrainUnavailable', () async {
      Future<BrainUnavailable> failure(Object answer) async {
        final b = OnlineBrain(provider: IrohProvider.gemini, apiKey: 'k', client: fakeServer([answer], []));
        try {
          await b.next(system: '', history: const [PersonSaid('hi')], tools: const []);
        } on BrainUnavailable catch (e) {
          return e;
        }
        throw StateError('expected BrainUnavailable');
      }

      expect((await failure(401)).keyProblem, isTrue);
      expect((await failure(429)).reason, contains('free limit'));
      expect((await failure(const SocketException('down'))).reason, 'No internet connection.');
    });
  });

  group('offline brain', () {
    final brain = OfflineBrain(medicines: () => ['Ventolin'], plans: () => ['Asthma attack'], now: () => evening);
    const all = {
      'care_breathing',
      'care_walk_plan',
      'care_show_doctor_card',
      'care_log_dose',
      'care_set_blood_type',
      'care_add_allergy',
      'care_get_medical_card',
      'journey_add_stop',
      'journey_list_stops',
      'settings_set_theme',
      'kit_list',
      'app_open',
      'profile_get',
    };
    ToolCall? call(String said) => brain.understand(said, all).calls.firstOrNull;

    test('anything serious goes to the SOS key, never a tool', () {
      for (final s in ["I can't breathe", 'my friend fainted', 'chest pain', 'je ne respire pas bien']) {
        final r = brain.understand(s, all);
        expect(r.calls, isEmpty, reason: s);
        expect(r.text, contains('red SOS key'), reason: s);
      }
    });

    test('understands everyday requests', () {
      expect(call('I just took my ventolin')!.args, {'medicine': 'Ventolin'});
      expect(call("j'ai pris ma ventolin")!.name, 'care_log_dose');
      expect(call('my blood type is AB negative')!.args, {'blood_type': 'AB-'});
      expect(call("I'm allergic to penicillin, it's severe")!.args, {'name': 'penicillin', 'severity': 'severe'});
      expect(call('help me calm down')!.name, 'care_breathing');
      expect(call('walk me through my asthma plan')!.args, {'title': 'Asthma attack'});
      expect(call('what is my blood type')!.name, 'care_get_medical_card');
      expect(call("what's next on my journey")!.name, 'journey_list_stops');
      expect(call('dark mode please')!.args, {'mode': 'dark'});
      expect(call('open care')!.args, {'place': 'care'});

      final add = call('add dinner at ramiro tomorrow at 8pm')!;
      expect(add.name, 'journey_add_stop');
      expect(add.args, {'title': 'Dinner at ramiro', 'date': '2026-10-31', 'start': '20:00'});
    });
  });

  group('agent', () {
    test('markdown from an online model becomes plain words', () {
      expect(
        IrohAgent.plainText('Your next stop is **Dinner at Ramiro** tomorrow, at _20:00_.'),
        'Your next stop is Dinner at Ramiro tomorrow, at 20:00.',
      );
      expect(IrohAgent.plainText('## Today\n- Tea at 9\n* Walk at 10'), 'Today\nTea at 9\nWalk at 10');
      expect(IrohAgent.plainText('O_positive stays, 2*3 too'), 'O_positive stays, 2*3 too');
    });

    testWidgets('a change waits for Yes, then runs; the brain then answers', (tester) async {
      final store = await seeded();
      final seen = <Map<String, Object?>>[];
      final brain = OnlineBrain(
        provider: IrohProvider.gemini,
        apiKey: 'k',
        client: fakeServer([
          {
            'content': '',
            'tool_calls': [
              {
                'id': 'c1',
                'function': {'name': 'care_add_allergy', 'arguments': '{"name":"peanuts","severity":"severe"}'},
              },
            ],
          },
          {'content': 'Noted. Peanuts are on your card now.'},
        ], seen),
      );
      final ctx = await hostContext(tester);
      final agent = IrohAgent(
        tools: careAssistantTools(store),
        offline: OfflineBrain(medicines: () => [], plans: () => [], now: () => evening),
        online: () => brain,
        session: amina,
        contextOf: () => ctx,
        now: () => evening,
      );
      final done = agent.say("I'm allergic to peanuts, badly");
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      final q = agent.items.whereType<Question>().single;
      expect(q.text, 'Add Peanuts (severe) to your allergies?');
      expect(store.recordFor('amina').allergies, isEmpty, reason: 'nothing changes before Yes');

      agent.answer(q, true);
      await tester.runAsync(() => done);
      expect(store.recordFor('amina').allergies.single.line, 'Peanuts (severe)');
      expect((agent.items.last as SaidByIroh).text, 'Noted. Peanuts are on your card now.');
      expect((agent.items.last as SaidByIroh).generated, isTrue, reason: 'labelled: AI, not medical advice');
      // The second request carried the tool's result back to the model.
      final second = (seen.last['body']! as Map)['messages']! as List;
      expect(second.whereType<Map<String, Object?>>().where((m) => m['role'] == 'tool'), hasLength(1));
    });

    testWidgets('no internet: falls back to the offline mind, and says so once', (tester) async {
      final store = await seeded();
      final brain = OnlineBrain(
        provider: IrohProvider.gemini,
        apiKey: 'k',
        client: fakeServer([const SocketException('down'), const SocketException('down')], []),
      );
      final ctx = await hostContext(tester);
      final agent = IrohAgent(
        tools: careAssistantTools(store),
        offline: OfflineBrain(medicines: () => ['Ventolin'], plans: () => [], now: () => evening),
        online: () => brain,
        session: amina,
        contextOf: () => ctx,
        now: () => evening,
      );
      await tester.runAsync(() => agent.say('what is my blood type'));
      expect(agent.offlineNow, isTrue);
      expect(agent.items.whereType<Aside>().single.text, contains('offline mind'));
      expect((agent.items.last as SaidByIroh).text, 'Blood type: O+');
    });
  });

  test('a quote from the show: word for word, no repeat until all were given; asked for offline too', () {
    final wisdom = IrohWisdom(random: Random(1));
    final given = {for (var i = 0; i < IrohWisdom.fromTheShow.length; i++) wisdom.quote()};
    expect(given, IrohWisdom.fromTheShow.map((q) => q.text).toSet());
    expect(IrohWisdom.fromTheShow.where((q) => q.comfort).map((q) => q.text), contains(wisdom.quote(comfort: true)));
    final brain = OfflineBrain(medicines: () => [], plans: () => [], now: () => evening);
    expect(brain.understand('give me a quote', {'iroh_wisdom'}).calls.single.args, {'kind': 'quote'});
    expect(brain.understand('a word of wisdom', {'iroh_wisdom'}).calls.single.args, isEmpty);
  });

  test('a long reply is said whole, a few sentences at a time; nothing is dropped', () {
    final long = List.generate(
      12,
      (i) => 'This is sentence number ${i + 1} of a rather long answer from him.',
    ).join(' ');
    final pieces = speechChunks(long);
    expect(pieces.length, greaterThan(2));
    expect(pieces.every((p) => p.length <= 240), isTrue);
    expect(pieces.join(' '), long, reason: 'the old voice stopped at 420 characters');
    expect(speechChunks('Short.'), ['Short.']);
    expect(speechChunks('   '), isEmpty);
    // One endless sentence is still cut where a breath would be.
    final endless = List.filled(60, 'word').join(' ');
    expect(speechChunks(endless).join(' '), endless);
    expect(speechChunks(endless).every((p) => p.length <= 240), isTrue);
  });

  test('the queue reads in order; a new reply or silence stops the one being read', () async {
    final voice = _SlowVoice();
    final queue = SpeechQueue(voice);
    final long = List.generate(
      8,
      (i) => 'Sentence ${i + 1} is here, and it is long enough to fill some room.',
    ).join(' ');
    expect(await queue.say(long), isTrue);
    expect(voice.said.join(' '), long);

    voice.said.clear();
    final first = queue.say(long);
    await Future<void>.delayed(const Duration(milliseconds: 7));
    final second = queue.say('Something new.');
    expect(await first, isFalse, reason: 'interrupted');
    expect(await second, isTrue);
    expect(voice.said.last, 'Something new.');
    expect(voice.said.length, lessThan(speechChunks(long).length + 1));
  });

  testWidgets('he says his greeting aloud when he opens (not when opened to listen)', (tester) async {
    final store = await seeded();
    final settings = IrohSettings(MemoryKeyValueStore());
    Future<_Voice> open({required bool listen}) async {
      final voice = _Voice();
      await tester.pumpWidget(
        MaterialApp(
          theme: NomadTheme.light(),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(390, 844), disableAnimations: true),
            child: IrohScreen(
              key: UniqueKey(),
              store: store,
              settings: settings,
              session: amina,
              clock: () => evening,
              voice: voice,
              listen: listen,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return voice;
    }

    expect((await open(listen: false)).said.first, startsWith('Good evening, Amina.'));
    // Opened by "Hey Iroh": he still greets, and only listens once he has finished.
    final byVoice = await open(listen: true);
    expect(byVoice.said.first, startsWith('Good evening, Amina.'));
    expect(byVoice.events.first, 'speak', reason: 'the microphone would hear him otherwise');
    settings.voice = false;
    expect((await open(listen: false)).said, isEmpty, reason: 'muted');
  });

  testWidgets('screen: offline conversation, a change with Yes, and the right picture', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = await seeded();
    final settings = IrohSettings(MemoryKeyValueStore());
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.dark(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), disableAnimations: true),
          child: IrohScreen(store: store, settings: settings, session: amina, clock: () => evening, room: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Good evening, Amina.'), findsOneWidget);
    expect(find.text('OFFLINE  ⇄'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'I took my Ventolin');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(find.text('Note that you took Ventolin now?'), findsOneWidget);
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Noted: Ventolin taken at 20:15.'), findsWidgets);
    expect(store.lastTaken('m'), evening);
    final stage = tester.widget<IrohArtImage>(find.byType(IrohArtImage));
    expect(stage.art, IrohArt.tea, reason: 'medicines: Iroh with his tea');
  });

  test('"Hey Iroh" keywords use only tokens the bundled model knows', () {
    final vocab = {
      for (final line in File('assets/kws/tokens.txt').readAsLinesSync())
        if (line.trim().isNotEmpty) line.split(' ').first,
    };
    for (final line in IrohWakeWord.keywords.split(String.fromCharCode(10))) {
      final tokens = line.split(' ').where((t) => !t.startsWith(':') && !t.startsWith('#') && !t.startsWith('@'));
      expect(tokens.where((t) => !vocab.contains(t)), isEmpty, reason: line);
    }
  });

  group('panel and tea room', () {
    Future<(_Music, IrohSettings)> open(WidgetTester tester, CareStore store) async {
      tester.view
        ..physicalSize = const Size(390 * 3, 844 * 3)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final music = _Music();
      final settings = IrohSettings(MemoryKeyValueStore());
      await tester.pumpWidget(
        MaterialApp(
          theme: NomadTheme.light(),
          // Around the navigator, so the routes Iroh opens get it too.
          builder: (context, child) => MediaQuery(
            data: const MediaQueryData(size: Size(390, 844), disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showIroh(
                  context,
                  builder: (_) =>
                      IrohScreen(store: store, settings: settings, session: amina, music: music, clock: () => evening),
                ),
                child: const Text('The screen behind'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('The screen behind'));
      await tester.pumpAndSettle();
      return (music, settings);
    }

    testWidgets('the panel opens over the screen with a thought; music only in the tea room', (tester) async {
      final store = await seeded();
      final (music, settings) = await open(tester, store);
      // The panel: the screen behind is still there, no portrait, no music.
      expect(find.text('The screen behind'), findsOneWidget);
      expect(find.byType(IrohStage), findsNothing);
      expect(find.textContaining('Good evening, Amina.'), findsOneWidget);
      expect(find.textContaining('“'), findsOneWidget, reason: 'he opens with a thought');
      expect(settings.recentSayings, hasLength(1));
      expect(music.volumes.where((v) => v > 0), isEmpty);

      // Up to the tea room: his portrait, and quiet music.
      await tester.tap(find.bySemanticsLabel("Open Iroh's tea room"));
      await tester.pumpAndSettle();
      expect(find.byType(IrohStage), findsOneWidget);
      expect(music.volumes.last, closeTo(0.10, 0.001));

      // Turned off in his settings: silence at once.
      settings.music = false;
      await tester.pump();
      expect(music.volumes.last, 0);
      settings.music = true;
      await tester.pump();
      expect(music.volumes.last, greaterThan(0));

      // Closing settles the music away.
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(IrohScreen), findsNothing);
      expect(music.volumes.last, 0);
    });

    testWidgets('pulling the panel down closes it', (tester) async {
      final store = await seeded();
      await open(tester, store);
      await tester.drag(find.text('Uncle Iroh'), const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(find.byType(IrohScreen), findsNothing);
      expect(find.text('The screen behind'), findsOneWidget);
    });

    testWidgets('"a word of wisdom", offline: one of his sayings', (tester) async {
      final store = await seeded();
      await open(tester, store);
      final before = find.textContaining('“').evaluate().length;
      await tester.enterText(find.byType(TextField), 'A word of wisdom, please');
      await tester.tap(find.text('Send'));
      await tester.pumpAndSettle();
      final said = IrohWisdom.sayings.map((s) => s.text).toSet();
      final bubbles = tester.widgetList<NomadText>(find.byType(NomadText)).map((t) => t.data).toSet();
      expect(bubbles.intersection(said), isNotEmpty);
      expect(before, 1);
    });
  });

  group('wisdom', () {
    final night = DateTime(2026, 11, 2, 23, 40);
    final noon = DateTime(2026, 11, 2, 12);
    Set<IrohTopic> about(String text) => IrohWisdom.sayings.firstWhere((s) => s.text == text).about;
    String pick(IrohMoment m) => IrohWisdom(random: Random(1)).pick(m).text;

    test('fits the moment: Care, the last day, late at night, feeling low', () {
      expect(about(pick(IrohMoment(now: noon, place: 'care'))), contains(IrohTopic.care));
      final lastDay = JourneySnapshot(
        state: JourneyState.travelling,
        start: DateTime(2026, 10, 30),
        end: DateTime(2026, 11, 3),
      );
      expect(about(pick(IrohMoment(now: noon, place: 'journey', journey: lastDay))), contains(IrohTopic.lastDay));
      expect(about(pick(IrohMoment(now: night, place: 'bookings'))), contains(IrohTopic.lateNight));
      expect(about(pick(IrohMoment(now: noon, upset: true))), contains(IrohTopic.comfort));
    });

    test('a saying about the night or the morning only comes at that hour', () {
      final w = IrohWisdom(random: Random(3));
      final preparing = JourneySnapshot(state: JourneyState.preparing, start: DateTime(2026, 11, 3));
      for (var i = 0; i < 40; i++) {
        final topics = w.pick(IrohMoment(now: noon, place: 'journey', journey: preparing)).about;
        expect(topics, isNot(contains(IrohTopic.lateNight)));
        expect(topics, isNot(contains(IrohTopic.morning)));
      }
    });

    test('never repeats one of his last twelve', () {
      final w = IrohWisdom(random: Random(7));
      final moment = IrohMoment(now: noon);
      final given = [for (var i = 0; i < IrohWisdom.remember + 1; i++) w.pick(moment).text];
      expect(given.toSet(), hasLength(given.length));
      expect(w.recent, hasLength(IrohWisdom.remember));
    });

    test('offline, feelings and wisdom go to his sayings; a lost passport does not', () {
      final brain = OfflineBrain(medicines: () => [], plans: () => [], now: () => noon);
      String? tool(String said) => brain.understand(said, {'iroh_wisdom', 'care_breathing'}).calls.firstOrNull?.name;
      expect(tool('give me some advice'), 'iroh_wisdom');
      expect(tool('I feel lost today'), 'iroh_wisdom');
      expect(tool('je suis fatigué'), 'iroh_wisdom');
      expect(tool('I lost my passport'), isNot('iroh_wisdom'));
    });

    test('every saying is short, ends like a sentence, and none is repeated', () {
      final texts = IrohWisdom.sayings.map((s) => s.text).toList();
      expect(texts.toSet(), hasLength(texts.length));
      for (final t in texts) {
        expect(t.length, lessThan(110), reason: t);
        expect(t, endsWith('.'), reason: t);
      }
    });
  });

  testWidgets('settings: keys only from the build; no key or model fields; old typed keys erased', (tester) async {
    final kv = MemoryKeyValueStore();
    await kv.write('iroh.key.groq', 'typed-by-hand');
    await kv.write('iroh.model.groq', 'some-model');
    await kv.write('iroh.provider', 'gemini');
    final settings = IrohSettings(kv, keys: {IrohProvider.groq: 'built-in', IrohProvider.gemini: ''});
    expect(kv.read('iroh.key.groq'), isNull);
    expect(kv.read('iroh.model.groq'), isNull);
    expect(settings.providers, [IrohProvider.groq]);
    expect(settings.provider, IrohProvider.groq, reason: 'Gemini was chosen, but the app has no key for it');

    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Scaffold(
          body: IrohSettingsSheet(settings: settings, userId: 'u'),
        ),
      ),
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Online brain'.toUpperCase()), findsNothing, reason: 'one provider: nothing to choose');
    expect(find.text('Send my questions online'), findsOneWidget);
  });
}

class _Music implements IrohMusic {
  final volumes = <double>[];

  @override
  Future<bool> get available async => true;

  @override
  Future<void> fadeTo(double volume, {bool now = false}) async => volumes.add(volume);

  @override
  Future<void> dispose() async {}
}

/// A voice that only remembers what it was asked to say.
class _Voice extends SilentVoice {
  final said = <String>[];

  /// 'speak' and 'listen', in the order they happened.
  final events = <String>[];

  @override
  Future<void> speak(String text) async {
    events.add('speak');
    said.add(text);
  }

  @override
  Future<bool> prepare() async => true;

  @override
  Future<void> listen({required ValueChanged<String> onWords, required ValueChanged<String> onDone}) async {
    events.add('listen');
    onDone('');
  }
}

/// Says each piece only after a moment, and can be told to stop.
class _SlowVoice extends SilentVoice {
  final said = <String>[];
  final warmed = <String>[];

  @override
  Future<void> speak(String text) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    said.add(text);
  }
}
