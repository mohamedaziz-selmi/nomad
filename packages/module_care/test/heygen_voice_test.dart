import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:module_care/module_care.dart';

/// A voice that only remembers what it was asked to say.
class _Other extends SilentVoice {
  final said = <String>[];

  @override
  Future<void> speak(String text) async => said.add(text);
}

/// A fake HeyGen: no credits are spent in tests.
void main() {
  late Directory cache;
  setUp(() async => cache = await Directory.systemTemp.createTemp('iroh_heygen_test'));
  tearDown(() async => cache.delete(recursive: true));

  final mp3 = Uint8List.fromList(List.filled(600, 7));

  HeygenVoice voice(
    _Other other,
    List<http.Request> asked,
    List<String> played, {
    int Function(String model)? status,
  }) => HeygenVoice(
    fallback: other,
    apiKey: 'test-key',
    voiceId: 'v1',
    cache: cache,
    client: MockClient((r) async {
      asked.add(r);
      if (r.method == 'GET') return http.Response.bytes(mp3, 200);
      final model = (jsonDecode(r.body) as Map)['model'] as String;
      final code = status?.call(model) ?? 200;
      return code == 200
          ? http.Response(
              jsonEncode({
                'data': {'audio_url': 'https://files.heygen.ai/x.mp3', 'duration': 1.2},
              }),
              200,
            )
          : http.Response('{"error":{"code":"nope"}}', code);
    }),
    play: (path) async => played.add(path),
    stop: () async {},
  );

  test('asks HeyGen in the documented shape, plays it, and replays a repeat from the phone', () async {
    final asked = <http.Request>[], played = <String>[];
    final other = _Other();
    final v = voice(other, asked, played);
    await v.speak('Breathe in.');
    final post = asked.first;
    expect(post.url.toString(), 'https://api.heygen.com/v3/models/audio/tts');
    expect(post.headers['X-Api-Key'], 'test-key');
    expect(jsonDecode(post.body), {
      'model': 'heygen-voice-1-turbo-free',
      'voice_id': 'v1',
      'text': 'Breathe in.',
      'output_format': {'encoding': 'mp3', 'sample_rate_hertz': 24000},
    });
    expect(asked.last.url.toString(), 'https://files.heygen.ai/x.mp3');
    expect(played, hasLength(1));
    expect(other.said, isEmpty);

    await v.speak('Breathe in.');
    expect(asked, hasLength(2), reason: 'said before: nothing asked again');
    expect(played, hasLength(2));
  });

  test('the free model refused (a professional clone): the paid one is tried, and kept', () async {
    final asked = <http.Request>[], played = <String>[];
    final v = voice(_Other(), asked, played, status: (m) => m.endsWith('free') ? 403 : 200);
    await v.speak('Hold.');
    await v.speak('Well done.');
    final models = [
      for (final r in asked)
        if (r.method == 'POST') (jsonDecode(r.body) as Map)['model'],
    ];
    expect(models, ['heygen-voice-1-turbo-free', 'heygen-voice-1', 'heygen-voice-1']);
    expect(played, hasLength(2));
  });

  test('HeyGen fails: he says why and the other voice speaks; no key: straight to it', () async {
    final asked = <http.Request>[], played = <String>[];
    final other = _Other();
    final v = voice(other, asked, played, status: (_) => 402);
    await v.speak('Tea first.');
    expect(v.trouble.value, 'HeyGen credits or limit reached.');
    expect(other.said, ['Tea first.']);
    expect(played, isEmpty);

    final none = HeygenVoice(fallback: other, apiKey: '', cache: cache, play: (_) async {}, stop: () async {});
    await none.speak('Hello.');
    expect(other.said.last, 'Hello.');
  });

  test('lines fetched ahead play without asking again', () async {
    final asked = <http.Request>[], played = <String>[];
    final v = voice(_Other(), asked, played);
    await v.warm(['Breathe in.', 'Hold.']);
    expect(played, isEmpty);
    final before = asked.length;
    await v.speak('Hold.');
    expect(asked, hasLength(before));
    expect(played, hasLength(1));
  });
}
