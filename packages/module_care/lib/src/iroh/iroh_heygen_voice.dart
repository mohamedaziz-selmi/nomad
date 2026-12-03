import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'iroh_gradium_voice.dart';
import 'iroh_voice.dart';

/// Iroh speaking in the voice made on HeyGen (HeyGen Voice, audio only: no
/// avatar, no video). When HeyGen can't (no key, no internet, out of credits)
/// the [fallback] speaks instead: his Gradium voice, then the phone's own.
/// Listening is always the fallback's.
///
/// Like [GradiumVoice], every sentence he has said once is kept on the phone
/// and replayed for free, and a reply is cut at [GradiumVoice.maxChars].
class HeygenVoice implements IrohVoice, WarmableVoice {
  HeygenVoice({
    required this.fallback,
    String? apiKey,
    String? voiceId,
    http.Client? client,
    Future<void> Function(String path)? play,
    Future<void> Function()? stop,
    Directory? cache,
  }) : _key = apiKey ?? const String.fromEnvironment('IROH_HEYGEN_KEY'),
       _voiceId = voiceId ?? _builtVoice,
       _client = client ?? http.Client(),
       _play = play ?? _channelPlay,
       _stopPlaying = stop ?? _channelStop,
       _cacheDir = cache {
    // The fallback's own trouble (Gradium's) is his too.
    fallback.trouble.addListener(() {
      if (fallback.trouble.value case final t?) _trouble.value = t;
    });
  }

  final IrohVoice fallback;
  final String _key;
  final String _voiceId;
  final http.Client _client;
  final Future<void> Function(String path) _play;
  final Future<void> Function() _stopPlaying;
  final Directory? _cacheDir;

  static const endpoint = 'https://api.heygen.com/v3/models/audio/tts';

  /// How long a sentence may take to arrive before the fallback says it.
  static const patience = Duration(seconds: 9);

  /// The voice made for NOMAD; another one can be set at build time.
  static const _builtVoice = String.fromEnvironment(
    'IROH_HEYGEN_VOICE',
    defaultValue: 'e5031744b52745c48ebdd3ba4bb95b13',
  );

  /// Tried in order: the free model first (instant voices, free while HeyGen
  /// offers it), then the paid one (needed for a professional clone). The one
  /// that worked is used from then on.
  static const models = ['heygen-voice-1-turbo-free', 'heygen-voice-1'];
  int _model = 0;

  static const _keep = 120;

  static const _channel = MethodChannel('nomad/voice');
  static Future<void> _channelPlay(String path) => _channel.invokeMethod<void>('play', {'path': path});
  static Future<void> _channelStop() => _channel.invokeMethod<void>('stop');

  final ValueNotifier<bool> _speaking = ValueNotifier(false);
  final ValueNotifier<String?> _trouble = ValueNotifier(null);
  int _turn = 0;

  bool get hasKey => _key.isNotEmpty;

  @override
  bool get available => fallback.available;
  @override
  Future<bool> prepare() => fallback.prepare();
  @override
  Future<void> listen({required ValueChanged<String> onWords, required ValueChanged<String> onDone}) =>
      fallback.listen(onWords: onWords, onDone: onDone);
  @override
  Future<void> stopListening() => fallback.stopListening();
  @override
  bool get listening => fallback.listening;
  @override
  ValueListenable<double> get level => fallback.level;

  @override
  ValueListenable<bool> get speaking => _speaking;

  @override
  ValueListenable<String?> get trouble => _trouble;

  @override
  Future<void> speak(String text) async {
    final said = GradiumVoice.clip(text);
    if (said.isEmpty) return;
    await silence();
    final turn = _turn;
    if (!hasKey) return _withFallback(said, turn);
    try {
      // A slow network must not leave him silent: past [patience], the next voice speaks.
      final file = await _audioFor(said).timeout(patience);
      if (turn != _turn) return;
      _speaking.value = true;
      await _play(file.path);
    } catch (e) {
      debugPrint('HeyGen voice unavailable: $e');
      _trouble.value = _explain(e);
      if (turn == _turn) await _withFallback(said, turn);
    } finally {
      if (turn == _turn) _speaking.value = false;
    }
  }

