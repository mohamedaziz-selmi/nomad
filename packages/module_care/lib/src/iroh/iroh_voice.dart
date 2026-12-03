import 'dart:async';

import 'package:flutter/foundation.dart';

/// Iroh's ears and voice. The app uses the phone's own speech recognition and
/// text-to-speech ([DeviceVoice]); tests use [SilentVoice].
abstract interface class IrohVoice {
  /// This phone can listen at all (the Talk button shows). Permission is only
  /// asked for on the first Talk, in [prepare].
  bool get available;

  /// Asks for the microphone if needed. True: ready to listen.
  Future<bool> prepare();

  /// Listens until the person stops; [onWords] gets the words so far,
  /// [onDone] the final sentence ('' when nothing was heard).
  Future<void> listen({required ValueChanged<String> onWords, required ValueChanged<String> onDone});
  Future<void> stopListening();
  bool get listening;

  /// Sound level 0–1 while listening (the hairline meter).
  ValueListenable<double> get level;

  Future<void> speak(String text);
  Future<void> silence();

  /// True while he's saying something out loud (his tea-room music dips).
  ValueListenable<bool> get speaking;

  /// Why his own voice isn't working right now (shown once), or null.
  ValueListenable<String?> get trouble;
}

/// A voice that can fetch lines ahead of time, so they play at once (and
/// offline) when he says them: the breathing exercise's "Breathe in".
abstract interface class WarmableVoice {
  Future<void> warm(Iterable<String> lines);
}

/// No microphone, no speaker.
class SilentVoice implements IrohVoice {
  SilentVoice();

  final ValueNotifier<double> _level = ValueNotifier(0);
  final ValueNotifier<bool> _speaking = ValueNotifier(false);

  @override
  bool get available => false;

  @override
  Future<bool> prepare() async => false;

  @override
  Future<void> listen({required ValueChanged<String> onWords, required ValueChanged<String> onDone}) async =>
      onDone('');

  @override
  Future<void> stopListening() async {}

  @override
  bool get listening => false;

  @override
  ValueListenable<double> get level => _level;

  @override
  Future<void> speak(String text) async {}

  @override
  Future<void> silence() async {}

  @override
  ValueListenable<bool> get speaking => _speaking;

  @override
  ValueListenable<String?> get trouble => const _Never();
}

/// A value that never changes (no trouble to report).
class _Never implements ValueListenable<String?> {
  const _Never();

  @override
  String? get value => null;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// A reply cut into pieces short enough to say well: whole sentences, packed
/// up to [max] characters; a sentence longer than that is cut at a comma or a
/// space. Nothing is dropped: joined, the pieces are the reply.
List<String> speechChunks(String text, {int max = 240}) {
  final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.isEmpty) return const [];
  final sentences = RegExp(r'[^.!?…]+[.!?…]+["”’)]*|[^.!?…]+$').allMatches(clean).map((m) => m[0]!.trim());
  final out = <String>[];
  var now = '';
  void flush() {
    if (now.isNotEmpty) out.add(now);
    now = '';
  }

  for (var s in sentences) {
    if (s.isEmpty) continue;
    while (s.length > max) {
      // Too long for one breath: cut at the last comma, else the last space.
      final head = s.substring(0, max);
      var at = head.lastIndexOf(RegExp(r'[,;:]'));
      if (at < max ~/ 3) at = head.lastIndexOf(' ');
      if (at <= 0) at = max - 1;
      flush();
      out.add(s.substring(0, at + 1).trim());
      s = s.substring(at + 1).trim();
    }
    if (now.isEmpty) {
      now = s;
    } else if (now.length + 1 + s.length <= max) {
      now = '$now $s';
    } else {
      flush();
      now = s;
    }
  }
  flush();
  return out;
}

/// Reads whole replies aloud, in order: a reply is said piece by piece
/// ([speechChunks]) so a long one is never cut short and the first words come
/// quickly; the next piece is fetched while the current one plays. A new
/// reply, or [silence], stops the one being read.
class SpeechQueue {
  SpeechQueue(this.voice);

  final IrohVoice voice;
  int _turn = 0;

  /// Completes when the whole text has been said, or it was interrupted.
  /// True: it was said to the end.
  Future<bool> say(String text) async {
    final turn = ++_turn;
    final pieces = speechChunks(text);
    for (final (i, piece) in pieces.indexed) {
      if (turn != _turn) return false;
      if (voice case final WarmableVoice w when i + 1 < pieces.length) unawaited(w.warm([pieces[i + 1]]));
      try {
        await voice.speak(piece);
      } catch (e) {
        debugPrint('Iroh could not say a piece: $e');
      }
    }
    return turn == _turn;
  }

  Future<void> silence() {
    _turn++;
    return voice.silence();
  }
}
