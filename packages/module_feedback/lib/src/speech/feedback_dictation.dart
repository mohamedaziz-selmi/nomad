import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'feedback_speech.dart';

/// Turns speech into text for the feedback forms (reviews, complaints,
/// follow-ups). One field listens at a time; [listening] names it.
abstract interface class FeedbackDictation {
  /// The id passed to [listen] while the microphone is on; null otherwise.
  ValueListenable<String?> get listening;

  /// Listens until the person pauses or [stop] is called. [onWords] gets the
  /// words heard so far (growing as they speak); [onDone] the final ones, or
  /// null with [problem] set when nothing could be heard.
  Future<void> listen(
    String id, {
    required ValueChanged<String> onWords,
    required void Function(String? words, String? problem) onDone,
  });

  Future<void> stop();

  void dispose();
}

/// The phone's speech recognition (`speech_to_text`, Android's recogniser).
/// The microphone is on only while a field is listening; nothing is recorded.
class DeviceFeedbackDictation implements FeedbackDictation {
  DeviceFeedbackDictation({SpeechToText? speech, MicrophoneArbiter? microphone})
    : _speechOverride = speech,
      _microphone = microphone ?? MicrophoneArbiter.instance;

  final SpeechToText? _speechOverride;

  /// Background listeners ("Hello Nomad") let go of the microphone while dictating.
  final MicrophoneArbiter _microphone;
  bool _holdingMicrophone = false;
  SpeechToText get _speech => _speechOverride ?? SpeechToText();
  final _listening = ValueNotifier<String?>(null);
  void Function(String? words, String? problem)? _done;
  String _words = '';

  // `SpeechToText` is one shared instance (Care's Iroh uses it too): its
  // callbacks are borrowed while a field listens, then given back.
  SpeechStatusListener? _theirStatus;
  SpeechErrorListener? _theirError;
  bool _borrowed = false;

  @override
  ValueListenable<String?> get listening => _listening;

  @override
  Future<void> listen(
    String id, {
    required ValueChanged<String> onWords,
    required void Function(String? words, String? problem) onDone,
  }) async {
    await stop();
    final speech = _speech;
    final session = ++_session;
    _started = false;
    // Android gives the microphone to one recorder at a time: take it first.
    _holdingMicrophone = true;
    await _microphone.borrow();
    // Borrowed before initialize(), which replaces them (with nothing) on first use.
    _theirStatus = speech.statusListener;
    _theirError = speech.errorListener;
    _borrowed = true;
    try {
      final ready = speech.isAvailable || await speech.initialize();
      _log('ready: $ready');
      if (!ready) {
        _giveBack();
        onDone(null, 'Speech recognition isn’t available. Allow the microphone for NOMAD, or type instead.');
        return;
      }
      // A session the plugin still thinks is open (an earlier one of Iroh's, or one
      // Android never closed) makes it refuse to start without saying so: reset it.
      // Its late "notListening" goes to the previous callbacks, not to this field.
      await _reset(speech);
      if (session != _session) return;
      speech
        ..statusListener = (status) {
          _log('status: $status');
          if (status == SpeechToText.listeningStatus) {
            _started = true;
            return;
          }
          if (status == SpeechToText.doneStatus || status == SpeechToText.notListeningStatus) {
            // Before this session started listening, a stop belongs to an older one.
            if (!_started) return _log('ignored: $status before listening started');
            // Stopped without a final result (a pause, a tap on Stop): keep what was heard.
            _finish(null);
          }
        }
        ..errorListener = (SpeechRecognitionError error) {
          _log('error: ${error.errorMsg} (permanent: ${error.permanent})');
          _finish(_explain(error.errorMsg));
        };
      _words = '';
      _done = onDone;
      _listening.value = id;

      Future<void> start() => speech.listen(
        onResult: (SpeechRecognitionResult result) {
          _started = true;
          _words = result.recognizedWords;
          onWords(_words);
          if (result.finalResult) _finish(null);
        },
        listenOptions: SpeechListenOptions(
          // Up to two minutes; a four-second pause ends it.
          listenFor: const Duration(minutes: 2),
          pauseFor: const Duration(seconds: 4),
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
          autoPunctuation: true,
        ),
      );

      await start();
      _log('listen requested (listening: ${speech.isListening})');
      // Not listening after a moment: reset and try once more, then say so.
      _watchdog?.cancel();
      _watchdog = Timer(_startTimeout, () async {
        if (session != _session || _started || _done == null) return;
        _log('did not start; retrying');
        try {
          await _reset(speech);
          if (session != _session || _done == null) return;
          await start();
        } catch (e) {
          _log('retry failed: $e');
        }
        _watchdog = Timer(_startTimeout, () {
          if (session != _session || _started || _done == null) return;
          _log('did not start after retry');
          _finish('The microphone didn’t start. Close other apps using it, then tap the microphone again.');
        });
      });
    } on MissingPluginException {
      _fail(onDone, 'Speech recognition isn’t available on this device.');
    } on PlatformException catch (e) {
      _log('platform error: ${e.code} ${e.message}');
      _fail(onDone, e.message ?? 'Speech recognition could not start.');
    } catch (e) {
      // e.g. ListenFailedException: never fail silently.
      _log('could not start: $e');
      _fail(onDone, 'Speech recognition could not start. Tap the microphone to try again.');
    }
  }

