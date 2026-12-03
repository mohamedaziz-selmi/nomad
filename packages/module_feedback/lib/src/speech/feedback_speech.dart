import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'feedback_dictation.dart';

/// Reads feedback aloud: reviews, complaint replies, status updates and AI
/// drafts. One thing at a time; [speaking] names what is being read.
abstract interface class FeedbackSpeaker {
  /// The id passed to [speak] while it is being read; null when silent.
  ValueListenable<String?> get speaking;

  /// Reads [text], stopping whatever was being read. [language] is a locale
  /// like "fr-FR"; without it the language is guessed from the text.
  Future<void> speak(String id, String text, {String? language});

  Future<void> stop();

  void dispose();
}

/// The phone's text-to-speech engine (`flutter_tts`).
class DeviceFeedbackSpeaker implements FeedbackSpeaker {
  DeviceFeedbackSpeaker({FlutterTts? tts}) : _ttsOverride = tts;

  final FlutterTts? _ttsOverride;
  FlutterTts? _tts;
  final _speaking = ValueNotifier<String?>(null);
  String? _language;

  /// Created on first use, so opening Feedback costs nothing until someone listens.
  FlutterTts get _engine {
    final existing = _tts;
    if (existing != null) return existing;
    final tts = _ttsOverride ?? FlutterTts();
    // A cancel is always ours (stop, or a new text): [stop] and [speak] set the state.
    tts
      ..setCompletionHandler(() => _speaking.value = null)
      ..setErrorHandler((_) => _speaking.value = null);
    return _tts = tts;
  }

  @override
  ValueListenable<String?> get speaking => _speaking;

  @override
  Future<void> speak(String id, String text, {String? language}) async {
    final words = text.trim();
    if (words.isEmpty) return;
    try {
      final tts = _engine;
      await tts.stop();
      final lang = language ?? guessSpeechLanguage(words);
      if (lang != _language) {
        _language = lang;
        await tts.setSpeechRate(0.5);
        // Keep the phone's default voice when this language isn't installed.
        if (await tts.isLanguageAvailable(lang) == true) await tts.setLanguage(lang);
      }
      _speaking.value = id;
      final started = await tts.speak(words);
      if (started != 1) _speaking.value = null;
    } on MissingPluginException {
      _speaking.value = null;
    } on PlatformException catch (e) {
      debugPrint('Feedback could not read aloud: $e');
      _speaking.value = null;
    }
  }

  @override
  Future<void> stop() async {
    _speaking.value = null;
    try {
      await _tts?.stop();
    } on MissingPluginException {
      // No engine: nothing is playing.
    } on PlatformException {
      // Already silent.
    }
  }

  @override
  void dispose() {
    stop();
    _speaking.dispose();
  }
}

/// A best guess of the text's language for the voice: Arabic by its script,
/// French, Spanish or German by their letters and common words, else English.
String guessSpeechLanguage(String text) {
  if (RegExp(r'[؀-ۿ]').hasMatch(text)) return 'ar-SA';
  final lower = ' ${text.toLowerCase()} ';
  int hits(List<String> words) => words.where((w) => lower.contains(' $w ')).length;
  final french =
      hits(['le', 'la', 'les', 'est', 'et', 'très', 'nous', 'vous', 'une', 'pour', 'avec', 'pas']) +
      RegExp('[éèêàçù]').allMatches(lower).length;
  final spanish =
      hits(['el', 'los', 'muy', 'pero', 'una', 'para', 'con', 'que', 'es']) +
      RegExp('[ñ¿¡]').allMatches(lower).length * 2;
  final german =
      hits(['der', 'die', 'das', 'und', 'sehr', 'nicht', 'ist', 'wir', 'mit']) +
      RegExp('[äöüß]').allMatches(lower).length * 2;
  final english = hits(['the', 'and', 'was', 'very', 'we', 'is', 'not', 'with', 'for', 'our']);
  final best = [('fr-FR', french), ('es-ES', spanish), ('de-DE', german)]..sort((a, b) => b.$2.compareTo(a.$2));
  return best.first.$2 >= 2 && best.first.$2 > english ? best.first.$1 : 'en-US';
}

/// Makes the voice features available below it: reading aloud ([speaker]) and
/// dictation. Pages and sheets re-provide it with [carry], since routes don't
/// inherit from the screen that opened them.
class FeedbackSpeech extends InheritedWidget {
  const FeedbackSpeech({super.key, this.speaker, this.dictation, required super.child});

  final FeedbackSpeaker? speaker;
  final FeedbackDictation? dictation;

  static FeedbackSpeech? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<FeedbackSpeech>();

  static FeedbackSpeaker? maybeOf(BuildContext context) => _of(context)?.speaker;

  static FeedbackDictation? dictationOf(BuildContext context) => _of(context)?.dictation;

  /// Wraps [child] with the voice features from [context], if any (for sheets and pages).
  static Widget carry(BuildContext context, Widget child) {
    final scope = _of(context);
    return scope == null ? child : FeedbackSpeech(speaker: scope.speaker, dictation: scope.dictation, child: child);
  }

  @override
  bool updateShouldNotify(FeedbackSpeech oldWidget) => speaker != oldWidget.speaker || dictation != oldWidget.dictation;
}

/// Speaker icon: reads [text] aloud, or stops it. Hidden when no speaker is provided.
class SpeakButton extends StatelessWidget {
  const SpeakButton({
    super.key,
    required this.id,
    required this.text,
    this.language,
    this.label = 'Read aloud',
    this.size = 20,
  });

  /// Unique on screen: tells this button apart from the others while reading.
  final String id;

  /// What is read; built when tapped so it is always current.
  final String Function() text;
  final String? language;

  /// What it reads, for the tooltip and screen readers, e.g. "Read review aloud".
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final speaker = FeedbackSpeech.maybeOf(context);
    if (speaker == null) return const SizedBox.shrink();
    final c = context.nomadColors;
    return ValueListenableBuilder<String?>(
      valueListenable: speaker.speaking,
      builder: (context, speaking, _) {
        final active = speaking == id;
        return IconButton(
          key: Key('speak-$id'),
          tooltip: active ? 'Stop reading' : label,
          visualDensity: VisualDensity.compact,
          iconSize: size,
          color: active ? c.accentMeadow : c.inkSecondary,
          style: active ? IconButton.styleFrom(backgroundColor: c.stateSelectedBg) : null,
          icon: Icon(active ? Icons.stop_rounded : Icons.volume_up_rounded),
          onPressed: () => active ? speaker.stop() : speaker.speak(id, text(), language: language),
        );
      },
    );
  }
}
