import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'iroh_voice.dart';

/// Iroh speaking in his own voice: a voice cloned on Gradium, synthesised
/// online and played on the phone (`nomad/voice`, `IrohVoicePlayer.kt`).
/// Listening, and speaking whenever Gradium can't (no key, no internet, out of
/// credits), stay with the phone's own voice ([phone]).
///
/// Credits are spent carefully: each sentence he has said once is kept on the
/// phone and replayed for free, and a reply is cut at [maxChars].
class GradiumVoice implements IrohVoice, WarmableVoice {
  GradiumVoice({
    required this.phone,
    String? apiKey,
    String? voiceId,
    http.Client? client,
    Future<void> Function(String path)? play,
    Future<void> Function()? stop,
    Directory? cache,
  }) : _key = apiKey ?? const String.fromEnvironment('IROH_GRADIUM_KEY'),
       _voiceId = voiceId ?? _builtVoice,
       _client = client ?? http.Client(),
       _play = play ?? _channelPlay,
       _stopPlaying = stop ?? _channelStop,
       _cacheDir = cache;

  final IrohVoice phone;
  final String _key;
  final String _voiceId;
  final http.Client _client;
  final Future<void> Function(String path) _play;
  final Future<void> Function() _stopPlaying;
  final Directory? _cacheDir;

  static const endpoint = 'https://api.gradium.ai/api/post/speech/tts';

  /// The voice made for NOMAD; another one can be set at build time.
  static const _builtVoice = String.fromEnvironment('IROH_GRADIUM_VOICE', defaultValue: '2KsaLq2HUgTyw1kK');

  /// Long replies are cut here (at a sentence end when possible).
  static const maxChars = 420;

  /// Sentences kept on the phone.
  static const _keep = 80;

  static const _channel = MethodChannel('nomad/voice');
  static Future<void> _channelPlay(String path) => _channel.invokeMethod<void>('play', {'path': path});
  static Future<void> _channelStop() => _channel.invokeMethod<void>('stop');

  final ValueNotifier<bool> _speaking = ValueNotifier(false);
  final ValueNotifier<String?> _trouble = ValueNotifier(null);

  /// Bumped by [silence]: a reply still downloading must not start afterwards.
  int _turn = 0;

  bool get hasKey => _key.isNotEmpty;

  // Listening is the phone's.
  @override
  bool get available => phone.available;
  @override
  Future<bool> prepare() => phone.prepare();
  @override
  Future<void> listen({required ValueChanged<String> onWords, required ValueChanged<String> onDone}) =>
      phone.listen(onWords: onWords, onDone: onDone);
  @override
  Future<void> stopListening() => phone.stopListening();
  @override
  bool get listening => phone.listening;
  @override
  ValueListenable<double> get level => phone.level;

  @override
  ValueListenable<bool> get speaking => _speaking;

  @override
  ValueListenable<String?> get trouble => _trouble;

  @override
  Future<void> speak(String text) async {
    final said = clip(text);
    if (said.isEmpty) return;
    await silence();
    final turn = _turn;
    if (!hasKey) return phone.speak(said);
    try {
      // Past a few seconds, the phone's own voice says it.
      final file = await _audioFor(said).timeout(const Duration(seconds: 7));
      if (turn != _turn) return;
      _speaking.value = true;
      await _play(file.path);
    } catch (e) {
      debugPrint('Gradium voice unavailable: $e');
      _trouble.value = _explain(e);
      if (turn == _turn) await phone.speak(said);
    } finally {
      if (turn == _turn) _speaking.value = false;
    }
  }

  @override
  Future<void> silence() async {
    _turn++;
    _speaking.value = false;
    try {
      await _stopPlaying();
    } catch (_) {}
    await phone.silence();
  }

  @override
  Future<void> warm(Iterable<String> lines) async {
    if (!hasKey) return;
    for (final line in lines) {
      try {
        await _audioFor(clip(line));
      } catch (_) {
        return;
      }
    }
  }

  /// At most [maxChars], ending on a sentence when there is one.
  static String clip(String text) {
    final t = text.trim();
    if (t.length <= maxChars) return t;
    final cut = t.substring(0, maxChars);
    final end = cut.lastIndexOf(RegExp(r'[.!?…]'));
    return end > maxChars ~/ 3 ? cut.substring(0, end + 1) : '${cut.trimRight()}…';
  }

  Future<Directory> _dir() async {
    final d = _cacheDir ?? Directory('${Directory.systemTemp.path}/iroh_voice');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// The sentence in his voice: from the phone if he said it before, else from Gradium.
  Future<File> _audioFor(String text) async {
    final dir = await _dir();
    final name = sha1.convert(utf8.encode('$_voiceId\n$text')).toString();
    final file = File('${dir.path}/$name.wav');
    if (await file.exists() && await file.length() > 44) {
      await file.setLastModified(DateTime.now());
      return file;
    }
    final r = await _client
        .post(
          Uri.parse(endpoint),
          headers: {'x-api-key': _key, 'Content-Type': 'application/json'},
          body: jsonEncode({'text': text, 'voice_id': _voiceId, 'output_format': 'wav', 'only_audio': true}),
        )
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw GradiumError(r.statusCode, r.body);
    if (r.bodyBytes.length <= 44) throw const GradiumError(200, 'empty audio');
    await file.writeAsBytes(fixWavSizes(r.bodyBytes), flush: true);
    unawaited(_trim(dir));
    return file;
  }

  /// Gradium streams its WAV, so the header says "unknown length"
  /// (0xFFFFFFFF) for the file and the samples; some phones' players refuse
  /// that. Writes the real lengths in.
  @visibleForTesting
  static Uint8List fixWavSizes(Uint8List wav) {
    if (wav.length < 44 || String.fromCharCodes(wav.sublist(0, 4)) != 'RIFF') return wav;
    final out = Uint8List.fromList(wav);
    final b = ByteData.sublistView(out)..setUint32(4, out.length - 8, Endian.little);
    // Walk the chunks to "data".
    var i = 12;
    while (i + 8 <= out.length) {
      final id = String.fromCharCodes(out.sublist(i, i + 4));
      if (id == 'data') {
        b.setUint32(i + 4, out.length - i - 8, Endian.little);
        break;
      }
      i += 8 + b.getUint32(i + 4, Endian.little);
    }
    return out;
  }

  /// Keeps the newest [_keep] sentences.
  Future<void> _trim(Directory dir) async {
    try {
      final files = await dir.list().where((e) => e is File && e.path.endsWith('.wav')).cast<File>().toList();
      if (files.length <= _keep) return;
      final dated = [for (final f in files) (f, await f.lastModified())]..sort((a, b) => a.$2.compareTo(b.$2));
      for (final (f, _) in dated.take(files.length - _keep)) {
        await f.delete();
      }
    } catch (_) {}
  }

  static String _explain(Object e) => switch (e) {
    GradiumError(status: 401 || 403) => 'Gradium refused the key.',
    GradiumError(status: 402 || 429) => 'Gradium credits or limit reached.',
    GradiumError(:final status) => 'Gradium answered $status.',
    SocketException() || TimeoutException() || http.ClientException() => 'No connection to Gradium.',
    _ => 'Gradium could not speak.',
  };
}

class GradiumError implements Exception {
  const GradiumError(this.status, this.body);

  final int status;
  final String body;

  @override
  String toString() => 'Gradium $status: ${body.length > 200 ? body.substring(0, 200) : body}';
}
