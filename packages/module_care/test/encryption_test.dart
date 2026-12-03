import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final t0 = DateTime(2026, 11, 1, 14, 20);
  final key = List<int>.generate(32, (i) => i * 7 % 256);

  Future<Database> fresh() async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('nomad-crypt-');
    final db = await databaseFactoryFfi.openDatabase('${dir.path}${Platform.pathSeparator}nomad.db');
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    return db;
  }

  /// Every text value in Care's and Iroh's tables, as stored.
  Future<String> raw(Database db) async {
    final out = StringBuffer();
    for (final t in [
      CareStore.basicsTable,
      CareStore.itemsTable,
      CareStore.medicationsTable,
      CareStore.contactsTable,
      CareStore.incidentsTable,
      'iroh_lines',
    ]) {
      for (final r in await db.query(t)) {
        out.writeln(r.values.join(' | '));
      }
    }
    return out.toString();
  }

  Future<void> fill(CareStore s) async {
    await s.saveBasics('u', bloodType: 'O+', notes: 'Inhaler in my left pocket');
    await s.saveItem(
      HealthItem(
        id: 'a',
        userId: 'u',
        kind: HealthItemKind.allergy,
        name: 'Penicillin',
        severity: Severity.severe,
        createdAt: t0,
      ),
    );
    await s.saveMedication(Medication(id: 'm', userId: 'u', name: 'Ventolin', dose: '2 puffs', createdAt: t0));
    await s.saveContact(CareContact(id: 'c', userId: 'u', name: 'Sami', phone: '+216 55 000 418', createdAt: t0));
    final i = Incident(
      id: 'i',
      userId: 'u',
      title: 'Bee sting',
      symptoms: 'swollen lips',
      latitude: 38.7124,
      longitude: -9.1393,
      happenedAt: t0,
      createdAt: t0,
      updatedAt: t0,
    );
    await s.saveIncident(i);
    await s.addPhoto(i, Uint8List.fromList([1, 2, 3, 4, 5]));
    await s.conversations.addLine('x', 'u', fromIroh: false, text: 'My ankle hurts', at: t0);
  }

  test('with the phone key, medical text and photos are stored encrypted, and read back', () async {
    final db = await fresh();
    var store = await CareStore.open(db, cipher: CareCipher(key));
    await fill(store);
    final stored = await raw(db);
    for (final secret in [
      'Inhaler',
      'Penicillin',
      'Ventolin',
      'Sami',
      '+216',
      'Bee sting',
      'swollen',
      '38.71',
      'ankle',
    ]) {
      expect(stored, isNot(contains(secret)), reason: '"$secret" must not be stored in plain text');
    }
    expect(stored, contains('O+'), reason: 'a checked code stays readable');
    final photo = (await db.query(CareStore.incidentPhotosTable)).single['bytes']! as Uint8List;
    expect(photo.take(4), 'ENC1'.codeUnits);

    store = await CareStore.open(db, cipher: CareCipher(key));
    final r = store.recordFor('u');
    expect(
      (r.basics.notes, r.allergies.single.name, r.medications.single.dose),
      ('Inhaler in my left pocket', 'Penicillin', '2 puffs'),
    );
    expect(r.contacts.single.phone, '+216 55 000 418');
    expect(store.incidentById('i')!.latitude, 38.7124);
    expect(await store.photo(store.photoIds('i').single), [1, 2, 3, 4, 5]);
    expect(store.conversations.forUser('u').single.lines.single.text, 'My ankle hurts');
  });

  test('records from before the key are encrypted once, on the first start with it', () async {
    final db = await fresh();
    await fill(await CareStore.open(db));
    expect(await raw(db), contains('Penicillin'), reason: 'written before encryption existed');

    final store = await CareStore.open(db, cipher: CareCipher(key));
    expect(await raw(db), isNot(contains('Penicillin')));
    expect(store.recordFor('u').allergies.single.name, 'Penicillin');
    expect(await store.photo(store.photoIds('i').single), [1, 2, 3, 4, 5]);
  });
}
