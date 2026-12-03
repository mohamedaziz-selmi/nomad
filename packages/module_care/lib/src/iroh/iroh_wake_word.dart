import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// "Hey Iroh", recognised on the phone (sherpa-onnx keyword spotting with a
/// ~3M-parameter zipformer; see `assets/kws/MODEL-README.md`). The microphone audio is only matched
/// against the phrase, in memory: never stored, never sent.
///
/// The shell starts and stops it (on, app in front, someone signed in, no
/// emergency); Iroh's own screen holds it while open so the two never fight
/// over the microphone.
class IrohWakeWord implements WakeWord {
  IrohWakeWord({required this.enabled, MicrophoneArbiter? microphone})
    : _microphone = microphone ?? MicrophoneArbiter.instance {
    // Switched on or off in Iroh's settings: follow at once.
    enabled.addListener(() => unawaited(_sync()));
    // Another feature needs the microphone (Feedback's dictation): step aside, then come back.
    _microphone.addYielder(_yield);
  }

  final MicrophoneArbiter _microphone;

  Future<void> _yield(bool needed) => needed ? hold() : release();

  @override
  final ValueListenable<bool> enabled;

  final StreamController<void> _heard = StreamController.broadcast();

  @override
  Stream<void> get heard => _heard.stream;

  /// "Iroh" is said EYE-roh. The model hears English as ARPAbet phones; these
  /// cover "Hey Iroh", a softer "Hey I-roh", "Hi Iroh", "Hey uncle Iroh", and
  /// "Iroh" with a tapped R, which the model hears as a D ("eye-doh"): how a
  /// real speaker said it on our test phone. Default sensitivity: boosting it
  /// woke him on look-alikes (MODEL-README).
  ///
  /// "Hello Nomad" is the main phrase: two everyday English words with no R,
  /// which this small model hears far better than the name "Iroh" (MODEL-README:
  /// 0 wake-ups on 810 look-alikes even at this boosted sensitivity).
  static const keywords = '''
HH AH0 L OW1 N OW1 M AE2 D :3.0 #0.08 @HELLO_NOMAD
HH EH0 L OW1 N OW1 M AE2 D :3.0 #0.08 @HELLO_NOMAD
HH AH0 L OW1 N OW1 M AH0 D :3.0 #0.08 @HELLO_NOMAD
HH EH1 L OW0 N OW1 M AE2 D :3.0 #0.08 @HELLO_NOMAD
AH0 L OW1 N OW1 M AE2 D :3.0 #0.08 @HELLO_NOMAD
HH EY1 AY1 R OW1 @HEY_IROH
HH EY1 AY0 R OW1 @HEY_IROH
HH AY1 AY1 R OW1 @HEY_IROH
HH EY1 AH1 NG K AH0 L AY1 R OW1 @HEY_IROH
AH1 NG K AH0 L AY1 R OW1 @HEY_IROH
HH EY1 AY1 D OW1 @HEY_IROH
HH EY1 AY1 D AH0 @HEY_IROH
HH EY1 AY1 D AH0 L @HEY_IROH
HH EY1 AY1 D AH0 M @HEY_IROH''';

  /// The test's second ear: "Hello" and "Nomad" on their own, to show which
  /// half of the phrase the model doesn't catch.
  static const _parts = '''
HH AH0 L OW1 @HELLO
HH EH0 L OW1 @HELLO
N OW1 M AE2 D @NOMAD
N OW1 M AH0 D @NOMAD''';

  static const _files = ['encoder.int8.onnx', 'decoder.onnx', 'joiner.int8.onnx', 'tokens.txt'];
  static bool _bindings = false;

  sherpa.KeywordSpotter? _spotter;
  sherpa.OnlineStream? _stream;
  AudioRecorder? _mic;
  StreamSubscription<Uint8List>? _audio;
  bool _wanted = false;
  int _holds = 0;
  int _tests = 0;
  DateTime _last = DateTime(2000);
  final _leveller = MicLeveller();

  /// A byte left over from an odd-sized chunk (samples are two bytes).
  int? _carry;

  /// Starts and stops one at a time (two overlapping starts would fight over the microphone).
  Future<void> _queue = Future.value();

  bool get listening => _audio != null;

  /// How loud the microphone is, 0–1 (the settings' test meter).
  final ValueNotifier<double> level = ValueNotifier(0);

  final StreamController<void> _tested = StreamController.broadcast();

