import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_feedback/module_feedback.dart';
import 'package:module_feedback/src/feedback_widgets.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'feedback_speech_test.dart' show FakeSpeaker;

/// A recogniser the test talks through: [say] streams words, [pause] ends.
class FakeDictation implements FeedbackDictation {
  final _listening = ValueNotifier<String?>(null);
  ValueChanged<String>? _onWords;
  void Function(String?, String?)? _onDone;
  String _heard = '';
  final started = <String>[];

  @override
  ValueListenable<String?> get listening => _listening;

  @override
  Future<void> listen(
    String id, {
    required ValueChanged<String> onWords,
    required void Function(String? words, String? problem) onDone,
  }) async {
    started.add(id);
    _heard = '';
    _onWords = onWords;
    _onDone = onDone;
    _listening.value = id;
  }

  void say(String words) {
    _heard = words;
    _onWords?.call(words);
  }

  /// The person stops talking: the final words are delivered.
  void pause() => _end(_heard.isEmpty ? null : _heard, _heard.isEmpty ? 'Didn’t catch that.' : null);

  void _end(String? words, String? problem) {
    final done = _onDone;
    _onDone = null;
    _listening.value = null;
    done?.call(words, problem);
  }

  @override
  Future<void> stop() async => _end(_heard.isEmpty ? null : _heard, null);

  @override
  void dispose() => _listening.dispose();
}

Widget _field(TextEditingController controller, {FeedbackDictation? dictation, FeedbackSpeaker? speaker}) =>
    MaterialApp(
      theme: NomadTheme.light(),
      home: FeedbackSpeech(
        speaker: speaker,
        dictation: dictation,
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FeedbackField(label: 'Comment', controller: controller, maxLines: 4, dictationId: 'comment'),
          ),
        ),
      ),
    );