  /// The fallback speaks; his "speaking" follows it.
  Future<void> _withFallback(String said, int turn) async {
    void follow() {
      if (turn == _turn) _speaking.value = fallback.speaking.value;
    }

    fallback.speaking.addListener(follow);
    try {
      await fallback.speak(said);
    } finally {
      fallback.speaking.removeListener(follow);
    }
  }

  @override
  Future<void> silence() async {
    _turn++;
    _speaking.value = false;
    try {
      await _stopPlaying();
    } catch (_) {}
    await fallback.silence();
  }

  /// Fetches [lines] he hasn't said yet, quietly: they then play at once.
  @override
  Future<void> warm(Iterable<String> lines) async {
    if (!hasKey) return;
    for (final line in lines) {
      try {
        await _audioFor(GradiumVoice.clip(line));
      } catch (_) {
        // Not now: the line is fetched (or the fallback speaks) when it's said.
        return;
      }
    }
  }

  Future<Directory> _dir() async {
    final d = _cacheDir ?? Directory('${Directory.systemTemp.path}/iroh_voice_heygen');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// The sentence in his voice: from the phone if he said it before, else
  /// from HeyGen (one request for the audio's address, one for the file).
  Future<File> _audioFor(String text) async {
    final dir = await _dir();
    final name = sha1.convert(utf8.encode('$_voiceId\n$text')).toString();
    final file = File('${dir.path}/$name.mp3');
    if (await file.exists() && await file.length() > 256) {
      await file.setLastModified(DateTime.now());
      return file;
    }
    final url = await _generate(text);
    final audio = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (audio.statusCode != 200 || audio.bodyBytes.length <= 256) {
      throw HeygenError(audio.statusCode, 'the audio file could not be downloaded');
    }
    await file.writeAsBytes(audio.bodyBytes, flush: true);
    unawaited(_trim(dir));
    return file;
  }

  Future<String> _generate(String text) async {
    HeygenError? last;
    for (var m = _model; m < models.length; m++) {
      final r = await _client
          .post(
            Uri.parse(endpoint),
            headers: {'X-Api-Key': _key, 'Content-Type': 'application/json'},
            body: jsonEncode({
              'model': models[m],
              'voice_id': _voiceId,
              'text': text,
              'output_format': {'encoding': 'mp3', 'sample_rate_hertz': 24000},
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (r.statusCode == 200) {
        final data = (jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, Object?>)['data'];
        if (data case {'audio_url': final String url} when url.isNotEmpty) {
          _model = m;
          return url;
        }
        throw const HeygenError(200, 'no audio address in the answer');
      }
      last = HeygenError(r.statusCode, r.body);
      // The key or the voice itself is the problem: another model won't help.
      if (r.statusCode == 401 || r.statusCode == 404 || r.statusCode == 409) break;
    }
    throw last ?? const HeygenError(0, 'no model answered');
  }

  Future<void> _trim(Directory dir) async {
    try {
      final files = await dir.list().where((e) => e is File && e.path.endsWith('.mp3')).cast<File>().toList();
      if (files.length <= _keep) return;
      final dated = [for (final f in files) (f, await f.lastModified())]..sort((a, b) => a.$2.compareTo(b.$2));
      for (final (f, _) in dated.take(files.length - _keep)) {
        await f.delete();
      }
    } catch (_) {}
  }

  static String _explain(Object e) => switch (e) {
    HeygenError(status: 401) => 'HeyGen refused the key.',
    HeygenError(status: 403) => 'HeyGen does not allow this voice on this account.',
    HeygenError(status: 404 || 409) => 'HeyGen could not find the voice, or it is not ready.',
    HeygenError(status: 402 || 429) => 'HeyGen credits or limit reached.',
    HeygenError(:final status) => 'HeyGen answered $status.',
    SocketException() || TimeoutException() || http.ClientException() => 'No connection to HeyGen.',
    _ => 'HeyGen could not speak.',
  };
}

class HeygenError implements Exception {
  const HeygenError(this.status, this.body);

  final int status;
  final String body;

  @override
  String toString() => 'HeyGen $status: ${body.length > 200 ? body.substring(0, 200) : body}';
}
