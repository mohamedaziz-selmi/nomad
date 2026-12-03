import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 8, 12);

  // ICAO Doc 9303 specimens (not real people).
  const passportMrz = 'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122F1204159ZE184226B<<<<<10';
  const visaMrz = 'V<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL8988901C4XXX4009078F96121096ZE184226B<<<<<<';

  MrzIdentity identity(String text) {
    final m = Mrz.parse(text, today: now)!;
    return MrzIdentity(
      surname: m.surname,
      givenNames: m.givenNames,
      birthDate: m.birthDate,
      nationality: m.nationality,
      sex: m.sex,
      format: m.format,
      checksOk: m.checksOk,
    );
  }

  TravelDocument doc(
    String id,
    DocumentType type, {
    MrzIdentity? mrz,
    DateTime? expires,
    String number = 'L898902C3',
    String holderId = 'trv_1',
    DocumentHolder holder = DocumentHolder.traveler,
  }) => TravelDocument(
    id: id,
    ownerId: 'alice',
    travelerId: holderId,
    holder: holder,
    type: type,
    number: number,
    issuingCountry: 'TN',
    expiresOn: expires ?? DateTime(2030, 1, 1),
    mrz: mrz,
    createdAt: now,
    updatedAt: now,
  );

  const tunisian = MrzIdentity(surname: 'BEN ALI', givenNames: 'AMINA', nationality: 'TUN', sex: 'F', checksOk: true);

  group('names', () {
    test('case, accents, hyphens, word order and MRZ fillers are ignored', () {
      expect(Consistency.sameName('Anna Maria Eriksson', 'ERIKSSON<<ANNA<MARIA'), isTrue);
      expect(Consistency.sameName('eriksson anna-maria', 'Anna Maria ERIKSSON'), isTrue);
      expect(Consistency.sameName('Zoé Élise Müller', 'MULLER ZOE ELISE'), isTrue);
      expect(Consistency.sameName('Jürgen Müller', 'MUELLER<<JUERGEN'), isTrue, reason: 'ICAO respelling');
      expect(Consistency.sameName("Amina Ben-Ali O'Neil", 'BEN ALI O NEIL AMINA'), isTrue);
      expect(Consistency.nameWords('ERIKSSON<<ANNA<MARIA'), ['ANNA', 'ERIKSSON', 'MARIA']);
    });

    test('different names differ; empty names are never equal', () {
      expect(Consistency.sameName('Anna Eriksson', 'Anna Maria Eriksson'), isFalse);
      expect(Consistency.sameName('Anna Eriksson', 'Anne Eriksson'), isFalse);
      expect(Consistency.sameName('', ''), isFalse);
      expect(Consistency.sameName('أمينة', 'AMINA'), isFalse);
    });
  });

  group('profile and passport', () {
    ConsistencyReport report({
      String name = 'Amina Ben Ali',
      DateTime? birth,
      String nationality = 'TN',
      MrzIdentity? mrz,
      bool companion = false,
    }) => Consistency.profileAndPassport(
      profileName: name,
      profileBirthDate: birth,
      profileNationality: nationality,
      passport: doc('p', DocumentType.passport, mrz: mrz),
      companion: companion,
    );

    test('MATCH on all three', () {
      final r = report(
        birth: DateTime(1990, 3, 2),
        mrz: MrzIdentity(
          surname: tunisian.surname,
          givenNames: tunisian.givenNames,
          birthDate: DateTime(1990, 3, 2),
          nationality: 'TUN',
        ),
      );
      expect(r.lines.map((l) => l.result), everyElement(ConsistencyResult.match));
      expect(r.lines.map((l) => l.field), [Consistency.name, Consistency.birthDate, Consistency.nationality]);
      expect(r.line(Consistency.nationality).explanation, contains('Tunisia'));
      expect(r.hasMismatch, isFalse);
    });

    test('MISMATCH is explained plainly, never as fraud', () {
      final r = report(
        name: 'Amina Benali',
        birth: DateTime(1990, 3, 2),
        nationality: 'FR',
        mrz: MrzIdentity(surname: 'BEN ALI', givenNames: 'AMINA', birthDate: DateTime(1990, 3, 12), nationality: 'TUN'),
      );
      expect(r.lines.map((l) => l.result), everyElement(ConsistencyResult.mismatch));
      expect(r.line(Consistency.birthDate).explanation, allOf(contains('1990-03-02'), contains('1990-03-12')));
      expect(r.line(Consistency.nationality).explanation, allOf(contains('France'), contains('Tunisia')));
      final text = [for (final l in r.lines) '${l.result.label} ${l.explanation}'].join(' ').toLowerCase();
      for (final word in ['fraud', 'fake', 'forged', 'suspicious', 'invalid', 'genuine', 'authentic']) {
        expect(text.contains(word), isFalse, reason: word);
      }
    });

    test('NOT COMPARED when the MRZ was never read or a side is missing', () {
      final unread = report();
      expect(unread.lines.map((l) => l.result), everyElement(ConsistencyResult.notCompared));
      expect(unread.lines.first.explanation, contains('hasn’t been read'));

      final partial = report(nationality: '', mrz: tunisian);
      expect(partial.line(Consistency.name).result, ConsistencyResult.match);
      expect(partial.line(Consistency.birthDate).result, ConsistencyResult.notCompared);
      expect(partial.line(Consistency.nationality).result, ConsistencyResult.notCompared);

      // UTO (Utopia) is the ICAO specimen state: not a country NOMAD knows.
      final specimen = report(name: 'Anna Maria Eriksson', birth: DateTime(1974, 8, 12), mrz: identity(passportMrz));
      expect(specimen.line(Consistency.name).result, ConsistencyResult.match);
      expect(specimen.line(Consistency.birthDate).result, ConsistencyResult.match);
      expect(specimen.line(Consistency.nationality).result, ConsistencyResult.notCompared);
      expect(specimen.line(Consistency.nationality).explanation, contains('UTO'));
    });

    test('a companion has only a name to compare', () {
      final r = report(mrz: tunisian, companion: true);
      expect(r.line(Consistency.name).result, ConsistencyResult.match);
      expect(r.line(Consistency.birthDate).result, ConsistencyResult.notCompared);
      expect(r.line(Consistency.nationality).result, ConsistencyResult.notCompared);
    });

    test('ICAO special codes map to the stored country', () {
      expect(Consistency.countryIso('D'), 'DE');
      expect(Consistency.countryIso('GBR'), 'GB');
      expect(Consistency.countryIso('TN'), 'TN');
      expect(Consistency.countryIso('Tunisia'), 'TN');
      expect(Consistency.countryIso('UTO'), isNull);
      expect(Consistency.countryIso(''), isNull);
    });
  });

  group('visa and passport', () {
    test('compared from both MRZs', () {
      final passport = doc('p', DocumentType.passport, mrz: identity(passportMrz));
      final visa = doc('v', DocumentType.visa, mrz: identity(visaMrz), number: 'L8988901C');
      final r = Consistency.visaAndPassport(visa, passport);
      expect(r.line(Consistency.name).result, ConsistencyResult.match);
      // The two ICAO specimens carry different birth dates and nationalities.
      expect(r.line(Consistency.birthDate).result, ConsistencyResult.mismatch);
      expect(r.line(Consistency.birthDate).explanation, allOf(contains('1940-09-07'), contains('1974-08-12')));
      expect(r.line(Consistency.nationality).result, ConsistencyResult.notCompared);
    });

    test('NOT COMPARED without a passport or without the MRZ', () {
      final visa = doc('v', DocumentType.visa, mrz: identity(visaMrz));
      expect(
        Consistency.visaAndPassport(visa, null).lines.map((l) => l.result),
        everyElement(ConsistencyResult.notCompared),
      );
      final r = Consistency.visaAndPassport(
        doc('v', DocumentType.visa),
        doc('p', DocumentType.passport, mrz: tunisian),
      );
      expect(r.lines.map((l) => l.result), everyElement(ConsistencyResult.notCompared));
      expect(r.lines.first.explanation, contains('the visa'));
    });

    test('a note when the passport expires before the visa ends', () {
      final passport = doc('p', DocumentType.passport, expires: DateTime(2027, 3, 1));
      final visa = doc('v', DocumentType.visa, expires: DateTime(2027, 6, 30));
      final note = Consistency.passportEndsBeforeVisa(visa, passport)!;
      expect(note, allOf(contains('2027-03-01'), contains('2027-06-30')));
      expect(Consistency.visaAndPassport(visa, passport).notes, [note]);
      expect(
        Consistency.passportEndsBeforeVisa(visa, doc('p', DocumentType.passport, expires: DateTime(2027, 6, 30))),
        isNull,
      );
    });

    test('for a person: the current passport, each visa, no archived documents', () {
      final old = doc('p0', DocumentType.passport, expires: DateTime(2025, 1, 1), mrz: tunisian);
      final current = doc('p1', DocumentType.passport, expires: DateTime(2031, 1, 1), mrz: tunisian);
      final archived = doc('p2', DocumentType.passport, expires: DateTime(2040, 1, 1)).copyWith(archivedAt: now);
      final docs = [old, current, archived, doc('v1', DocumentType.visa), doc('i', DocumentType.insurance)];
      expect(Consistency.currentPassport(docs)!.id, 'p1');
      final reports = Consistency.forPerson(
        profileName: 'Amina Ben Ali',
        profileBirthDate: null,
        profileNationality: 'TN',
        documents: docs,
      );
      expect(reports.map((r) => r.title), ['Profile and passport', 'Visa and passport']);
      expect(
        Consistency.forPerson(
          profileName: 'x',
          profileBirthDate: null,
          profileNationality: '',
          documents: [doc('i', DocumentType.insurance)],
        ),
        isEmpty,
      );
    });
  });

  group('storage', () {
    late Database db;
    late Directory files;
    late TravelersStore store;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      files = await Directory.systemTemp.createTemp('nomad_consistency_test');
      store = await TravelersStore.open(
        db,
        cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 3)),
        fileDirectory: files.path,
        clock: () => now,
      );
      await store.saveTraveler(
        Traveler(id: 'trv_1', ownerId: 'alice', fullName: 'Anna Maria Eriksson', createdAt: now, updatedAt: now),
      );
    });
    tearDown(() async {
      await db.close();
      if (files.existsSync()) await files.delete(recursive: true);
    });

    test('the MRZ data is kept encrypted with the document and survives an edit', () async {
      await store.saveDocument(doc('p', DocumentType.passport, mrz: identity(passportMrz)));
      final read = (await store.document('alice', 'p'))!;
      expect(read.mrz!.surname, 'ERIKSSON');
      expect(read.mrz!.givenNames, 'ANNA MARIA');
      expect(read.mrz!.birthDate, DateTime(1974, 8, 12));
      expect(read.mrz!.nationality, 'UTO');
      expect(read.mrz!.sex, 'F');
      expect(read.mrz!.format, 'TD3');
      expect(read.mrz!.checksOk, isTrue);
      final dump = (await db.query('profile_documents')).toString();
      for (final secret in ['ERIKSSON', 'ANNA', '1974', 'UTO']) {
        expect(dump.contains(secret), isFalse, reason: 'sealed: $secret');
      }
      await store.saveDocument(read.copyWith(notes: 'renew in spring'));
      expect((await store.document('alice', 'p'))!.mrz!.surname, 'ERIKSSON');
      expect((await store.versions('alice', 'p')).single.document.mrz!.surname, 'ERIKSSON');
    });

    test('a row written before the MRZ was kept still loads', () async {
      await store.saveDocument(doc('p', DocumentType.passport));
      final read = (await store.document('alice', 'p'))!;
      expect(read.mrz, isNull);
      expect(read.secretJson().containsKey('mrz'), isFalse, reason: 'old rows and new rows look the same');
      expect(MrzIdentity.fromJson('garbage'), isNull);
      expect(MrzIdentity.fromJson({'surname': 7, 'birthDate': '1974-02-31'})!.birthDate, isNull);
    });

    test('backup and restore carry the MRZ data; an old backup without it restores', () async {
      await store.saveDocument(doc('p', DocumentType.passport, mrz: identity(passportMrz)));
      await store.saveDocument(doc('v', DocumentType.visa, number: 'L8988901C'));
      final backup = ProfileBackup(store, db, iterations: 20000);
      final payload = await ProfileBackup.open(
        await backup.export('alice', 'correct horse battery'),
        'correct horse battery',
      );
      await backup.restore('bea', payload);
      final restored = await store.documents('bea');
      final passport = restored.firstWhere((d) => d.type == DocumentType.passport);
      expect(passport.mrz!.fullName, 'ANNA MARIA ERIKSSON');
      expect(passport.mrz!.birthDate, DateTime(1974, 8, 12));
      expect(restored.firstWhere((d) => d.type == DocumentType.visa).mrz, isNull);

      // A backup made before this version: no "mrz" key anywhere.
      for (final d in (payload['documents']! as List).cast<Map<Object?, Object?>>()) {
        (d['secret']! as Map).remove('mrz');
      }
      await backup.restore('cleo', payload);
      expect((await store.documents('cleo')).map((d) => d.mrz), everyElement(isNull));
    });
  });

  group('screens', () {
    Future<void> withStore(
      WidgetTester tester,
      Future<void> Function(TravelersStore store, LocalAccounts accounts) body,
    ) async {
      tester.view
        ..physicalSize = const Size(390 * 3, 3000 * 3)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final accounts = LocalAccounts.inMemory(MemoryKeyValueStore());
      await accounts.continueOffline();
      late Database db;
      late Directory files;
      late TravelersStore store;
      await tester.runAsync(() async {
        db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
        files = await Directory.systemTemp.createTemp('nomad_consistency_widget');
        store = await TravelersStore.open(
          db,
          cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 7)),
          fileDirectory: files.path,
        );
      });
      await body(store, accounts);
      await tester.runAsync(() async {
        await db.close();
        await files.delete(recursive: true);
      });
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('the document and traveler screens show MATCH, MISMATCH and NOT COMPARED', (tester) async {
      await withStore(tester, (store, accounts) async {
        const owner = LocalAccounts.offlineId;
        final today = DateTime.now();
        await tester.runAsync(() async {
          await store.saveTraveler(
            Traveler(
              id: 'trv_1',
              ownerId: owner,
              fullName: 'Anna Maria Eriksson',
              dateOfBirth: DateTime(1974, 8, 13),
              nationality: 'TN',
              createdAt: today,
              updatedAt: today,
            ),
          );
          await store.saveDocument(
            TravelDocument(
              id: 'doc_p',
              ownerId: owner,
              travelerId: 'trv_1',
              type: DocumentType.passport,
              number: 'L898902C3',
              issuingCountry: 'TN',
              expiresOn: DateTime(today.year + 1, 1, 1),
              mrz: identity(passportMrz),
              createdAt: today,
              updatedAt: today,
            ),
          );
          await store.saveDocument(
            TravelDocument(
              id: 'doc_v',
              ownerId: owner,
              travelerId: 'trv_1',
              type: DocumentType.visa,
              number: 'L8988901C',
              expiresOn: DateTime(today.year + 2, 1, 1),
              createdAt: today,
              updatedAt: today,
            ),
          );
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: NomadTheme.light(),
            home: DocumentScreen(store: store, accounts: accounts, ownerId: owner, documentId: 'doc_p'),
          ),
        );
        await settle(tester);
        expect(find.text('CONSISTENCY'), findsOneWidget);
        expect(find.text('Profile and passport'), findsOneWidget);
        expect(find.text('MATCH'), findsOneWidget, reason: 'name');
        expect(find.text('MISMATCH'), findsOneWidget, reason: 'birth date differs by a day');
        expect(find.text('NOT COMPARED'), findsOneWidget, reason: 'UTO is not a known country');
        expect(find.textContaining('1974-08-13'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            key: const ValueKey('traveler'),
            theme: NomadTheme.dark(),
            home: TravelerScreen(store: store, accounts: accounts, ownerId: owner, travelerId: 'trv_1'),
          ),
        );
        await settle(tester);
        expect(find.text('CONSISTENCY'), findsOneWidget);
        expect(find.text('Profile and passport'), findsOneWidget);
        expect(find.text('Visa and passport'), findsOneWidget);
        expect(find.textContaining('before the visa ends'), findsOneWidget);
        expect(find.text('NOT COMPARED'), findsNWidgets(4), reason: 'nationality, and the unread visa');
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('no clipping at 200% text', (tester) async {
      await withStore(tester, (store, accounts) async {
        const owner = LocalAccounts.offlineId;
        final today = DateTime.now();
        await tester.runAsync(() async {
          await store.saveTraveler(
            Traveler(id: 'trv_1', ownerId: owner, fullName: 'Amina Benali', createdAt: today, updatedAt: today),
          );
          await store.saveDocument(
            TravelDocument(
              id: 'doc_p',
              ownerId: owner,
              travelerId: 'trv_1',
              type: DocumentType.passport,
              number: 'L898902C3',
              issuingCountry: 'TN',
              expiresOn: DateTime(today.year + 1, 1, 1),
              mrz: tunisian,
              createdAt: today,
              updatedAt: today,
            ),
          );
        });
        tester.view.physicalSize = const Size(320 * 3, 6000 * 3);
        await tester.pumpWidget(
          MaterialApp(
            theme: NomadTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: DocumentScreen(store: store, accounts: accounts, ownerId: owner, documentId: 'doc_p'),
          ),
        );
        await settle(tester);
        expect(find.text('MISMATCH'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'no overflow');
      });
    });

    testWidgets('after an MRZ read, offers the birth date to a traveler who has none', (tester) async {
      await withStore(tester, (store, accounts) async {
        const owner = LocalAccounts.offlineId;
        final today = DateTime.now();
        late Traveler traveler;
        await tester.runAsync(() async {
          traveler = await store.saveTraveler(
            Traveler(id: 'trv_1', ownerId: owner, fullName: 'Anna Maria Eriksson', createdAt: today, updatedAt: today),
          );
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: NomadTheme.light(),
            home: TravelerScreen(store: store, accounts: accounts, ownerId: owner, travelerId: traveler.id),
          ),
        );
        await settle(tester);
        await tester.tap(find.text('Add document'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Type MRZ'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, passportMrz);
        await tester.tap(find.text('Read'));
        await tester.pumpAndSettle();
        expect(find.text('Date of birth: 1974-08-12'), findsOneWidget);
        await tester.tap(find.text('Fill the form'));
        await tester.pumpAndSettle();
        expect(find.textContaining('are kept with this document'), findsOneWidget);
        // The specimen expired long ago and "UTO" is no country: complete the form by hand.
        final form = tester.state<State<DocumentForm>>(find.byType(DocumentForm)) as dynamic;
        // ignore: avoid_dynamic_calls
        form.setState(() {
          // ignore: avoid_dynamic_calls
          form.country = Countries.byIso('SE');
          // ignore: avoid_dynamic_calls
          form.expires = DateTime(today.year + 5, 1, 1);
        });
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save document'));
        await tester.tap(find.text('Save document'));
        await settle(tester);
        expect(find.text('Add birth date 1974-08-12 to this traveler?'), findsOneWidget);
        await tester.tap(find.text('Add'));
        await settle(tester);
        late Traveler after;
        late TravelDocument saved;
        await tester.runAsync(() async {
          after = (await store.traveler(owner, traveler.id))!;
          saved = (await store.documents(owner)).single;
        });
        expect(after.dateOfBirth, DateTime(1974, 8, 12));
        expect(saved.mrz!.surname, 'ERIKSSON');
        expect(tester.takeException(), isNull);
      });
    });
  });
}
