import 'dart:async';

/// Who gets the microphone. Android lets one recorder use it at a time, so a
/// background listener (Care's "Hello Nomad / Hey Iroh" wake word) steps aside
/// while a feature needs it in the foreground (Feedback's dictation), and comes
/// back afterwards. Modules never depend on each other: both meet here.
class MicrophoneArbiter {
  MicrophoneArbiter();

  /// The app's one arbiter.
  static final MicrophoneArbiter instance = MicrophoneArbiter();

  final _yielders = <Future<void> Function(bool needed)>[];
  int _borrows = 0;

  /// A foreground feature is using the microphone.
  bool get busy => _borrows > 0;

  /// A background listener: told `true` to let go of the microphone (the
  /// returned future completes once it has), `false` when it may listen again.
  void addYielder(Future<void> Function(bool needed) yielder) => _yielders.add(yielder);

  void removeYielder(Future<void> Function(bool needed) yielder) => _yielders.remove(yielder);

  /// Takes the microphone for the foreground. Completes when every background
  /// listener has let go. Each [borrow] needs one [giveBack].
  Future<void> borrow() async {
    _borrows++;
    if (_borrows == 1) await _tell(true);
  }

  Future<void> giveBack() async {
    if (_borrows == 0) return;
    _borrows--;
    if (_borrows == 0) await _tell(false);
  }

  Future<void> _tell(bool needed) async {
    for (final yielder in List.of(_yielders)) {
      try {
        // Never wait forever on a listener that hangs.
        await yielder(needed).timeout(const Duration(seconds: 2));
      } catch (_) {
        // A listener that failed to yield or resume must not block the others.
      }
    }
  }
}
