import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final now = DateTime(2026, 11, 8, 12);

  TravelDocument doc({
    DocumentType type = DocumentType.passport,
    String number = 'QA123456',
    String country = 'TN',
    DateTime? issued,
    DateTime? expires,
  }) => TravelDocument(
    id: 'd',
    ownerId: 'o',
    travelerId: 't',
    type: type,
    number: number,
    issuingCountry: country,
    issuedOn: issued,
    expiresOn: expires,
    createdAt: now,
    updatedAt: now,
  );

  group('document validation', () {
    test('a well-formed passport passes; format and information are separate answers', () {
      final ok = DocumentValidation.check(
        doc(issued: DateTime(2022, 1, 10), expires: DateTime(2032, 1, 9)),
        today: now,
      );
      expect(ok.canSave, isTrue);
      expect(ok.formatOk, isTrue);
      expect(ok.state, DocumentState.valid);
      final badFormat = DocumentValidation.check(
        doc(number: 'AB-1', expires: DateTime(2030)),
        today: now,
      );
      expect(badFormat.formatOk, isFalse);
      expect(badFormat.canSave, isFalse);
    });

    test('impossible or inconsistent dates and missing required fields are refused', () {
      expect(DocumentValidation.check(doc(expires: null), today: now).problems.single, contains('expiry'));
      expect(
        DocumentValidation.check(
          doc(country: '', expires: DateTime(2030)),
          today: now,
        ).canSave,
        isFalse,
      );
      expect(
        DocumentValidation.check(
          doc(issued: DateTime(2027), expires: DateTime(2030)),
          today: now,
        ).canSave,
        isFalse,
      );
      expect(
        DocumentValidation.check(
          doc(issued: DateTime(2025), expires: DateTime(2024)),
          today: now,
        ).canSave,
        isFalse,
      );
      expect(
        DocumentValidation.check(
          doc(issued: DateTime(2000), expires: DateTime(2026)),
          today: now,
        ).canSave,
        isFalse,
        reason: 'a 26-year passport is not plausible',
      );
      final beforeBirth = DocumentValidation.check(
        doc(issued: DateTime(1990), expires: DateTime(2030)),
        today: now,
        birthDate: DateTime(1995),
      );
      expect(beforeBirth.canSave, isFalse);
    });

    test('expired and expiring documents can be saved but are flagged', () {
      final expired = DocumentValidation.check(
        doc(issued: DateTime(2014), expires: DateTime(2024, 1, 1)),
        today: now,
      );
      expect(expired.canSave, isTrue);
      expect(expired.state, DocumentState.expired);
      expect(expired.warnings.single, contains('expired'));
      final soon = DocumentValidation.check(
        doc(issued: DateTime(2017), expires: DateTime(2027, 1, 15)),
        today: now,
      );
      expect(soon.state, DocumentState.expiringSoon);
    });
  });

  group('MRZ (ICAO 9303)', () {
    test('the ICAO specimen passport parses with valid check digits', () {
      const specimen = 'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122F1204159ZE184226B<<<<<10';
      final m = Mrz.parse(specimen, today: now)!;
      expect(m.format, 'TD3');
      expect(m.checksOk, isTrue, reason: m.failedChecks.join(', '));
      expect(m.documentNumber, 'L898902C3');
      expect(m.surname, 'ERIKSSON');
      expect(m.givenNames, 'ANNA MARIA');
      expect(m.birthDate, DateTime(1974, 8, 12));
      expect(m.expiryDate, DateTime(2012, 4, 15));
      expect(m.sex, 'F');
      expect(Mrz.checkDigit('L898902C3'), 6);
    });

    test('a changed character breaks the check digits', () {
      const tampered = 'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C46UTO7408122F1204159ZE184226B<<<<<10';
      final m = Mrz.parse(tampered, today: now)!;
      expect(m.checksOk, isFalse);
      expect(m.failedChecks, contains('document number'));
    });

    test('ICAO specimen ID cards (TD1, TD2) and visa (MRV-A) parse', () {
      final td1 = Mrz.parse(
        'I<UTOD231458907<<<<<<<<<<<<<<<\n7408122F1204159UTO<<<<<<<<<<<6\nERIKSSON<<ANNA<MARIA<<<<<<<<<<',
        today: now,
      )!;
      expect((td1.format, td1.checksOk, td1.documentNumber, td1.surname), ('TD1', true, 'D23145890', 'ERIKSSON'));
      expect(td1.expiryDate, DateTime(2012, 4, 15));

      final td2 = Mrz.parse('I<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<\nD231458907UTO7408122F1204159<<<<<<<6', today: now)!;
      expect((td2.format, td2.checksOk, td2.documentNumber, td2.givenNames), ('TD2', true, 'D23145890', 'ANNA MARIA'));
      expect(td2.isPassport || td2.isVisa, isFalse);

      final visa = Mrz.parse(
        'V<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL8988901C4XXX4009078F96121096ZE184226B<<<<<<',
        today: now,
      )!;
      expect((visa.format, visa.checksOk, visa.isVisa, visa.documentNumber), ('MRV-A', true, true, 'L8988901C'));
      expect(visa.birthDate, DateTime(1940, 9, 7));
    });

    test('common OCR misreads are corrected and listed, and the check digits then pass', () {
      // As ML Kit may return it: spaces, «, a line 3 short, filler read as K,
      // O for 0 in the expiry date.
      const ocr =
          'PASSPORT  PASSEPORT\n'
          'P<UTO ERIKSSON«<ANNA<MARIA<<<<<<<KK<<<<<<<\n'
          'L898902C36UTO7408122F12O4159ZE184226B<<<<<10';
      final m = Mrz.parse(ocr, today: now)!;
      expect(m.checksOk, isTrue, reason: m.failedChecks.join(', '));
      expect(m.documentNumber, 'L898902C3');
      expect(m.expiryDate, DateTime(2012, 4, 15));
      expect(m.surname, 'ERIKSSON');
      expect(m.givenNames, 'ANNA MARIA', reason: 'filler K is not part of the name');
      expect(m.corrections.join('; '), contains('expiry date: 12O4159 → 1204159'));
      expect(m.corrections.join('; '), contains('filler'));
    });

    test('rows rebuilt from what ML Kit returned on the phone for the specimen parse', () {
      // Logged on the emulator: the first line split in two, its long run of '<' dropped.
      final text = Mrz.rowsFromPieces([
        (left: 46.0, top: 179.0, right: 1045.0, bottom: 207.0, text: 'L898902C36UTO7408122F1204159ZE184226B<<<««10'),
        (left: 45.0, top: 88.0, right: 690.0, bottom: 123.0, text: 'P<UTOERIKSSON< <ANNA<MARIA<««.'),
        (left: 1004.0, top: 96.0, right: 1042.0, bottom: 118.0, text: '<<'),
      ]);
      expect(text.split('\n'), hasLength(2), reason: 'two rows, top to bottom');
      final m = Mrz.parse(text, today: now)!;
      expect(m.checksOk, isTrue, reason: m.failedChecks.join(', '));
      expect((m.documentNumber, m.surname, m.givenNames), ('L898902C3', 'ERIKSSON', 'ANNA MARIA'));
    });

    test('a short names line (filler dropped) is padded when the number line fits', () {
      final m = Mrz.parse('P<UTOERIKSSON<<ANNA<MARIA\nL898902C36UTO7408122F1204159ZE184226B<<<<<10', today: now)!;
      expect((m.format, m.checksOk, m.givenNames), ('TD3', true, 'ANNA MARIA'));
    });

    test('a name ending in K keeps it; an unclear number is left as read', () {
      const frank = 'P<UTODOE<<FRANK<<<<<<<<<<<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122M1204159ZE184226B<<<<<10';
      expect(Mrz.parse(frank, today: now)!.givenNames, 'FRANK');
      // Letters and digits are both valid in a number: a misread is never guessed away.
      final misread = Mrz.parse(
        'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL8989O2C36UTO7408122F1204159ZE184226B<<<<<10',
        today: now,
      )!;
      expect(misread.documentNumber, 'L8989O2C3');
      expect(misread.failedChecks, contains('document number'));
      expect(misread.corrections, isEmpty);
    });

    test('text that is not an MRZ gives null; country codes map to the shared list', () {
      expect(Mrz.parse('hello world'), isNull);
      expect(Mrz.country('TUN')?.iso, 'TN');
      expect(Mrz.country('D')?.iso, 'DE');
    });
  });

  group('companion documents and attachments', () {
    sqfliteFfiInit();
    late Database db;
    late Directory files;
    late TravelersStore store;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      files = await Directory.systemTemp.createTemp('nomad_docs_test');
      store = await TravelersStore.open(
        db,
        cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 9)),
        fileDirectory: files.path,
        clock: () => now,
      );
      await store.saveTraveler(
        Traveler(id: 'trv_main', ownerId: 'alice', fullName: 'QA Main Traveler', createdAt: now, updatedAt: now),
      );
      await store.saveCompanion(
        Companion(
          id: 'cmp_1',
          ownerId: 'alice',
          fullName: 'QA Companion',
          relationship: CompanionRelationship.friend,
          createdAt: now,
          updatedAt: now,
        ),
      );
    });
    tearDown(() async {
      await db.close();
      if (files.existsSync()) await files.delete(recursive: true);
    });

    TravelDocument companionPassport(String id, {String number = 'QC765432', String holderId = 'cmp_1'}) =>
        TravelDocument(
          id: id,
          ownerId: 'alice',
          travelerId: holderId,
          holder: DocumentHolder.companion,
          type: DocumentType.passport,
          number: number,
          issuingCountry: 'FR',
          expiresOn: DateTime(2031, 3, 1),
          createdAt: now,
          updatedAt: now,
        );

    test('a companion has their own documents, never mixed with the main traveler’s', () async {
      await store.saveDocument(companionPassport('doc_c1'));
      await store.saveDocument(companionPassport('doc_c2', number: 'QC111222').copyWithType(DocumentType.visa));
      expect(await store.documents('alice', travelerId: 'trv_main', holder: DocumentHolder.traveler), isEmpty);
      final theirs = await store.documents('alice', travelerId: 'cmp_1', holder: DocumentHolder.companion);
      expect(theirs, hasLength(2));
      expect(theirs.every((d) => d.holder == DocumentHolder.companion), isTrue);
      expect(await store.holderName('alice', theirs.first), 'QA Companion');
      await expectLater(
        store.saveDocument(companionPassport('doc_x', holderId: 'cmp_unknown')),
        throwsA(isA<ProfileRecordException>()),
      );
    });

    test('deleting a companion removes their documents and encrypted files', () async {
      await store.saveDocument(companionPassport('doc_c1'));
      await store.addPage('alice', 'doc_c1', Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34]));
      expect((await store.pages('alice', 'doc_c1')).single.isPdf, isTrue);
      await store.deleteCompanion('alice', 'cmp_1');
      expect(await store.documents('alice'), isEmpty);
      expect(files.listSync(recursive: true).whereType<File>(), isEmpty);
    });

    test('attachments must really be JPEG, PNG or PDF (checked from the bytes)', () async {
      await store.saveDocument(companionPassport('doc_c1'));
      await expectLater(
        store.addPage('alice', 'doc_c1', Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<ProfileRecordException>()),
      );
      final png = await store.addPage('alice', 'doc_c1', Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0]));
      expect(png.mime, 'image/png');
    });

    test('an invalid passport is refused before saving, with a clear message', () async {
      await expectLater(
        store.saveDocument(companionPassport('doc_bad', number: 'AB')),
        throwsA(isA<ProfileRecordException>().having((e) => e.message, 'message', contains('6 to 9'))),
      );
    });
  });
}

extension on TravelDocument {
  TravelDocument copyWithType(DocumentType t) => TravelDocument(
    id: id,
    ownerId: ownerId,
    travelerId: travelerId,
    holder: holder,
    type: t,
    number: number,
    issuingCountry: issuingCountry,
    expiresOn: expiresOn,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}
