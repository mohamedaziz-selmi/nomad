import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';

void main() {
  test('CarryStore keeps refs in order, ignores duplicates and persists', () async {
    final kv = MemoryKeyValueStore();
    final store = CarryStore(kv);
    const a = CarryRef('bookings', 'RM-2231'), b = CarryRef('events', 'EV-0716');
    expect(store.add(a), isTrue);
    expect(store.add(a), isFalse);
    expect(store.add(b), isTrue);
    expect(store.refs, [a, b]);
    await Future<void>.delayed(Duration.zero);

    final reopened = CarryStore(kv);
    expect(reopened.refs, [a, b]);
    expect(reopened.remove(a), isTrue);
    expect(reopened.contains(a), isFalse);
  });

  test('CarryStore survives unreadable data', () {
    final store = CarryStore(MemoryKeyValueStore({'core.kit.refs': 'not json'}));
    expect(store.refs, isEmpty);
  });

  test('AppSettings persists and notifies only on change', () async {
    final kv = MemoryKeyValueStore();
    final s = AppSettings(kv);
    var notified = 0;
    s.addListener(() => notified++);
    expect(s.themeMode, ThemeMode.system);
    s.themeMode = ThemeMode.dark;
    s.themeMode = ThemeMode.dark;
    s.reduceMotion = true;
    s.locale = const Locale('fr');
    s.onboarded = true;
    expect(notified, 4);
    await Future<void>.delayed(Duration.zero);
    final again = AppSettings(kv);
    expect(again.themeMode, ThemeMode.dark);
    expect(again.reduceMotion, isTrue);
    expect(again.locale, const Locale('fr'));
    expect(again.onboarded, isTrue);
  });

  test('NomadSession round-trips through JSON', () {
    const s = NomadSession(userId: 'u1', displayName: 'Aziz', email: 'a@b.co');
    expect(NomadSession.fromJson(s.toJson()), s);
  });

  test('CarryStore: one Kit per person; signed out shows and saves nothing', () {
    final kv = MemoryKeyValueStore();
    final kit = CarryStore(kv)..add(CarryRef.parse('bookings:1'));
    kit.switchOwner('amina');
    expect(kit.refs.single.encoded, 'bookings:1', reason: 'device Kit adopted by the first person');
    kit.switchOwner('sami');
    expect(kit.length, 0);
    kit.add(CarryRef.parse('events:2'));
    kit.switchOwner(null);
    expect(kit.length, 0);
    kit.add(CarryRef.parse('events:3'));
    kit.switchOwner('amina');
    expect(kit.refs.map((r) => r.encoded), ['bookings:1']);
    expect(CarryStore(kv).length, 0, reason: 'nothing left under the device key');
  });
}