  /// During a test: which halves it heard on their own ("HELLO", "NOMAD").
  final ValueNotifier<Set<String>> partsHeard = ValueNotifier(const {});
  sherpa.KeywordSpotter? _probe;
  sherpa.OnlineStream? _probeStream;

  /// During a test only, in memory: the last [_keepSeconds] of raw sound, for
  /// "Save the recording" (never kept or sent otherwise).
  final List<Uint8List> _recent = [];
  int _recentBytes = 0;
  static const _keepSeconds = 8;

  /// "Hey Iroh" heard during a [beginTest] (Iroh is already open: he doesn't open again).
  Stream<void> get heardInTest => _tested.stream;

  /// The settings' "try it": listens even though Iroh is open, until [endTest].
  Future<void> beginTest() async {
    _tests++;
    partsHeard.value = const {};
    _recent.clear();
    _recentBytes = 0;
    try {
      _probe ??= await _spotterFromAssets(_parts);
      _probeStream?.free();
      _probeStream = _probe!.createStream();
    } catch (e) {
      debugPrint('"Hey Iroh" test probe unavailable: $e');
    }
    await _sync();
  }

  Future<void> endTest() async {
    if (_tests > 0) _tests--;
    level.value = 0;
    if (_tests == 0) {
      _recent.clear();
      _recentBytes = 0;
    }
    await _sync();
  }

  /// What the test heard (up to the last 8 s), as a 16 kHz mono WAV; null if nothing.
  Uint8List? testRecording() {
    if (_recentBytes == 0) return null;
    final out = BytesBuilder(copy: false);
    final h = ByteData(44);
    void id(int at, String s) {
      for (var i = 0; i < 4; i++) {
        h.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    id(0, 'RIFF');
    h.setUint32(4, 36 + _recentBytes, Endian.little);
    id(8, 'WAVE');
    id(12, 'fmt ');
    h
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, 16000, Endian.little)
      ..setUint32(28, 32000, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little);
    id(36, 'data');
    h.setUint32(40, _recentBytes, Endian.little);
    out.add(h.buffer.asUint8List());
    _recent.forEach(out.add);
    return out.takeBytes();
  }

  @override
  Future<void> start() async {
    _wanted = true;
    await _sync();
  }

  @override
  Future<void> stop() async {
    _wanted = false;
    await _sync();
  }

  /// Asks Android for the microphone (the "Hey Iroh" switch). True if allowed.
  Future<bool> askMicrophone() async {
    try {
      return await (_mic ??= AudioRecorder()).hasPermission();
    } catch (_) {
      return false;
    }
  }

  /// Iroh is open (he's listening himself): let go of the microphone.
  Future<void> hold() async {
    _holds++;
    await _sync();
  }

  Future<void> release() async {
    if (_holds > 0) _holds--;
    await _sync();
  }

  bool get _shouldRun => enabled.value && (_tests > 0 || (_wanted && _holds == 0));

  Future<void> _sync() => _queue = _queue.then((_) async {
    if (_shouldRun && _audio == null) {
      await _open();
    } else if (!_shouldRun && _audio != null) {
      await _close();
    }
  });

  Future<void> _open() async {
    try {
      final mic = _mic ??= AudioRecorder();
      // Never a surprise dialog: asked once, when the switch is turned on.
      if (!await mic.hasPermission(request: false)) return;
      _spotter ??= await _spotterFromAssets();
      _stream ??= _spotter!.createStream();
      final audio = await mic.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          // The microphone tuned for speech recognition, not for calls.
          androidConfig: AndroidRecordConfig(audioSource: AndroidAudioSource.voiceRecognition),
        ),
      );
      _carry = null;
      _audio = audio.listen(_onAudio);
    } catch (e) {
      debugPrint('"Hey Iroh" unavailable: $e');
    }
  }

  Future<void> _close() async {
    await _audio?.cancel();
    _audio = null;
    try {
      await _mic?.stop();
    } catch (_) {}
  }

  void _onAudio(Uint8List chunk) {
    final spotter = _spotter, stream = _stream;
    if (spotter == null || stream == null) return;
    final bytes = _carry == null ? chunk : Uint8List.fromList([_carry!, ...chunk]);
    _carry = bytes.length.isOdd ? bytes.last : null;
    final samples = toSamples(bytes);
    final levelled = _leveller.apply(samples);
    level.value = _leveller.loudness;
    stream.acceptWaveform(samples: levelled, sampleRate: 16000);
    if (_tests > 0) _testListen(bytes, levelled);
    while (spotter.isReady(stream)) {
      spotter.decode(stream);
      if (spotter.getResult(stream).keyword.isNotEmpty) {
        spotter.reset(stream);
        final now = DateTime.now();
        // One "Hey Iroh" opens him once.
        if (now.difference(_last) > const Duration(seconds: 2)) {
          _last = now;
          (_tests > 0 ? _tested : _heard).add(null);
        }
      }
    }
  }

  void _testListen(Uint8List bytes, Float32List levelled) {
    final even = bytes.length.isOdd ? Uint8List.sublistView(bytes, 0, bytes.length - 1) : bytes;
    _recent.add(Uint8List.fromList(even));
    _recentBytes += even.length;
    while (_recentBytes > _keepSeconds * 32000 && _recent.length > 1) {
      _recentBytes -= _recent.removeAt(0).length;
    }
    final probe = _probe, ps = _probeStream;
    if (probe == null || ps == null) return;
    ps.acceptWaveform(samples: levelled, sampleRate: 16000);
    while (probe.isReady(ps)) {
      probe.decode(ps);
      final k = probe.getResult(ps).keyword;
      if (k.isNotEmpty) {
        probe.reset(ps);
        partsHeard.value = {...partsHeard.value, k};
      }
    }
  }

  /// 16-bit little-endian PCM to samples in −1…1 (an odd last byte is ignored).
  @visibleForTesting
  static Float32List toSamples(Uint8List bytes) {
    final pcm = ByteData.sublistView(bytes);
    final samples = Float32List(bytes.length ~/ 2);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = pcm.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return samples;
  }

  /// The model files must be real files: copied from the app's assets to the
  /// cache folder once (a folder per model, so an update never mixes files).
  static Future<sherpa.KeywordSpotter> _spotterFromAssets([String keywords = keywords]) async {
    if (!_bindings) {
      sherpa.initBindings();
      _bindings = true;
    }
    final dir = Directory('${Directory.systemTemp.path}/iroh_kws_2025_c16');
    await dir.create(recursive: true);
    for (final name in _files) {
      final f = File('${dir.path}/$name');
      if (!await f.exists()) {
        final data = await rootBundle.load('packages/module_care/assets/kws/$name');
        await f.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
      }
    }
    String path(String name) => '${dir.path}/$name';
    return sherpa.KeywordSpotter(
      sherpa.KeywordSpotterConfig(
        model: sherpa.OnlineModelConfig(
          transducer: sherpa.OnlineTransducerModelConfig(
            encoder: path('encoder.int8.onnx'),
            decoder: path('decoder.onnx'),
            joiner: path('joiner.int8.onnx'),
          ),
          tokens: path('tokens.txt'),
          debug: false,
        ),
        keywordsBuf: keywords,
        keywordsBufSize: utf8.encode(keywords).length,
      ),
    );
  }

  Future<void> dispose() async {
    _microphone.removeYielder(_yield);
    _wanted = false;
    _tests = 0;
    await _close();
    _stream?.free();
    _spotter?.free();
    await _mic?.dispose();
    await _heard.close();
    await _tested.close();
    level.dispose();
    partsHeard.dispose();
    _probeStream?.free();
    _probe?.free();
  }
}

