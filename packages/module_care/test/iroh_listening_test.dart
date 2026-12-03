// Iroh's ears on the real speech_to_text plugin code, with the phone's side
// played by the test. Guards the recogniser being shared with Feedback's
// dictation: whoever uses it first, Iroh still hears and finishes.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:speech_to_text/speech_to_text.dart';

const _channel = MethodChannel('plugin.csdcorp.com/speech_to_text');

/// The phone sending a message to the plugin (as Android does).
Future<void> _phone(WidgetTester tester, String method, Object? arguments) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
    (_) {},
  );
}

String _words(String text, {bool done = false}) => jsonEncode({
  'alternates': [
    {'recognizedWords': text, 'confidence': 0.9},
  ],
  // The plugin's ResultType: 0 partial, 2 final.
  'resultType': done ? 2 : 0,
});

void main() {
  late List<String> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'initialize' || 'listen' || 'has_permission' => true,
        _ => null,
      };
    });
    // flutter_tts (Iroh's mouth) answers too.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_tts'),
      (call) async => 1,
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_tts'),
      null,
    );
  });

  Future<void> irohHearsAndFinishes(WidgetTester tester, {required bool onSilence}) async {
    final iroh = DeviceVoice();
    final partial = <String>[];
    String? done;
    await iroh.listen(onWords: partial.add, onDone: (words) => done = words);
    expect(calls, contains('listen'));

    await _phone(tester, 'textRecognition', _words('how much'));
    await _phone(tester, 'textRecognition', _words('how much is a taxi'));
    expect(partial.last, 'how much is a taxi', reason: 'Iroh hears the words as they come');
    expect(done, isNull);

    if (onSilence) {
      // No final result: the recogniser just stops (a pause), as Android reports it.
      // Only the status callback can end Iroh's turn here.
      await _phone(tester, 'notifyStatus', SpeechToText.notListeningStatus);
    } else {
      await _phone(tester, 'textRecognition', _words('how much is a taxi', done: true));
    }
    expect(done, 'how much is a taxi', reason: 'Iroh is handed what was said');
  }

  testWidgets('Iroh hears and finishes when he is the only one using the recogniser', (tester) async {
    await irohHearsAndFinishes(tester, onSilence: true);
  });

  testWidgets('Iroh still finishes on a pause after another feature initialised the recogniser first', (tester) async {
    // What Feedback's dictation does on first use: initialise the shared
    // recogniser without callbacks (which clears any), then listen with its own.
    final shared = SpeechToText();
    expect(await shared.initialize(), isTrue);
    shared
      ..statusListener = (_) {}
      ..errorListener = (_) {};

    // Iroh's turn: the status callback (a pause ends listening) must be his.
    await irohHearsAndFinishes(tester, onSilence: true);
    await irohHearsAndFinishes(tester, onSilence: false);
  });
}
