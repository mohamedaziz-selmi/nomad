import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'iroh_voice.dart';

/// Iroh's ears and voice on a real phone: the phone's own speech recognition
/// (Android's recogniser; on-device where the language pack is installed) and
/// text-to-speech. The microphone is only on while the person is talking to
/// him; nothing is recorded or kept.
class DeviceVoice implements IrohVoice {
  DeviceVoice();

  final SpeechToText _ears = SpeechToText();
  final FlutterTts _mouth = FlutterTts();
  final ValueNotifier<double> _level = ValueNotifier(0);
  final ValueNotifier<bool> _speaking = ValueNotifier(false);
  bool _heard = false;
  bool? _ready;
  ValueChanged<String>? _done;
  String _words = '';

  @override
  bool get available => true;

  @override
  Future<bool> prepare() async {
    if (_ready != null) return _ready!;
    try {
      _ready = await _ears.initialize(onStatus: _onStatus, onError: (_) => _finish());
      // A calm, slightly slower, lower voice.
      await _mouth.setSpeechRate(0.46);
      await _mouth.setPitch(0.9);
    } catch (e) {
      debugPrint('Iroh voice unavailable: $e');
      _ready = false;
    }
    return _ready!;
  }

  @override
  Future<void> listen({required ValueChanged<String> onWords, required ValueChanged<String> onDone}) async {
    if (!await prepare()) return onDone('');
    await silence();
    _words = '';
    _done = onDone;
    // The recogniser is shared (Feedback dictates with it too) and keeps the
    // callbacks of whoever initialised it first: claim them for this turn.
    _ears
      ..statusListener = _onStatus
      ..errorListener = (_) => _finish();
    await _ears.listen(
      onResult: (SpeechRecognitionResult r) {
        _words = r.recognizedWords;
        onWords(_words);
        if (r.finalResult) _finish();
      },
      // Android reports roughly −2…10 dB.
      onSoundLevelChange: (db) => _level.value = ((db + 2) / 12).clamp(0.0, 1.0),
      listenOptions: SpeechListenOptions(partialResults: true, cancelOnError: true),
    );
  }

  /// Stopped without a final result (silence, a tap on Stop): hand back what was heard.
  void _onStatus(String status) {
    if (status == SpeechToText.doneStatus || status == SpeechToText.notListeningStatus) _finish();
  }

  void _finish() {
    final done = _done;
    _done = null;
    _level.value = 0;
    done?.call(_words);
  }

  @override
  Future<void> stopListening() async {
    if (_ears.isListening) await _ears.stop();
  }

  @override
  bool get listening => _ears.isListening;

  @override
  ValueListenable<double> get level => _level;

  @override
  Future<void> speak(String text) async {
    if (text.trim().isEmpty) return;
    if (!_heard) {
      _heard = true;
      _mouth
        ..setStartHandler(() => _speaking.value = true)
        ..setCompletionHandler(() => _speaking.value = false)
        ..setCancelHandler(() => _speaking.value = false)
        ..setErrorHandler((_) => _speaking.value = false);
    }
    try {
      await _voiceFor(text);
      await _mouth.stop();
      await _mouth.speak(text);
    } catch (e) {
      debugPrint('Iroh could not speak: $e');
    }
  }

  @override
  Future<void> silence() async {
    _speaking.value = false;
    try {
      await _mouth.stop();
    } catch (_) {}
  }

  @override
  ValueListenable<bool> get speaking => _speaking;

  @override
  ValueListenable<String?> get trouble => _trouble;
  final ValueNotifier<String?> _trouble = ValueNotifier(null);

  String? _language;

  /// The phone's default voice follows the phone's language (often a French
  /// woman's voice here): speak English replies in English, French in French,
  /// with an older man's voice when the phone has one.
  Future<void> _voiceFor(String text) async {
    final french = looksFrench(text);
    final lang = french ? 'fr-FR' : 'en-US';
    if (_language == lang) return;
    _language = lang;
    try {
      await _mouth.setLanguage(lang);
      final voices = ((await _mouth.getVoices) as List? ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map((v) => (name: '${v['name']}', locale: '${v['locale']}'))
          .toList();
      // Google's male voices, preferred in this order.
      const male = [
        'en-gb-x-rjs',
        'en-gb-x-gbd',
        'en-us-x-iom',
        'en-us-x-tpd',
        'en-us-x-iol',
        'fr-fr-x-frd',
        'fr-fr-x-vlf',
      ];
      for (final m in male.where((m) => m.startsWith(french ? 'fr' : 'en'))) {
        final v = voices.where((v) => v.name.toLowerCase().startsWith(m)).firstOrNull;
        if (v != null) {
          await _mouth.setVoice({'name': v.name, 'locale': v.locale});
          break;
        }
      }
      await _mouth.setPitch(0.82);
    } catch (e) {
      debugPrint('Iroh voice choice: $e');
    }
  }

  /// A rough guess, enough to pick the voice's language.
  @visibleForTesting
  static bool looksFrench(String text) {
    final t = ' ${text.toLowerCase()} ';
    if (RegExp('[éèêàçùœ]').hasMatch(t)) return true;
    const words = [
      ' le ',
      ' la ',
      ' les ',
      ' est ',
      ' vous ',
      ' je ',
      ' tu ',
      ' et ',
      ' pour ',
      ' avec ',
      " c'est ",
      ' une ',
      ' des ',
    ];
    return words.where(t.contains).length >= 2;
  }
}