/// Brings a quiet voice (a phone held at arm's length) up to the level the
/// model was trained on, without boosting silence into noise: the gain follows
/// the recent peak, between 1× and 10×. In tests, quiet "Hey Iroh"s went from
/// 12 / 45 found to 43 / 45 (assets/kws/MODEL-README.md).
class MicLeveller {
  double _envelope = 0.02;
  double _rms = 0;

  /// Peak the speech is brought to.
  static const target = 0.35;

  /// 0–1, for a meter: roughly how loud the last chunk was.
  double get loudness => (math.log(_rms * 50 + 1) / math.log(51)).clamp(0.0, 1.0);

  Float32List apply(Float32List x) {
    if (x.isEmpty) return x;
    var peak = 0.0, sum = 0.0;
    for (final s in x) {
      final a = s.abs();
      if (a > peak) peak = a;
      sum += s * s;
    }
    _rms = math.sqrt(sum / x.length);
    // Falls back over about 1.3 s, whatever the chunk size.
    _envelope = math.max(peak, _envelope * math.pow(0.997, x.length / 320).toDouble());
    if (_envelope < 0.01) _envelope = 0.01;
    final gain = (target / _envelope).clamp(1.0, 10.0);
    if (gain == 1.0) return x;
    return Float32List.fromList([for (final s in x) (s * gain).clamp(-1.0, 1.0)]);
  }
}
