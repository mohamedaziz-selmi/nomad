import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'iroh/iroh_settings.dart';

/// Asks the phone who's holding it (`nomad/lock`, `MedicalLock.kt`).
abstract interface class Unlocker {
  /// A screen lock (fingerprint, face or PIN) is set on this phone.
  Future<bool> available();

  /// The phone's own prompt: ok when it's the owner; otherwise why not, when
  /// it wasn't simply cancelled.
  Future<({bool ok, String? problem})> unlock(String reason);
}

class DeviceUnlocker implements Unlocker {
  const DeviceUnlocker();

  static const _channel = MethodChannel('nomad/lock');

  @override
  Future<bool> available() async {
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<({bool ok, String? problem})> unlock(String reason) async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('unlock', {'reason': reason});
      return (ok: r?['ok'] == true, problem: r?['problem'] as String?);
    } on MissingPluginException {
      return (ok: true, problem: null);
    } on PlatformException catch (e) {
      return (ok: false, problem: e.message ?? e.code);
    }
  }
}

/// The medical profile's lock: the fingerprint (or the phone's PIN) before
/// Care shows medical details. Never the SOS screen or the lock-screen card:
/// they are for emergencies. Unlocked, Care stays open until the app has been
/// in the background for two minutes. Iroh asks again in each conversation
/// ([unlockOnce]); this session is Care's own.
class MedicalLock extends ChangeNotifier {
  MedicalLock({required this.settings, this.unlocker = const DeviceUnlocker(), this.clock = DateTime.now}) {
    _lifecycle = AppLifecycleListener(
      onHide: () => _hiddenAt = clock(),
      onShow: () {
        unawaited(_checkSecure());
        final away = _hiddenAt == null ? Duration.zero : clock().difference(_hiddenAt!);
        if (_open && away > relockAfter) {
          _open = false;
          notifyListeners();
        }
      },
    );
    settings.addListener(notifyListeners);
    unawaited(_checkSecure());
  }

  /// The phone has a screen lock (fingerprint, face, PIN): without one there
  /// is nothing to check the owner with, and Care says so instead of locking.
  bool get phoneSecure => _secure;
  bool _secure = true;

  Future<void> _checkSecure() async {
    final secure = await unlocker.available();
    if (secure == _secure) return;
    _secure = secure;
    notifyListeners();
  }

  final IrohSettings settings;
  final Unlocker unlocker;
  final DateTime Function() clock;
  static const relockAfter = Duration(minutes: 2);

  late final AppLifecycleListener _lifecycle;
  DateTime? _hiddenAt;
  bool _open = false;

  /// Why the last prompt didn't open, when it wasn't simply cancelled.
  String? problem;

  bool get enabled => settings.medicalLock;
  bool get locked => enabled && _secure && !_open;

  /// Care's session: the prompt once, then open until the app was away for a while.
  Future<bool> unlock() async {
    if (!locked) return true;
    if (!await unlockOnce('To see your medical details')) return false;
    _open = true;
    notifyListeners();
    return true;
  }

  /// One prompt, remembered by no one (Iroh keeps it for his conversation).
  /// With no screen lock on the phone there's nothing to check: open.
  Future<bool> unlockOnce(String reason) async {
    if (!enabled) return true;
    if (!await unlocker.available()) return true;
    final r = await unlocker.unlock(reason);
    final was = problem;
    problem = r.ok ? null : r.problem;
    if (problem != was) notifyListeners();
    return r.ok;
  }

  void lockNow() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }

  /// Turning the lock off asks for the fingerprint first.
  Future<bool> setEnabled(bool on) async {
    if (on == enabled) return true;
    if (!on && !await unlockOnce('To stop locking your medical details')) return false;
    settings.medicalLock = on;
    if (on) _open = false;
    notifyListeners();
    return true;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    settings.removeListener(notifyListeners);
    super.dispose();
  }
}