void main() {
  testWidgets('dictating fills the field live, after what was typed, and stops on tap', (tester) async {
    final dictation = FakeDictation();
    final speaker = FakeSpeaker();
    final controller = TextEditingController(text: 'Great location.');
    addTearDown(controller.dispose);
    await tester.pumpWidget(_field(controller, dictation: dictation, speaker: speaker));

    expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);
    expect(find.byTooltip('Dictate comment'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dictate-comment')));
    await tester.pump();
    expect(dictation.started, ['comment']);
    expect(speaker.stops, 1, reason: 'reading aloud stops so the microphone doesn’t hear it');
    expect(find.byTooltip('Stop dictating'), findsOneWidget);

    // Words appear while speaking; a new sentence starts with a capital.
    dictation.say('the breakfast');
    await tester.pump();
    expect(controller.text, 'Great location. The breakfast');
    dictation.say('the breakfast was cold');
    await tester.pump();
    expect(controller.text, 'Great location. The breakfast was cold');

    await tester.tap(find.byKey(const Key('dictate-comment')));
    await tester.pump();
    expect(controller.text, 'Great location. The breakfast was cold');
    expect(controller.selection.baseOffset, controller.text.length, reason: 'the cursor ends after the dictated words');
    expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);

    // Mid-sentence, words continue the sentence.
    controller.text = 'Staff were friendly and';
    await tester.tap(find.byKey(const Key('dictate-comment')));
    await tester.pump();
    dictation.say('helpful');
    dictation.pause();
    await tester.pump();
    expect(controller.text, 'Staff were friendly and helpful');
  });

  testWidgets('nothing heard keeps the text and explains', (tester) async {
    final dictation = FakeDictation();
    final controller = TextEditingController(text: 'Typed');
    addTearDown(controller.dispose);
    await tester.pumpWidget(_field(controller, dictation: dictation));
    await tester.tap(find.byKey(const Key('dictate-comment')));
    await tester.pump();
    dictation.pause();
    await tester.pump();
    expect(controller.text, 'Typed');
    expect(find.text('Didn’t catch that.'), findsOneWidget);
  });

  testWidgets('without dictation there is no microphone', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_field(controller));
    expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
  });

  testWidgets('a complaint can be dictated in the complaint form and is submitted as said', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final dictation = FakeDictation();
    final store = TravelDataStore();
    final repository = InMemoryFeedbackRepository();
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'traveler-1', displayName: 'Amina'));
    addTearDown(store.dispose);
    addTearDown(repository.dispose);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      TravelDataScope(
        store: store,
        child: MaterialApp(
          theme: NomadTheme.light(),
          home: FeedbackSupportHome(
            session: session,
            repository: repository,
            permissions: const DenyFeedbackStaffAccess(),
            dictation: dictation,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(TabBar).first, matching: find.text('Complaints')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit a complaint'));
    await tester.pumpAndSettle();

    // The form is a sheet (a new route): its fields still have microphones.
    for (final (field, words) in [
      ('complaint-title', 'pack information was unclear'),
      ('complaint-description', 'the included visits did not match the trip'),
    ]) {
      await tester.ensureVisible(find.byKey(Key('dictate-$field')));
      await tester.tap(find.byKey(Key('dictate-$field')));
      await tester.pump();
      dictation.say(words);
      dictation.pause();
      await tester.pump();
    }
    final send = find.text('Send complaint');
    await tester.scrollUntilVisible(send, 250, scrollable: find.byType(Scrollable).last);
    await tester.tap(send);
    await tester.pumpAndSettle();

    final complaint = (await repository.complaintsByUser('traveler-1')).single;
    expect(complaint.title, 'Pack information was unclear');
    expect(complaint.description, 'The included visits did not match the trip');
  });

  testWidgets('a start the phone refuses silently is retried; a stray stop before listening is ignored', (
    tester,
  ) async {
    const channel = MethodChannel('plugin.csdcorp.com/speech_to_text');
    final calls = <String>[];
    var listens = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'initialize' => true,
        // The plugin thinks an old session is still open: the first start is refused, silently.
        'listen' => ++listens > 1,
        _ => null,
      };
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    Future<void> phone(String method, Object? arguments) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    String words(String text, {bool done = false}) =>
        '{"alternates":[{"recognizedWords":"$text","confidence":0.9}],"resultType":${done ? 2 : 0}}';

    // Its own recogniser instance, so the shared one stays untouched for other tests.
    final dictation = DeviceFeedbackDictation(
      speech: SpeechToText.withMethodChannel(),
      microphone: MicrophoneArbiter(),
    );
    addTearDown(dictation.dispose);
    final heard = <String>[];
    (String?, String?)? outcome;
    unawaited(dictation.listen('comment', onWords: heard.add, onDone: (w, p) => outcome = (w, p)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, containsAllInOrder(['cancel', 'listen']), reason: 'a stuck session is reset before starting');

    // The old session's late stop: not this dictation's end.
    await phone('notifyStatus', 'notListening');
    expect(outcome, isNull);
    expect(dictation.listening.value, 'comment');

    // Nothing started: the watchdog resets and tries again, and this time it listens.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
    expect(listens, 2);
    await phone('notifyStatus', 'listening');
    await phone('textRecognition', words('clean room'));
    await phone('textRecognition', words('clean room and friendly staff', done: true));
    expect(heard.last, 'clean room and friendly staff');
    expect(outcome, ('clean room and friendly staff', null));
    expect(dictation.listening.value, isNull);
    // The plugin's own pause and final-result timers run out.
    await tester.pump(const Duration(seconds: 5));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('notifyStatus', 'done')),
      (_) {},
    );
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('when the phone never starts listening, the person is told', (tester) async {
    const channel = MethodChannel('plugin.csdcorp.com/speech_to_text');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'initialize' ? true : (call.method == 'listen' ? false : null),
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    // Its own recogniser instance, so the shared one stays untouched for other tests.
    final dictation = DeviceFeedbackDictation(
      speech: SpeechToText.withMethodChannel(),
      microphone: MicrophoneArbiter(),
    );
    addTearDown(dictation.dispose);
    (String?, String?)? outcome;
    unawaited(dictation.listen('comment', onWords: (_) {}, onDone: (w, p) => outcome = (w, p)));
    await tester.pump(const Duration(seconds: 8));
    expect(outcome?.$1, isNull);
    expect(outcome?.$2, contains('microphone didn’t start'));
    expect(dictation.listening.value, isNull);
  });

  testWidgets('the phone recogniser takes the microphone from the wake word first and gives it back', (tester) async {
    final events = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugin.csdcorp.com/speech_to_text'),
      (call) async {
        events.add('recogniser ${call.method}');
        return call.method == 'initialize' ? false : null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugin.csdcorp.com/speech_to_text'),
        null,
      ),
    );
    final microphone = MicrophoneArbiter()
      ..addYielder((needed) async => events.add(needed ? 'wake word off' : 'wake word on'));
    final dictation = DeviceFeedbackDictation(microphone: microphone);
    addTearDown(dictation.dispose);

    await dictation.listen('x', onWords: (_) {}, onDone: (_, _) {});
    await tester.pump();
    expect(events.first, 'wake word off', reason: 'the microphone is free before the recogniser starts');
    expect(events, contains('recogniser initialize'));
    expect(events.last, 'wake word on', reason: 'the wake word comes back afterwards');
    expect(microphone.busy, isFalse);
  });

  testWidgets('the phone recogniser: unavailable is explained once and Care’s callbacks are left alone', (
    tester,
  ) async {
    // The phone answers that recognition isn't available (no recogniser / microphone refused).
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugin.csdcorp.com/speech_to_text'),
      (call) async => call.method == 'initialize' ? false : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugin.csdcorp.com/speech_to_text'),
        null,
      ),
    );
    final speech = SpeechToText();
    void care(String status) {}
    speech.statusListener = care;
    addTearDown(() => speech.statusListener = null);

    final dictation = DeviceFeedbackDictation();
    addTearDown(dictation.dispose);
    final outcomes = <(String?, String?)>[];
    await dictation.listen('x', onWords: (_) {}, onDone: (words, problem) => outcomes.add((words, problem)));

    expect(outcomes, hasLength(1));
    expect(outcomes.single.$1, isNull);
    expect(outcomes.single.$2, contains('isn’t available'));
    expect(speech.errorListener, isNull);
    expect(dictation.listening.value, isNull);
    expect(speech.statusListener, same(care));
  });
}
