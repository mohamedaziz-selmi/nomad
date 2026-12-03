import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:module_care/module_care.dart';

/// A fake Gradium: no credits are spent in tests.
void main() {
  late Directory cache;
  setUp(() async => cache = await Directory.systemTemp.createTemp('iroh_voice_test'));
  tearDown(() async => cache.delete(recursive: true));

  final wav = Uint8List.fromList(List.filled(400, 1));

  test('asks Gradium in the documented shape, plays it, and replays a repeat from the phone', () async {
    final asked = <http.Request>[];
    final played = <String>[];
    final phone = _Phone();
    final voice = GradiumVoice(
      phone: phone,
      apiKey: 'test-key',
      voiceId: 'v1',
      cache: cache,
      client: MockClient((r) async {
        asked.add(r);
        return http.Response.bytes(wav, 200, headers: {'content-type': 'audio/wav'});
      }),
      play: (path) async => played.add(path),
      stop: () async {},
    );

    await voice.speak('Tea first. Decisions after.');
    expect(asked, hasLength(1));
    final r = asked.single;
    expect(r.url.toString(), 'https://api.gradium.ai/api/post/speech/tts');
    expect(r.headers['x-api-key'], 'test-key');
    expect(jsonDecode(r.body), {
      'text': 'Tea first. Decisions after.',
      'voice_id': 'v1',
      'output_format': 'wav',
      'only_audio': true,
    });
    expect(played, hasLength(1));
    expect(phone.said, isEmpty);
    expect(voice.speaking.value, isFalse);

    await voice.speak('Tea first. Decisions after.');
    expect(asked, hasLength(1), reason: 'said before: no second request, no credits');
    expect(played, hasLength(2));
  });

  test('when Gradium fails he says why once and speaks with the phone', () async {
    final phone = _Phone();
    final voice = GradiumVoice(
      phone: phone,
      apiKey: 'test-key',
      cache: cache,
      client: MockClient((_) async => http.Response('quota exceeded', 429)),
      play: (_) async => fail('nothing to play'),
      stop: () async {},
    );
    await voice.speak('Hello.');
    expect(phone.said, ['Hello.']);
    expect(voice.trouble.value, 'Gradium credits or limit reached.');
  });

  test('without a key it is the phone voice, with no request at all', () async {
    final phone = _Phone();
    final voice = GradiumVoice(
      phone: phone,
      apiKey: '',
      cache: cache,
      client: MockClient((_) async => fail('no request without a key')),
      stop: () async {},
    );
    await voice.speak('Hello.');
    expect(phone.said, ['Hello.']);
  });

  test("Gradium's streamed WAV gets its real lengths (as it really comes back)", () {
    // RIFF and data sizes are 0xFFFFFFFF, as in a real 48 kHz mono reply.
    final header = BytesBuilder()
      ..add('RIFF'.codeUnits)
      ..add([0xFF, 0xFF, 0xFF, 0xFF])
      ..add('WAVEfmt '.codeUnits)
      ..add([16, 0, 0, 0, 1, 0, 1, 0, 0x80, 0xBB, 0, 0, 0, 0x77, 1, 0, 2, 0, 16, 0])
      ..add('data'.codeUnits)
      ..add([0xFF, 0xFF, 0xFF, 0xFF])
      ..add(List.filled(1000, 0));
    final fixed = GradiumVoice.fixWavSizes(header.toBytes());
    final b = ByteData.sublistView(fixed);
    expect(b.getUint32(4, Endian.little), fixed.length - 8);
    expect(b.getUint32(40, Endian.little), 1000);
  });

  test('long replies are cut at a sentence', () {
    final long = '${'A calm sentence here. ' * 30}End';
    final cut = GradiumVoice.clip(long);
    expect(cut.length, lessThanOrEqualTo(GradiumVoice.maxChars));
    expect(cut, endsWith('.'));
  });

  test('the phone voice speaks French replies in French, the rest in English', () {
    expect(DeviceVoice.looksFrench("C'est l'heure du thé, prenez votre temps."), isTrue);
    expect(DeviceVoice.looksFrench('Your next stop is dinner at Ramiro.'), isFalse);
  });
}

class _Phone implements IrohVoice {
  final said = <String>[];

  @override
  Future<void> speak(String text) async => said.add(text);

  @override
  Future<void> silence() async {}

  @override
  bool get available => true;

  @override
  Future<bool> prepare() async => true;

  @override
  Future<void> listen({required ValueChanged<String> onWords, required ValueChanged<String> onDone}) async {}

  @override
  Future<void> stopListening() async {}

  @override
  bool get listening => false;

  @override
  ValueListenable<double> get level => ValueNotifier(0);

  @override
  ValueListenable<bool> get speaking => ValueNotifier(false);

  @override
  ValueListenable<String?> get trouble => ValueNotifier(null);
}
