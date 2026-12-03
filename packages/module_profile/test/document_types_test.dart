import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 8, 12);

  TravelDocument doc(DocumentType type, String number, {DateTime? expires, String id = 'd'}) => TravelDocument(
    id: id,
    ownerId: 'alice',
    travelerId: 'trv_1',
    type: type,
    number: number,
    expiresOn: expires,
    createdAt: now,
    updatedAt: now,
  );

  group('document types', () {
    test('every type has a label, an icon, an expiry rule and a warn-before period', () {
      for (final type in DocumentType.values) {
        expect(type.label, isNotEmpty);
        expect(type.numberLabel, isNotEmpty);
        expect(documentTypeIcon(type), isA<IconData>());
        expect(type.warnBefore.inDays, greaterThan(0));
      }
      expect(DocumentType.values.map((t) => t.label), containsAll(['Residence permit', 'Vaccination certificate']));
      expect(DocumentType.travelAuthorisation.label, 'Travel authorisation');
      expect(DocumentType.birthCertificate.hasExpiry, isFalse);
      expect(DocumentType.values.where((t) => !t.hasExpiry), [DocumentType.birthCertificate]);
      expect(DocumentType.passport.warnBefore.inDays, 183, reason: 'unchanged');
      expect(DocumentType.visa.warnBefore.inDays, 60, reason: 'unchanged');
      expect(DocumentType.residencePermit.warnBefore.inDays, 90);
      expect(DocumentType.travelAuthorisation.warnBefore.inDays, 30);
      expect(DocumentType.residencePermit.hasMrz, isTrue);
      expect(DocumentType.birthCertificate.hasMrz, isFalse);
      expect(DocumentType.values.map((t) => t.name), isNot(contains('prescription')), reason: 'they belong to Care');
    });

    test('a stored type the app does not know reads as other', () {
      expect(DocumentType.parse('laissezPasser'), DocumentType.other);
      expect(DocumentType.parse(null), DocumentType.other);
      expect(DocumentType.parse(42), DocumentType.other);
      expect(DocumentType.parse('residencePermit'), DocumentType.residencePermit);
      expect(DocumentType.parse('birthCertificate'), DocumentType.birthCertificate);
    });

    test('number rules per type', () {
      bool ok(DocumentType t, String n, {DateTime? expires}) =>
          DocumentValidation.check(doc(t, n, expires: expires), today: now).formatOk;
      expect(ok(DocumentType.residencePermit, 'RP1234567'), isTrue);
      expect(ok(DocumentType.residencePermit, 'RP-123'), isFalse);
      expect(ok(DocumentType.residencePermit, 'AB12'), isFalse);
      expect(ok(DocumentType.vaccination, 'URN:UVCI:01:NL:187/37512422923'), isTrue);
      expect(ok(DocumentType.vaccination, '01/IT/ABC#4'), isTrue);
      expect(ok(DocumentType.vaccination, 'A!'), isFalse);
      expect(ok(DocumentType.travelAuthorisation, 'QA12345678901234'), isTrue);
      expect(ok(DocumentType.travelAuthorisation, 'QA-1'), isFalse);
      expect(ok(DocumentType.birthCertificate, '1974/0812-QA'), isTrue);
      expect(ok(DocumentType.visa, 'VISA-0042'), isTrue, reason: 'unchanged');
    });

    test('a birth certificate has no expiry; the others keep theirs optional', () {
      final birth = DocumentValidation.check(doc(DocumentType.birthCertificate, 'QA-1974-0812'), today: now);
      expect(birth.canSave, isTrue);
      expect(birth.state, DocumentState.noExpiry);
      final withDate = DocumentValidation.check(
        doc(DocumentType.birthCertificate, 'QA-1974-0812', expires: DateTime(2030)),
        today: now,
      );
      expect(withDate.canSave, isFalse);
      expect(withDate.problems.single, contains('no expiry date'));
      for (final type in [DocumentType.residencePermit, DocumentType.vaccination, DocumentType.travelAuthorisation]) {
        expect(DocumentValidation.check(doc(type, 'QA1234567'), today: now).canSave, isTrue, reason: type.name);
      }
      // 80 days left: inside a residence permit's 90 days, outside an authorisation's 30.
      final in80 = now.add(const Duration(days: 80));
      expect(doc(DocumentType.residencePermit, 'RP1234567', expires: in80).stateOn(now), DocumentState.expiringSoon);
      expect(doc(DocumentType.travelAuthorisation, 'QA1234567', expires: in80).stateOn(now), DocumentState.valid);
    });
  });

  group('store', () {
    late Database db;
    late Directory files;
    late TravelersStore store;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      files = await Directory.systemTemp.createTemp('nomad_types_test');
      store = await TravelersStore.open(
        db,
        cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 9)),
        fileDirectory: files.path,
        clock: () => now,
      );
      await store.saveTraveler(
        Traveler(id: 'trv_1', ownerId: 'alice', fullName: 'QA Amina', createdAt: now, updatedAt: now),
      );
    });
    tearDown(() async {
      await db.close();
      if (files.existsSync()) await files.delete(recursive: true);
    });

    test('the new types are saved, filtered and read back', () async {
      await store.saveDocument(doc(DocumentType.residencePermit, 'rp 1234567', expires: DateTime(2028), id: 'd1'));
      await store.saveDocument(doc(DocumentType.vaccination, 'urn:uvci:01:nl:187/37512422923', id: 'd2'));
      await store.saveDocument(doc(DocumentType.travelAuthorisation, 'QA12345678901234', id: 'd3'));
      await store.saveDocument(doc(DocumentType.birthCertificate, '1974/0812', id: 'd4'));
      expect((await store.documents('alice')).map((d) => d.type).toSet(), {
        DocumentType.residencePermit,
        DocumentType.vaccination,
        DocumentType.travelAuthorisation,
        DocumentType.birthCertificate,
      });
      final permit = (await store.documents('alice', type: DocumentType.residencePermit)).single;
      expect(permit.number, 'RP1234567');
      expect((await store.document('alice', 'd2'))!.number, 'URN:UVCI:01:NL:187/37512422923');
      expect((await store.document('alice', 'd4'))!.expiresOn, isNull);
      await expectLater(
        store.saveDocument(doc(DocumentType.birthCertificate, '1974/0812', expires: DateTime(2030), id: 'd5')),
        throwsA(isA<ProfileRecordException>()),
      );
    });

    test('a row with a type from a newer version still loads, as other', () async {
      await store.saveDocument(doc(DocumentType.other, 'QA-777', id: 'd1'));
      await db.update('profile_documents', {'type': 'seamanBook'}, where: 'id = ?', whereArgs: ['d1']);
      final read = (await store.documents('alice')).single;
      expect(read.type, DocumentType.other);
      expect(read.number, 'QA-777');
    });

    test('a backup with old and unknown types restores; nothing is dropped', () async {
      await store.saveDocument(doc(DocumentType.insurance, 'QA-INS-1', id: 'd1'));
      await store.saveDocument(doc(DocumentType.residencePermit, 'RP1234567', id: 'd2'));
      final backup = ProfileBackup(store, db, iterations: 20000);
      final payload = await ProfileBackup.open(
        await backup.export('alice', 'correct horse battery'),
        'correct horse battery',
      );
      // As an older or newer app would have written it.
      final documents = (payload['documents']! as List).cast<Map<Object?, Object?>>();
      documents.firstWhere((d) => d['id'] == 'd2')['type'] = 'somethingNew';
      final restored = await backup.restore('bea', payload);
      expect(restored.documents, 2);
      final types = (await store.documents('bea')).map((d) => d.type).toSet();
      expect(types, {DocumentType.insurance, DocumentType.other});
    });
  });

  testWidgets('the form asks no expiry date for a birth certificate', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 1600 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final traveler = Traveler(id: 'trv_1', ownerId: 'alice', fullName: 'QA Amina', createdAt: now, updatedAt: now);
    Future<void> show(TravelDocument initial) async {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(initial.type),
          theme: NomadTheme.light(),
          home: Scaffold(
            body: DocumentForm(ownerId: 'alice', travelers: [traveler], initial: initial),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(doc(DocumentType.birthCertificate, '1974/0812'));
    expect(find.text('Certificate or register number'), findsOneWidget);
    expect(find.textContaining('doesn’t expire'), findsOneWidget);
    expect(find.text('Expiry date (if any)'), findsNothing);
    expect(find.text('Type MRZ'), findsNothing);

    await show(doc(DocumentType.residencePermit, 'RP1234567', expires: DateTime(2028)));
    expect(find.text('Permit number'), findsOneWidget);
    expect(find.text('Expiry date (if any)'), findsOneWidget);
    expect(find.text('Type MRZ'), findsOneWidget, reason: 'a permit card has an MRZ');
    expect(tester.takeException(), isNull);
  });
}