  /// How long to wait for the recogniser to report it is listening.
  static const _startTimeout = Duration(seconds: 3);
  int _session = 0;
  bool _started = false;
  Timer? _watchdog;

  /// Ends any session the plugin still has open, and gives Android a moment.
  Future<void> _reset(SpeechToText speech) async {
    try {
      await speech.cancel();
    } catch (e) {
      _log('reset: $e');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }

  /// A failure before or after listening started: [onDone] is told exactly once.
  void _fail(void Function(String? words, String? problem) onDone, String problem) {
    if (_done != null) return _finish(problem);
    _giveBack();
    _listening.value = null;
    onDone(null, problem);
  }

  void _giveBack() {
    if (_holdingMicrophone) {
      _holdingMicrophone = false;
      unawaited(_microphone.giveBack());
    }
    if (!_borrowed) return;
    _borrowed = false;
    _speech
      ..statusListener = _theirStatus
      ..errorListener = _theirError;
    _theirStatus = null;
    _theirError = null;
  }

  static String _explain(String code) => switch (code) {
    'error_no_match' || 'error_speech_timeout' => 'Didn’t catch that. Tap the microphone and try again.',
    'error_permission' || 'error_insufficient_permissions' =>
      'NOMAD needs the microphone to dictate. Allow it in the phone’s settings, or type instead.',
    'error_audio_error' ||
    'error_busy' ||
    'error_recognizer_busy' ||
    'error_client' => 'The microphone is busy with another app. Close it and tap the microphone again.',
    'error_network' ||
    'error_network_timeout' ||
    'error_server' => 'Speech recognition needs a connection right now. Try again, or type instead.',
    _ => 'Speech recognition stopped. Tap the microphone to try again.',
  };

  void _finish(String? problem) {
    _watchdog?.cancel();
    _watchdog = null;
    final done = _done;
    _done = null;
    _listening.value = null;
    _giveBack();
    if (done == null) return;
    final words = _words.trim();
    done(words.isEmpty ? null : words, words.isEmpty ? problem : null);
  }

  /// What the recogniser reports, in the run log (flutter run / logcat): "NOMAD dictation: …".
  static void _log(String message) => debugPrint('NOMAD dictation: $message');

  @override
  Future<void> stop() async {
    if (_listening.value == null) return;
    try {
      await _speech.stop();
    } on MissingPluginException {
      // Nothing was listening.
    } on PlatformException {
      // Already stopped.
    }
    _finish(null);
  }

  @override
  void dispose() {
    stop();
    _listening.dispose();
  }
}

/// Microphone for a text field: what is said is added to [controller]
/// (after what is already typed), live while speaking. Tap again to stop.
/// Hidden when dictation isn't provided.
class DictationButton extends StatefulWidget {
  const DictationButton({super.key, required this.id, required this.controller, this.label = 'Dictate'});

  /// Unique on screen.
  final String id;
  final TextEditingController controller;

  /// For the tooltip and screen readers, e.g. "Dictate your comment".
  final String label;

  @override
  State<DictationButton> createState() => _DictationButtonState();
}

class _DictationButtonState extends State<DictationButton> {
  /// The text before dictation started; spoken words go after it.
  String _before = '';

  String _join(String words) {
    if (words.isEmpty) return _before;
    if (_before.trim().isEmpty) return _capitalised(words);
    final spacer = _before.endsWith(' ') || _before.endsWith('\n') ? '' : ' ';
    final sentenceEnded = RegExp(r'[.!?]\s*$').hasMatch(_before);
    return '$_before$spacer${sentenceEnded ? _capitalised(words) : words}';
  }

  static String _capitalised(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  void _show(String words) {
    final text = _join(words);
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _start(FeedbackDictation dictation) async {
    // Never listen to the phone reading aloud.
    await FeedbackSpeech.maybeOf(context)?.stop();
    _before = widget.controller.text;
    await dictation.listen(
      widget.id,
      onWords: (words) {
        if (mounted) _show(words);
      },
      onDone: (words, problem) {
        if (!mounted) return;
        if (words != null) _show(words);
        if (problem != null) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(problem)));
        }
      },
    );
  }

  @override
  void dispose() {
    final dictation = _dictation;
    if (dictation != null && dictation.listening.value == widget.id) dictation.stop();
    super.dispose();
  }

  FeedbackDictation? _dictation;

  @override
  Widget build(BuildContext context) {
    final dictation = _dictation = FeedbackSpeech.dictationOf(context);
    if (dictation == null) return const SizedBox.shrink();
    final c = context.nomadColors;
    return ValueListenableBuilder<String?>(
      valueListenable: dictation.listening,
      builder: (context, listening, _) {
        final active = listening == widget.id;
        return IconButton(
          key: Key('dictate-${widget.id}'),
          tooltip: active ? 'Stop dictating' : widget.label,
          color: active ? c.signalSos : c.inkSecondary,
          style: active ? IconButton.styleFrom(backgroundColor: c.stateSelectedBg) : null,
          icon: Icon(active ? Icons.stop_circle_outlined : Icons.mic_none_rounded),
          onPressed: () => active ? dictation.stop() : _start(dictation),
        );
      },
    );
  }
}
