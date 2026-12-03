import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';

void main() {
  test('background listeners let go before the microphone is handed over, and come back after', () async {
    final arbiter = MicrophoneArbiter();
    final events = <String>[];
    arbiter.addYielder((needed) async {
      await Future<void>.delayed(const Duration(milliseconds: 10)); // closing the recorder takes a moment
      events.add(needed ? 'wake word off' : 'wake word on');
    });

    await arbiter.borrow();
    events.add('dictating');
    expect(arbiter.busy, isTrue);
    await arbiter.giveBack();

    expect(events, ['wake word off', 'dictating', 'wake word on']);
    expect(arbiter.busy, isFalse);
  });

  test('nested borrows: listeners come back only after the last one', () async {
    final arbiter = MicrophoneArbiter();
    final told = <bool>[];
    arbiter.addYielder((needed) async => told.add(needed));
    await arbiter.borrow();
    await arbiter.borrow();
    await arbiter.giveBack();
    expect(told, [true]);
    await arbiter.giveBack();
    await arbiter.giveBack(); // an extra give-back is harmless
    expect(told, [true, false]);
  });

  test('a listener that hangs or fails never blocks the microphone', () async {
    final arbiter = MicrophoneArbiter();
    var reached = false;
    arbiter
      ..addYielder((_) => Completer<void>().future) // never completes
      ..addYielder((_) async => throw StateError('broken'))
      ..addYielder((_) async => reached = true);
    await arbiter.borrow();
    expect(reached, isTrue);
  }, timeout: const Timeout(Duration(seconds: 10)));
}
