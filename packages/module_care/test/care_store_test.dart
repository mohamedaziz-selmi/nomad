import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory dir;
  late Database db;
  final t0 = DateTime(2026, 10, 30, 9);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('nomad-care-');
    db = await databaseFactoryFfi.openDatabase('${dir.path}${Platform.pathSeparator}nomad.db');
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  CareContact contact(CareStore s, String user, String name, {bool primary = false}) =>
      CareContact(id: s.newId(), userId: user, name: name, phone: '+216 55 000 418', createdAt: t0, primary: primary);

  test('each person sees only their own records, and they survive a restart', () async {
    var store = await CareStore.open(db);
    await store.saveBasics('amina', bloodType: 'O+', notes: 'Inhaler in my left pocket');
    await store.saveItem(
      HealthItem(
        id: 'a1',
        userId: 'amina',
        kind: HealthItemKind.allergy,
        name: 'Peanuts',
        severity: Severity.mild,
        createdAt: t0,
      ),
    );
    await store.saveItem(
      HealthItem(
        id: 'a2',
        userId: 'amina',
        kind: HealthItemKind.allergy,
        name: 'Penicillin',
        severity: Severity.severe,
        createdAt: t0,
      ),
    );
    await store.saveMedication(
      Medication(id: 'm1', userId: 'amina', name: 'Ventolin', dose: '100 µg', schedule: 'When needed', createdAt: t0),
    );
    await store.saveItem(
      HealthItem(id: 's1', userId: 'sami', kind: HealthItemKind.condition, name: 'Diabetes', createdAt: t0),
    );

    store = await CareStore.open(db);
    final amina = store.recordFor('amina');
    expect(amina.basics.bloodType, 'O+');
    expect(amina.allergies.map((a) => a.line), ['Penicillin (severe)', 'Peanuts (mild)'], reason: 'severe first');
    expect(amina.medications.single.line, 'Ventolin · 100 µg · when needed');
    expect(amina.conditions, isEmpty);
    expect(store.recordFor('sami').conditions.single.name, 'Diabetes');
    expect(store.recordFor('nobody').isEmpty, isTrue);
  });

  test('blood type is checked by the database', () async {
    await CareStore.createTables(db);
    await expectLater(
      db.insert(CareStore.basicsTable, {'user_id': 'x', 'blood_type': 'Z+', 'updated_at': 0}),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('one primary contact: the first one, moved on request, promoted on delete', () async {
    final store = await CareStore.open(db);
    final sami = contact(store, 'amina', 'Sami');
    await store.saveContact(sami);
    expect(store.recordFor('amina').primaryContact!.name, 'Sami');

    final leila = contact(store, 'amina', 'Leila', primary: true);
    await store.saveContact(leila);
    var r = store.recordFor('amina');
    expect(r.contacts.where((c) => c.primary).map((c) => c.name), ['Leila']);

    await store.deleteContact(leila.id);
    r = (await CareStore.open(db)).recordFor('amina');
    expect(r.contacts.single.primary, isTrue, reason: 'Sami takes over');
  });

  test('a plan reaches the SOS screen only once reviewed; steps keep their order', () async {
    final store = await CareStore.open(db);
    await store.savePlan(
      CarePlan(
        id: 'p1',
        userId: 'amina',
        title: 'Asthma attack',
        steps: const ['Sit up', 'Two puffs', 'Call 112'],
        updatedAt: t0,
      ),
    );
    var r = store.recordFor('amina');
    expect(r.plans.single.forEmergency, isTrue, reason: 'the first plan is the one offered');
    expect(r.emergencyPlan, isNull, reason: 'not reviewed yet');
    expect(r.readiness, 0);

    await store.markReviewed('p1', at: t0);
    r = (await CareStore.open(db)).recordFor('amina');
    expect(r.emergencyPlan!.steps, ['Sit up', 'Two puffs', 'Call 112']);
    expect(r.emergencyPlan!.reviewedAt, t0);
  });

  test('erasing an account removes every row stored under it, and only those', () async {
    final store = await CareStore.open(db);
    await store.saveBasics('amina', bloodType: 'A-');
    await store.saveContact(contact(store, 'amina', 'Sami'));
    await store.savePlan(CarePlan(id: 'p1', userId: 'amina', title: 'Plan', steps: const ['One'], updatedAt: t0));
    await store.saveContact(contact(store, 'sami', 'Amina'));

    await store.eraseUser('amina');
    for (final table in [
      CareStore.basicsTable,
      CareStore.contactsTable,
      CareStore.plansTable,
      CareStore.itemsTable,
      CareStore.medicationsTable,
    ]) {
      expect(
        await db.query(table, where: 'user_id = ?', whereArgs: ['amina']),
        isEmpty,
        reason: table,
      );
    }
    expect(await db.query(CareStore.stepsTable), isEmpty);
    expect(store.recordFor('amina').isEmpty, isTrue);
    expect(store.recordFor('sami').contacts, hasLength(1));
  });

  test('the SOS screen gets the signed-in person’s card, contact and reviewed plan', () async {
    final store = CareStore.inMemory();
    final session = ValueNotifier<NomadSession?>(
      const NomadSession(userId: 'amina', displayName: 'Amina Ben Salah', email: 'a@x.co'),
    );
    final info = CareEmergencyInfo(store: store, session: session);
    expect(info.medicalCard(), isNull);
    expect(info.emergencyContact(), isNull);

    await store.saveBasics('amina', bloodType: 'O+');
    await store.saveContact(
      CareContact(id: 'c', userId: 'amina', name: 'Sami', relation: 'Brother', phone: '+216 55 000 418', createdAt: t0),
    );
    await store.savePlan(CarePlan(id: 'p', userId: 'amina', title: 'Asthma', steps: const ['Sit up'], updatedAt: t0));
    expect(info.medicalCard()!.holderName, 'Amina Ben Salah');
    expect(info.medicalCard()!.bloodType, 'O+');
    expect(info.emergencyContact()!.phone, '+21655000418', reason: 'dialable');
    expect(info.emergencyContact()!.displayPhone, '+216 55 000 418');
    expect(info.emergencyContact()!.name, 'Sami (brother)');
    expect(info.emergencyPlan(), isNull);
    await store.markReviewed('p');
    expect(info.emergencyPlan()!.title, 'Asthma');

    // Someone else signs in: none of Amina's details.
    session.value = const NomadSession(userId: 'sami', displayName: 'Sami');
    expect(info.medicalCard(), isNull);
    session.value = null;
    expect(info.emergencyContact(), isNull);
  });
}
