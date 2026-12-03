import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 8, 12);

  Future<(Database, Directory, TravelersStore)> phone(int keyByte) async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final files = await Directory.systemTemp.createTemp('nomad_phone_$keyByte');
    final store = await TravelersStore.open(
      db,
      cipher: ProfileCipher.fromRootKey(List<int>.filled(32, keyByte)),
      fileDirectory: files.path,
      clock: () => now,
    );
    return (db, files, store);
  }

  test('encrypted backup moves an account to another phone, safely and without duplicates', () async {
    final (dbA, filesA, a) = await phone(1);
    await a.saveTraveler(
      Traveler(
        id: 'trv_p',
        ownerId: 'alice',
        fullName: 'QA Parent',
        nationality: 'TN',
        phone: '+21620123456',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await a.saveTraveler(
      Traveler(
        id: 'trv_c',
        ownerId: 'alice',
        fullName: 'QA Child',
        dateOfBirth: DateTime(2018, 5, 1),
        guardianId: 'trv_p',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await a.saveCompanion(
      Companion(
        id: 'cmp_1',
        ownerId: 'alice',
        fullName: 'QA Friend',
        phone: '+33612345678',
        relationship: CompanionRelationship.friend,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await a.saveDocument(
      TravelDocument(
        id: 'doc_p',
        ownerId: 'alice',
        travelerId: 'trv_p',
        type: DocumentType.passport,
        number: 'QA1234567',
        issuingCountry: 'TN',
        expiresOn: DateTime(2030, 1, 1),
        createdAt: now,
        updatedAt: now,
      ),
    );
    await a.saveDocument(
      TravelDocument(
        id: 'doc_c',
        ownerId: 'alice',
        travelerId: 'cmp_1',
        holder: DocumentHolder.companion,
        type: DocumentType.visa,
        number: 'VISA-0042',
        issuingCountry: 'FR',
        expiresOn: DateTime(2027, 6, 1),
        createdAt: now,
        updatedAt: now,
      ),
    );
    final page = Uint8List.fromList([0xFF, 0xD8, 0xFF, 7, 7, 7]);
    await a.addPage('alice', 'doc_p', page);

    final backupA = ProfileBackup(a, dbA, iterations: 20000);
    await expectLater(backupA.export('alice', 'short'), throwsA(isA<BackupException>()));
    final file = await backupA.export('alice', 'correct horse battery', now: now);
    final text = utf8.decode(file);
    expect(text.contains('QA Parent'), isFalse, reason: 'the file is encrypted');
    expect(text.contains('QA1234567'), isFalse);
    expect(jsonDecode(text)['version'], ProfileBackup.version);

    // Wrong password and damaged files are refused before anything is imported.
    await expectLater(ProfileBackup.open(file, 'wrong password!'), throwsA(isA<BackupException>()));
    final damaged = Uint8List.fromList(file)..[file.length - 10] ^= 0x01;
    await expectLater(ProfileBackup.open(damaged, 'correct horse battery'), throwsA(isA<BackupException>()));
    await expectLater(
      ProfileBackup.open(Uint8List.fromList(utf8.encode('not a backup')), 'x'),
      throwsA(isA<BackupException>()),
    );

    // Another phone, another device key, another account.
    final (dbB, filesB, b) = await phone(2);
    final payload = await ProfileBackup.open(file, 'correct horse battery');
    final summary = ProfileBackup.summarize(payload);
    expect([summary.travelers, summary.companions, summary.documents, summary.pages], [2, 1, 2, 1]);
    final restored = await ProfileBackup(b, dbB).restore('bea', payload);
    expect(restored.skippedDuplicates, 0);
    expect((await b.travelers('bea')).map((t) => t.fullName).toSet(), {'QA Parent', 'QA Child'});
    // Same phone here (shared test database), so ids already used by "alice" were
    // remapped: relationships must follow the new ids.
    final restoredTravelers = await b.travelers('bea');
    final parent = restoredTravelers.firstWhere((t) => t.fullName == 'QA Parent');
    final child = restoredTravelers.firstWhere((t) => t.fullName == 'QA Child');
    expect(parent.id, isNot('trv_p'));
    expect(child.guardianId, parent.id, reason: 'relationships kept');
    final friend = (await b.companions('bea')).single;
    final companionDocs = await b.documents('bea', travelerId: friend.id, holder: DocumentHolder.companion);
    expect(companionDocs.single.number, 'VISA-0042', reason: 'ownership kept');
    final passport = (await b.documents('bea', travelerId: parent.id, holder: DocumentHolder.traveler)).single;
    final pages = await b.pages('bea', passport.id);
    expect(await b.readPage('bea', pages.single.id), page, reason: 'files re-encrypted with the new phone key');
    // Alice's originals are untouched.
    expect((await a.travelers('alice')).length, 2);

    // Restoring again adds nothing.
    final again = await ProfileBackup(b, dbB).restore('bea', payload);
    expect(again.travelers + again.companions + again.documents, 0);
    expect(again.skippedDuplicates, greaterThan(0));
    expect(await b.documents('bea'), hasLength(2));

    for (final (db, dir) in [(dbA, filesA), (dbB, filesB)]) {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
