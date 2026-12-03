import 'package:flutter/foundation.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Trips implements TripAccess {
  _Trips(this.byOwner);
  final Map<String, List<OwnedTrip>> byOwner;
  @override
  Future<List<OwnedTrip>> tripsOwnedBy(String userId) async => byOwner[userId] ?? const [];
  @override
  final Listenable changes = ChangeNotifier();
}

void main() {
  sqfliteFfiInit();
  late Database db;
  late Directory files;
  late TravelersStore store;
  final key = List<int>.generate(32, (i) => i * 7 % 256);
  final now = DateTime(2026, 11, 8, 12);

  Traveler traveler(
    String id,
    String owner, {
    String name = 'Amina Ben Ali',
    bool primary = false,
    DateTime? birth,
    String? guardian,
  }) => Traveler(
    id: id,
    ownerId: owner,
    fullName: name,
    primary: primary,
    dateOfBirth: birth,
    guardianId: guardian,
    createdAt: now,
    updatedAt: now,
  );

  TravelDocument passport(
    String id,
    String owner,
    String travelerId, {
    String number = 'X1234567',
    DateTime? expires,
  }) => TravelDocument(
    // Synthetic test passport: every passport needs an expiry date.
    id: id,
    ownerId: owner,
    travelerId: travelerId,
    type: DocumentType.passport,
    number: number,
    issuingCountry: 'Tunisia',
    expiresOn: expires ?? now.add(const Duration(days: 365 * 5)),
    createdAt: now,
    updatedAt: now,
  );

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    files = await Directory.systemTemp.createTemp('nomad_vault_test');
    store = await TravelersStore.open(
      db,
      cipher: ProfileCipher.fromRootKey(key),
      fileDirectory: files.path,
      clock: () => now,
    );
  });
  tearDown(() async {
    await db.close();
    if (files.existsSync()) await files.delete(recursive: true);
  });

  test('traveler CRUD, one primary per account, account isolation', () async {
    await store.saveTraveler(traveler('t1', 'alice'));
    await store.saveTraveler(traveler('t2', 'alice', name: 'Sami', primary: true));
    final list = await store.travelers('alice');
    expect(list.where((t) => t.primary).map((t) => t.id), ['t2']);
    expect(await store.travelers('bob'), isEmpty);
    await expectLater(store.saveTraveler(traveler('t1', 'bob')), throwsA(isA<ProfileRecordException>()));
    await store.deleteTraveler('alice', 't2');
    expect((await store.travelers('alice')).single.primary, isTrue, reason: 'a primary always remains');
  });

  test('nothing personal is stored in plain text', () async {
    await store.saveTraveler(traveler('t1', 'alice', name: 'Amina Secretname'));
    await store.saveDocument(passport('d1', 'alice', 't1', number: 'PASS99887'));
    final dump = [
      for (final table in ['profile_travelers', 'profile_documents']) ...await db.query(table),
    ].toString();
    expect(dump.contains('Secretname'), isFalse);
    expect(dump.contains('PASS99887'), isFalse);
    expect((await store.document('alice', 'd1'))?.number, 'PASS99887');
  });

  test('without a device key the wallet refuses to store anything', () async {
    final plain = await TravelersStore.open(db, fileDirectory: files.path);
    expect(plain.secure, isFalse);
    await expectLater(plain.saveTraveler(traveler('t9', 'alice')), throwsA(isA<ProfileRecordException>()));
  });

  test('guardians must be the account’s own travelers, never themselves', () async {
    await store.saveTraveler(traveler('parent', 'alice'));
    await store.saveTraveler(
      traveler('child', 'alice', name: 'Child', birth: DateTime(2018, 1, 1), guardian: 'parent'),
    );
    expect((await store.traveler('alice', 'child'))!.isMinorOn(now), isTrue);
    await expectLater(
      store.saveTraveler(traveler('child', 'alice', guardian: 'child')),
      throwsA(isA<ProfileRecordException>()),
    );
    await store.saveTraveler(traveler('x', 'bob'));
    await expectLater(
      store.saveTraveler(traveler('child', 'alice', guardian: 'x')),
      throwsA(isA<ProfileRecordException>()),
    );
  });

  test('documents: CRUD, expiry states, duplicates, versions', () async {
    await store.saveTraveler(traveler('t1', 'alice'));
    await store.saveDocument(passport('d1', 'alice', 't1', expires: now.add(const Duration(days: 400))));
    await expectLater(
      store.saveDocument(passport('d2', 'alice', 't1', number: 'x 1234567')),
      throwsA(isA<ProfileRecordException>()),
      reason: 'same number, normalised',
    );
    await expectLater(store.saveDocument(passport('d3', 'alice', 'not-mine')), throwsA(isA<ProfileRecordException>()));
    final soon = passport('d1', 'alice', 't1', expires: now.add(const Duration(days: 30)));
    await store.saveDocument(soon);
    final doc = (await store.document('alice', 'd1'))!;
    expect(doc.stateOn(now), DocumentState.expiringSoon);
    expect(doc.daysLeft(now), 30);
    expect(passport('z', 'a', 't', expires: now.subtract(const Duration(days: 1))).stateOn(now), DocumentState.expired);
    expect((await store.versions('alice', 'd1')).single.document.expiresOn, now.add(const Duration(days: 400)));
    expect(await store.documents('bob'), isEmpty);
    await store.deleteDocument('bob', 'd1');
    expect(await store.document('alice', 'd1'), isNotNull, reason: 'another account cannot delete it');
  });

  test('pages are encrypted files, readable only by the owner or an active share with files', () async {
    await store.saveTraveler(traveler('t1', 'alice'));
    await store.saveDocument(passport('d1', 'alice', 't1'));
    final bytes = Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      ...List.generate(61, (i) => i),
    ]); // a JPEG header + synthetic bytes
    final page = await store.addPage('alice', 'd1', bytes);
    final onDisk = files.listSync(recursive: true).whereType<File>().single.readAsBytesSync();
    expect(onDisk, isNot(equals(bytes)));
    expect(await store.readPage('alice', page.id), bytes);
    await expectLater(store.readPage('bob', page.id), throwsA(isA<ProfileRecordException>()));
    final share = await store.shareDocument(
      'alice',
      'd1',
      granteeId: 'bob',
      validFor: const Duration(days: 1),
      includeFiles: true,
    );
    expect(await store.readPage('bob', page.id), bytes);
    expect((await store.sharedWith('bob')).single.$2.number, 'X1234567');
    await store.revokeShare('alice', share.id);
    await expectLater(store.readPage('bob', page.id), throwsA(isA<ProfileRecordException>()));
    expect(await store.sharedWith('bob'), isEmpty);
    final history = await store.accessHistory('alice', 'd1');
    expect(
      history.map((a) => a.action),
      containsAll([DocumentAction.shared, DocumentAction.viewedByShare, DocumentAction.shareRevoked]),
    );
    await store.deleteDocument('alice', 'd1');
    expect(files.listSync(recursive: true).whereType<File>(), isEmpty, reason: 'files go with the document');
  });

  test('companions: CRUD, duplicate prevention, search, isolation', () async {
    final c = Companion(
      id: 'c1',
      ownerId: 'alice',
      fullName: 'Youssef',
      phone: '+21620123456',
      relationship: CompanionRelationship.friend,
      createdAt: now,
      updatedAt: now,
    );
    await store.saveCompanion(c);
    await expectLater(
      store.saveCompanion(
        Companion(
          id: 'c2',
          ownerId: 'alice',
          fullName: ' youssef ',
          phone: '+21620123456',
          relationship: CompanionRelationship.colleague,
          createdAt: now,
          updatedAt: now,
        ),
      ),
      throwsA(isA<ProfileRecordException>()),
    );
    expect((await store.companions('alice', query: 'yous')).single.medicalProfessional, isFalse);
    expect(await store.companions('bob'), isEmpty);
    await store.deleteCompanion('alice', 'c1');
    expect(await store.companions('alice'), isEmpty);
  });

  test('trip assignment is off without trip ownership, and validated with it', () async {
    await store.saveCompanion(
      Companion(
        id: 'c1',
        ownerId: 'alice',
        fullName: 'Y',
        relationship: CompanionRelationship.friend,
        createdAt: now,
        updatedAt: now,
      ),
    );
    final a = TripAssignment(
      id: 'a1',
      ownerId: 'alice',
      tripId: 'trip-1',
      companionId: 'c1',
      role: AssignmentRole.companion,
      createdAt: now,
    );
    await expectLater(store.saveAssignment(a), throwsA(isA<ProfileRecordException>()));

    final withTrips = await TravelersStore.open(
      db,
      cipher: ProfileCipher.fromRootKey(key),
      fileDirectory: files.path,
      clock: () => now,
      tripAccess: _Trips({
        'alice': [
          OwnedTrip(id: 'trip-1', title: 'Lisbon', startDate: DateTime(2026, 12, 1), endDate: DateTime(2026, 12, 7)),
        ],
      }),
    );
    await withTrips.saveAssignment(a);
    await expectLater(
      withTrips.saveAssignment(
        TripAssignment(
          id: 'a2',
          ownerId: 'alice',
          tripId: 'trip-1',
          companionId: 'c1',
          role: AssignmentRole.guardian,
          createdAt: now,
        ),
      ),
      throwsA(isA<ProfileRecordException>()),
      reason: 'duplicate',
    );
    await expectLater(
      withTrips.saveAssignment(
        TripAssignment(
          id: 'a3',
          ownerId: 'alice',
          tripId: 'someone-elses',
          companionId: 'c1',
          role: AssignmentRole.companion,
          createdAt: now,
        ),
      ),
      throwsA(isA<ProfileRecordException>()),
    );
    await expectLater(
      withTrips.saveAssignment(
        TripAssignment(
          id: 'a4',
          ownerId: 'alice',
          tripId: 'trip-1',
          companionId: 'c1',
          role: AssignmentRole.companion,
          startsOn: DateTime(2026, 11, 1),
          createdAt: now,
        ),
      ),
      throwsA(isA<ProfileRecordException>()),
      reason: 'dates outside the trip',
    );
    expect(await withTrips.assignments('alice', tripId: 'trip-1'), hasLength(1));
  });

  test('erasing an account removes every record, file and share made to it', () async {
    await store.saveTraveler(traveler('t1', 'alice'));
    await store.saveDocument(passport('d1', 'alice', 't1'));
    await store.addPage('alice', 'd1', Uint8List.fromList([0xFF, 0xD8, 0xFF, 1, 2, 3]));
    await store.saveTraveler(traveler('t2', 'bob'));
    await store.saveDocument(passport('d2', 'bob', 't2', number: 'B1234567'));
    await store.shareDocument('bob', 'd2', granteeId: 'alice', validFor: const Duration(hours: 2));
    await store.eraseUserData('alice');
    for (final table in [
      'profile_travelers',
      'profile_documents',
      'profile_document_pages',
      'profile_document_access',
    ]) {
      expect(
        await db.query(table, where: 'owner_id = ?', whereArgs: ['alice']),
        isEmpty,
        reason: table,
      );
    }
    expect(await db.query('profile_document_shares', where: 'grantee_id = ?', whereArgs: ['alice']), isEmpty);
    expect(files.listSync(recursive: true).whereType<File>(), isEmpty);
    expect(await store.travelers('bob'), hasLength(1));
  });
}
