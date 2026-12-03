import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Quiet music in Iroh's tea room (his full screen, never the quick panel).
/// The app plays the track bundled in `module_care/assets/music/` through the
/// phone ([DeviceMusic]); tests use their own.
abstract interface class IrohMusic {
  /// There is a track to play on this phone.
  Future<bool> get available;

  /// Glides to [volume] (0–1, before the phone's own media volume); at 0 the
  /// track pauses where it is. [now]: no glide (the SOS key).
  Future<void> fadeTo(double volume, {bool now = false});

  Future<void> dispose();
}

/// The tea-room track, played by Android's MediaPlayer over the `nomad/music`
/// channel (`MainActivity.kt`). Loops, starts from silence, and never starts
/// over music the person is already playing in another app.
class DeviceMusic implements IrohMusic {
  DeviceMusic({this.channel = const MethodChannel('nomad/music'), AssetBundle? bundle})
    : _bundle = bundle ?? rootBundle;

  final MethodChannel channel;
  final AssetBundle _bundle;

  static const folder = 'packages/module_care/assets/music/';
  static const _kinds = {'mp3', 'm4a', 'aac', 'ogg', 'opus', 'wav', 'flac'};

  Future<String?>? _track;
  double _volume = 0;
  double _target = 0;
  bool _playing = false;
  Timer? _glide;

  /// The latest [fadeTo]; an older one still starting up gives way.
  int _turn = 0;

  /// The first audio file in [folder], if the app was built with one.
  Future<String?> _find() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
      return manifest
          .listAssets()
          .where((a) => a.startsWith(folder) && _kinds.contains(a.split('.').last.toLowerCase()))
          .firstOrNull;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> get available async => await (_track ??= _find()) != null;

  /// MediaPlayer wants a real file: copied from the app's assets once.
  Future<String?> _file() async {
    final asset = await (_track ??= _find());
    if (asset == null) return null;
    final f = File('${Directory.systemTemp.path}/iroh_music/${asset.split('/').last}');
    if (!await f.exists()) {
      final data = await _bundle.load(asset);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
    }
    return f.path;
  }

  @override
  Future<void> fadeTo(double volume, {bool now = false}) async {
    _target = volume.clamp(0.0, 1.0);
    _glide?.cancel();
    final turn = ++_turn;
    if (now || _target == _volume) return _apply(_target);
    if (_target > 0 && !_playing) {
      // Someone's podcast or playlist wins: the tea room stays quiet.
      if (await _otherAudio()) return;
      final path = await _file();
      if (path == null || turn != _turn || _target == 0) return;
      try {
        await channel.invokeMethod<void>('play', {'path': path, 'volume': _volume});
        _playing = true;
        if (turn != _turn) return;
      } catch (e) {
        debugPrint('Tea-room music unavailable: $e');
        return;
      }
    }
    // Rises over ~1.6 s, settles away over ~0.6 s; 50 ms steps.
    final up = _target > _volume;
    final step = up ? 0.10 / 32 : 0.10 / 12;
    _glide = Timer.periodic(const Duration(milliseconds: 50), (t) {
      final next = up ? (_volume + step).clamp(0.0, _target) : (_volume - step).clamp(_target, 1.0);
      if (next == _target) t.cancel();
      unawaited(_apply(next));
    });
  }

  Future<void> _apply(double v) async {
    _volume = v;
    if (!_playing) return;
    try {
      if (v == 0) {
        await channel.invokeMethod<void>('pause');
        _playing = false;
      } else {
        await channel.invokeMethod<void>('volume', {'volume': v});
      }
    } catch (_) {}
  }

  Future<bool> _otherAudio() async {
    try {
      return await channel.invokeMethod<bool>('otherAudioPlaying') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    _glide?.cancel();
    _playing = false;
    try {
      await channel.invokeMethod<void>('release');
    } catch (_) {}
  }
}
