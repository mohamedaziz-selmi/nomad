import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeReminders implements DatedReminders {
  final plans = <String, List<DatedReminder>>{};
  int asks = 0;
  bool granted = false;
  @override
  Future<bool> allowed() async => granted;
  @override
  Future<bool> ask() async {
    asks++;
    return granted;
  }

  @override
  Future<void> plan(String group, List<DatedReminder> reminders) async => plans[group] = reminders;
  @override
  Future<int> pending(String group) async => plans[group]?.length ?? 0;
}

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 8, 12);

  test('calendar months before expiry, clamped to the end of the month', () {
    expect(TravelersStore.monthsBefore(DateTime(2027, 11, 8), 6), DateTime(2027, 5, 8, 9));
    expect(TravelersStore.monthsBefore(DateTime(2027, 8, 31), 6), DateTime(2027, 2, 28, 9));
    expect(TravelersStore.monthsBefore(DateTime(2027, 3, 31), 1), DateTime(2027, 2, 28, 9));
    expect(TravelersStore.monthsBefore(DateTime(2027, 1, 15), 3), DateTime(2026, 10, 15, 9));
  });

  test('alerts are planned, replaced, cancelled with the document and cleared on erase', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final files = await Directory.systemTemp.createTemp('nomad_expiry_test');
    final reminders = _FakeReminders();
    final store = await TravelersStore.open(
      db,
      cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 4)),
      fileDirectory: files.path,
      clock: () => now,
      reminders: reminders,
    );
    final group = TravelersStore.reminderGroup('alice');
    await store.saveTraveler(
      Traveler(id: 'trv_1', ownerId: 'alice', fullName: 'QA Amina', createdAt: now, updatedAt: now),
    );
    TravelDocument passport(DateTime expires) => TravelDocument(
      id: 'doc_1',
      ownerId: 'alice',
      travelerId: 'trv_1',
      type: DocumentType.passport,
      number: 'QA5550001',
      issuingCountry: 'TN',
      expiresOn: expires,
      createdAt: now,
      updatedAt: now,
    );

    await store.saveDocument(passport(DateTime(2027, 11, 20)));
    final planned = reminders.plans[group]!;
    expect(planned.map((r) => r.id), ['doc_1@6m', 'doc_1@3m', 'doc_1@1m', 'doc_1@14d', 'doc_1@7d', 'doc_1@0d']);
    expect(planned.last.at, DateTime(2027, 11, 20, 9));
    expect(planned.last.title, 'Passport expires today');
    expect(planned.first.at, DateTime(2027, 5, 20, 9));
    expect(planned.first.body, contains('QA Amina'));
    expect(planned.any((r) => '${r.title} ${r.body}'.contains('QA5550001')), isFalse, reason: 'never the number');
    expect(reminders.asks, 1, reason: 'asks once for permission');

    // Expiring in 2 months: from the 1-month alert on (no duplicates, old ones replaced).
    await store.saveDocument(passport(DateTime(2027, 1, 20)));
    expect(reminders.plans[group]!.map((r) => r.id), ['doc_1@1m', 'doc_1@14d', 'doc_1@7d', 'doc_1@0d']);

    // Expiring in 10 days: still alerted, a week before and on the day.
    await store.saveDocument(passport(DateTime(2026, 11, 18)));
    expect(reminders.plans[group]!.map((r) => r.id), ['doc_1@7d', 'doc_1@0d']);
    expect(reminders.plans[group]!.first.at, DateTime(2026, 11, 11, 9));
    expect(reminders.plans[group]!.first.title, 'Passport expires in 1 week');
    expect(reminders.asks, 1);

    // Already expired: nothing to alert.
    await store.saveDocument(passport(DateTime(2026, 10, 1)));
    expect(reminders.plans[group], isEmpty);

    await store.saveDocument(passport(DateTime(2028, 1, 1)));
    await store.deleteDocument('alice', 'doc_1');
    expect(reminders.plans[group], isEmpty, reason: 'deleting the document cancels its alerts');

    await store.saveDocument(passport(DateTime(2028, 1, 1)));
    await store.eraseUserData('alice');
    expect(reminders.plans[group], isEmpty);
    await db.close();
    await files.delete(recursive: true);
  });

  test("signing out clears the account's alerts; signing in plans them again", () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final files = await Directory.systemTemp.createTemp('nomad_expiry_session');
    final reminders = _FakeReminders()..granted = true;
    final store = await TravelersStore.open(
      db,
      cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 4)),
      fileDirectory: files.path,
      clock: () => now,
      reminders: reminders,
    );
    final group = TravelersStore.reminderGroup('alice');
    await store.saveTraveler(
      Traveler(id: 'trv_1', ownerId: 'alice', fullName: 'QA Amina', createdAt: now, updatedAt: now),
    );
    await store.saveDocument(
      TravelDocument(
        id: 'doc_1',
        ownerId: 'alice',
        travelerId: 'trv_1',
        type: DocumentType.passport,
        number: 'QA5550001',
        issuingCountry: 'TN',
        expiresOn: DateTime(2027, 11, 20),
        createdAt: now,
        updatedAt: now,
      ),
    );
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'alice', displayName: 'Alice'));
    store.followSession(session);
    await pumpEventQueue();
    expect(reminders.plans[group], hasLength(6));

    session.value = null; // sign out
    await pumpEventQueue();
    expect(reminders.plans[group], isEmpty, reason: "the next person on the phone must not see Amina's alerts");

    session.value = const NomadSession(userId: 'alice', displayName: 'Alice'); // back in
    await pumpEventQueue();
    expect(reminders.plans[group], hasLength(6));
    await db.close();
    await files.delete(recursive: true);
  });
}
