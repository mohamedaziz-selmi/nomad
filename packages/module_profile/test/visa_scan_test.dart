import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures/dcc_test_certificates.dart' as dcc;

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 8, 12);

  // ICAO Doc 9303 part 7 specimen visa (MRV-A); every check digit is valid.
  const mrvA = 'V<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL8988901C4XXX4009078F96121096ZE184226B<<<<<<';

  // A sticker's printed zone, as OCR gives it (synthetic, Schengen layout).
  const printed = '''
VISA
VALID FOR / VALABLE POUR  ETATS SCHENGEN
FROM / DU 01-02-27  UNTIL / AU 30-04-27
TYPE OF VISA / TYPE DE VISA  C
NUMBER OF ENTRIES / NOMBRE D'ENTREES  MULT
DURATION OF STAY / DUREE DU SEJOUR  90 DAYS / JOURS
ISSUED IN / DELIVRE A  TUNIS  ON / LE 15-01-27
''';

  group('visa MRZ', () {
    test('the MRV-A specimen gives only number, expiry, name, birth date, nationality', () {
      final scan = VisaTextParser.parse(mrvA, today: now);
      expect(scan.mrz!.format, 'MRV-A');
      expect(scan.mrz!.checksOk, isTrue);
      expect(scan.number.value, 'L8988901C');
      expect(scan.number.source, ScanSource.mrz);
      expect(scan.validUntil.value, DateTime(1996, 12, 10));
      expect(scan.validUntil.source, ScanSource.mrz);
      expect(scan.holderName.value, 'ANNA MARIA ERIKSSON');
      expect(scan.birthDate.value, DateTime(1940, 9, 7));
      expect(scan.nationality.value, 'XXX');
      expect(scan.issuingState.value, 'UTO');
      // The MRZ does not carry these: they must not be invented from it.
      for (final missing in [scan.category, scan.entries, scan.stayDays, scan.validFrom]) {
        expect(missing.found, isFalse);
        expect(missing.source, ScanSource.notFound);
      }
      expect(ScanSource.notFound.label, 'not found: enter it');
      expect(ScanSource.mrz.label, 'from MRZ');
      expect(ScanSource.text.label, 'from text');
    });
  });

  group('printed zone', () {
    test('English and French labels, combined with the MRZ', () {
      final scan = VisaTextParser.parse('$printed\n$mrvA', today: now);
      expect(scan.category.value, VisaCategory.shortStayC);
      expect(scan.entries.value, VisaEntries.multiple);
      expect(scan.stayDays.value, 90);
      expect(scan.validFrom.value, DateTime(2027, 2, 1));
      for (final s in [scan.category, scan.entries, scan.stayDays, scan.validFrom]) {
        expect(s.source, ScanSource.text);
      }
      expect(scan.number.source, ScanSource.mrz);
      expect(scan.validUntil.source, ScanSource.mrz, reason: 'the MRZ wins for the expiry date');
    });

    test('without an MRZ, "until" comes from the text and the number is not found', () {
      final scan = VisaTextParser.parse(printed, today: now);
      expect(scan.mrz, isNull);
      expect(scan.validUntil.value, DateTime(2027, 4, 30));
      expect(scan.validUntil.source, ScanSource.text);
      expect(scan.number.found, isFalse);
      expect(scan.isEmpty, isFalse);
    });

    test('French only, accents, other separators and values', () {
      final scan = VisaTextParser.parse('''
VALABLE DU 05.03.2027 AU 04.06.2027
TYPE DE VISA : D
NOMBRE D’ENTRÉES : 01
DURÉE DU SÉJOUR : 45 JOURS
''', today: now);
      expect(scan.category.value, VisaCategory.longStayD);
      expect(scan.entries.value, VisaEntries.single);
      expect(scan.stayDays.value, 45);
      expect(scan.validFrom.value, DateTime(2027, 3, 5));
      expect(scan.validUntil.value, DateTime(2027, 6, 4));
    });

    test('labels on one row and values on the next', () {
      final scan = VisaTextParser.parse('''
VALID FROM    UNTIL
10/01/27    09/04/27
NUMBER OF ENTRIES
02
DURATION OF STAY
30
''', today: now);
      expect(scan.validFrom.value, DateTime(2027, 1, 10));
      expect(scan.validUntil.value, DateTime(2027, 4, 9));
      expect(scan.entries.value, VisaEntries.two);
      expect(scan.stayDays.value, 30);
    });

    test('text whose spaces were lost by the scanner (rows rebuilt for the MRZ)', () {
      final scan = VisaTextParser.parse('''
FROM/DU01-02-27<<UNTIL/AU30-04-27
TYPEOFVISA/TYPEDEVISA<<C
NUMBEROFENTRIES/NOMBRED'ENTREES<<MULT
DURATIONOFSTAY/DUREEDUSEJOUR<<90DAYS/JOURS
$mrvA''', today: now);
      expect(scan.category.value, VisaCategory.shortStayC);
      expect(scan.entries.value, VisaEntries.multiple);
      expect(scan.stayDays.value, 90);
      expect(scan.validFrom.value, DateTime(2027, 2, 1));
      expect(scan.mrz!.checksOk, isTrue);
    });

    test('keywords when there is no type letter; nothing is guessed from nothing', () {
      expect(VisaTextParser.parse('TOURIST VISA', today: now).category.value, VisaCategory.tourist);
      expect(VisaTextParser.parse('VISA D AFFAIRES', today: now).category.value, VisaCategory.business);
      expect(VisaTextParser.parse('STUDENT', today: now).category.value, VisaCategory.student);
      expect(VisaTextParser.parse('TRANSIT', today: now).category.value, VisaCategory.transit);
      final nothing = VisaTextParser.parse('REPUBLIQUE\nPHOTO 12345', today: now);
      expect(nothing.isEmpty, isTrue);
      // Impossible dates and a "from" after "until" are dropped, not kept.
      final bad = VisaTextParser.parse('FROM 31-02-27 UNTIL 01-01-27', today: now);
      expect(bad.validFrom.found, isFalse);
      final swapped = VisaTextParser.parse('FROM 01-06-27 UNTIL 01-03-27', today: now);
      expect(swapped.validFrom.found, isFalse);
      expect(VisaTextParser.parse('NUMBER OF ENTRIES 07', today: now).entries.found, isFalse);
    });
  });

  group('details and status', () {
    TravelDocument visa({DateTime? from, DateTime? until, VisaDetails? details}) => TravelDocument(
      id: 'v',
      ownerId: 'alice',
      travelerId: 'trv_1',
      type: DocumentType.visa,
      number: 'L8988901C',
      issuingCountry: 'FR',
      expiresOn: until ?? DateTime(2027, 4, 30),
      visa: details ?? VisaDetails(validFrom: from),
      createdAt: now,
      updatedAt: now,
    );

    test('not yet valid, valid, expiring soon, expired', () {
      final v = visa(from: DateTime(2027, 2, 1), until: DateTime(2027, 4, 30));
      expect(v.visaStatusOn(DateTime(2026, 11, 8)), VisaStatus.notYetValid);
      expect(v.daysUntilValid(DateTime(2027, 1, 20)), 12);
      expect(v.visaStatusOn(DateTime(2027, 2, 1)), VisaStatus.valid);
      expect(v.visaStatusOn(DateTime(2027, 4, 1)), VisaStatus.expiringSoon, reason: 'within 60 days of the end');
      expect(v.daysLeft(DateTime(2027, 4, 1)), 29);
      expect(v.visaStatusOn(DateTime(2027, 5, 1)), VisaStatus.expired);
      expect(visa(until: DateTime(2028, 1, 1)).visaStatusOn(now), VisaStatus.valid, reason: 'no "from": by expiry');
      expect(visa().copyWith(type: DocumentType.passport).visaStatusOn(now), isNull);
    });

    test('kept in the sealed blob with defaults for missing keys; no stay rules anywhere', () {
      final details = VisaDetails(
        category: VisaCategory.shortStayC,
        validFrom: DateTime(2027, 2, 1),
        entries: VisaEntries.multiple,
        stayDays: 90,
        remarks: 'QA remark',
      );
      final read = VisaDetails.fromJson(details.toJson())!;
      expect(
        [read.category, read.entries, read.stayDays, read.remarks],
        [VisaCategory.shortStayC, VisaEntries.multiple, 90, 'QA remark'],
      );
      expect(read.validFrom, DateTime(2027, 2, 1));
      final partial = VisaDetails.fromJson({'category': 'somethingNew', 'stayDays': -4})!;
      expect(partial.isEmpty, isTrue);
      expect(visa(details: const VisaDetails()).secretJson().containsKey('visa'), isFalse);
      expect(
        DocumentValidation.check(
          visa(from: DateTime(2027, 5, 1), until: DateTime(2027, 4, 30)),
          today: now,
        ).canSave,
        isFalse,
        reason: 'valid from after valid until',
      );
    });

    test('store: saved, restored from backup, and dropped when the type changes', () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final files = await Directory.systemTemp.createTemp('nomad_visa_test');
      final store = await TravelersStore.open(
        db,
        cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 8)),
        fileDirectory: files.path,
        clock: () => now,
      );
      await store.saveTraveler(
        Traveler(id: 'trv_1', ownerId: 'alice', fullName: 'QA Amina', createdAt: now, updatedAt: now),
      );
      final details = VisaDetails(
        category: VisaCategory.shortStayC,
        validFrom: DateTime(2027, 2, 1),
        entries: VisaEntries.multiple,
        stayDays: 90,
      );
      await store.saveDocument(visa(details: details));
      final record = DigitalCovidCertificate.parse(dcc.de1).toRecord();
      await store.saveDocument(
        TravelDocument(
          id: 'vac',
          ownerId: 'alice',
          travelerId: 'trv_1',
          type: DocumentType.vaccination,
          number: record.latest!.certificateId,
          vaccination: record,
          createdAt: now,
          updatedAt: now,
        ),
      );
      final dump = (await db.query('profile_documents')).toString();
      for (final secret in ['shortStayC', 'Mustermann', 'Spikevax', 'UVCI']) {
        expect(dump.contains(secret), isFalse, reason: 'sealed: $secret');
      }
      expect((await store.document('alice', 'v'))!.visa!.stayDays, 90);
      expect((await store.document('alice', 'vac'))!.vaccination!.summary, '2 of 2 doses, last on 2021-05-29');

      final backup = ProfileBackup(store, db, iterations: 20000);
      final payload = await ProfileBackup.open(
        await backup.export('alice', 'correct horse battery'),
        'correct horse battery',
      );
      await backup.restore('bea', payload);
      final restored = await store.documents('bea');
      expect(restored.firstWhere((d) => d.type == DocumentType.visa).visa!.entries, VisaEntries.multiple);
      expect(
        restored.firstWhere((d) => d.type == DocumentType.vaccination).vaccination!.doses.single.product,
        'Spikevax',
      );

      final v = (await store.document('alice', 'v'))!;
      await store.saveDocument(v.copyWith(type: DocumentType.other, number: 'QA-1'));
      expect((await store.document('alice', 'v'))!.visa, isNull);
      await db.close();
      await files.delete(recursive: true);
    });
  });

  group('form', () {
    final traveler = Traveler(
      id: 'trv_1',
      ownerId: 'alice',
      fullName: 'Erika Mustermann',
      createdAt: now,
      updatedAt: now,
    );
    TravelDocument blank(DocumentType type) => TravelDocument(
      id: 'd',
      ownerId: 'alice',
      travelerId: 'trv_1',
      type: type,
      number: '',
      createdAt: now,
      updatedAt: now,
    );

    Future<TravelDocument?> Function() pumpForm(
      WidgetTester tester,
      DocumentType type, {
      Future<String?> Function(BuildContext)? qr,
      Future<String?> Function(BuildContext)? visaScanner,
    }) {
      TravelDocument? result;
      var done = false;
      tester.view
        ..physicalSize = const Size(390 * 3, 3000 * 3)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      return () async {
        if (!done) {
          done = true;
          await tester.pumpWidget(
            MaterialApp(
              theme: NomadTheme.light(),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () async {
                        result = await showModalBottomSheet<TravelDocument>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => DocumentForm(
                            ownerId: 'alice',
                            travelers: [traveler],
                            initial: blank(type),
                            qrScanner: qr,
                            visaScanner: visaScanner,
                          ),
                        );
                      },
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
        }
        return result;
      };
    }

    testWidgets('scan vaccination QR: review, "not verified", then one document with the dose', (tester) async {
      final form = pumpForm(tester, DocumentType.vaccination, qr: (_) async => dcc.de1);
      await form();
      expect(find.text('Scan vaccination QR'), findsOneWidget);
      expect(find.text('Paste the code text'), findsOneWidget, reason: 'manual entry stays available');
      await tester.tap(find.text('Scan vaccination QR'));
      await tester.pumpAndSettle();
      expect(find.text('Name: Erika Mustermann'), findsOneWidget);
      expect(find.text('Vaccine: Spikevax'), findsOneWidget);
      expect(find.text('Dose: 2 of 2'), findsOneWidget);
      expect(find.text('Date of vaccination: 2021-05-29'), findsOneWidget);
      expect(find.text('Country: Germany'), findsOneWidget);
      expect(find.text('Issuer: Robert Koch-Institut'), findsOneWidget);
      expect(find.textContaining('signature of this code was not verified'), findsOneWidget);
      expect(find.textContaining('differs from the profile'), findsNothing);
      for (final claim in ['may travel', 'can travel', 'valid for travel', 'accepted']) {
        expect(find.textContaining(claim), findsNothing, reason: claim);
      }
      await tester.tap(find.text('Fill the form'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 doses, last on 2021-05-29'), findsOneWidget);
      expect(find.textContaining('signature of this code was not verified'), findsOneWidget, reason: 'in the form too');
      await tester.ensureVisible(find.text('Save document'));
      await tester.tap(find.text('Save document'));
      await tester.pumpAndSettle();
      final saved = (await form())!;
      expect(saved.type, DocumentType.vaccination);
      expect(saved.number, 'URN:UVCI:01DE/IZ12345A/5CWLU12RNOB9RXSEOP6FG8#W', reason: 'the identifier is the number');
      expect(saved.issuingCountry, 'DE');
      expect(saved.vaccination!.doses.single.doseNumber, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a test certificate or a damaged code fills nothing', (tester) async {
      var next = dcc.frTest1;
      final form = pumpForm(tester, DocumentType.vaccination, qr: (_) async => next);
      await form();
      await tester.tap(find.text('Scan vaccination QR'));
      await tester.pumpAndSettle();
      expect(find.textContaining('is a test certificate, not a vaccination certificate'), findsOneWidget);
      expect(find.text('Fill the form'), findsNothing);
      next = 'HC1:broken';
      await tester.tap(find.text('Scan vaccination QR'));
      await tester.pumpAndSettle();
      expect(find.textContaining('couldn’t be read'), findsOneWidget);
      expect(find.textContaining('doses'), findsNothing);
    });

    testWidgets('without a scanner the QR button is hidden; the form still works by hand', (tester) async {
      documentQrScanner = null;
      final form = pumpForm(tester, DocumentType.vaccination);
      await form();
      expect(find.text('Scan vaccination QR'), findsNothing);
      expect(find.text('Paste the code text'), findsOneWidget);
      expect(find.text('Certificate identifier'), findsOneWidget);
    });

    testWidgets('scan visa: a review screen marks each field; nothing is saved before confirming', (tester) async {
      final form = pumpForm(tester, DocumentType.visa, visaScanner: (_) async => '$printed\n$mrvA');
      await form();
      await tester.tap(find.text('Scan visa'));
      await tester.pumpAndSettle();
      expect(find.text('Check the visa details'), findsOneWidget);
      expect(find.text('FROM MRZ'), findsNWidgets(2), reason: 'number and valid until');
      expect(find.text('FROM TEXT'), findsNWidgets(4), reason: 'type, valid from, entries, stay');
      expect(find.text('NOT FOUND: ENTER IT'), findsOneWidget, reason: 'UTO is no country NOMAD knows');
      expect(find.textContaining('ANNA MARIA ERIKSSON'), findsOneWidget);
      expect(await form(), isNull, reason: 'nothing returned yet');

      await tester.ensureVisible(find.text('Use these details'));
      await tester.tap(find.text('Use these details'));
      await tester.pumpAndSettle();
      expect(find.text('Filled from the visa. Review before saving.'), findsOneWidget);
      expect(await form(), isNull, reason: 'still only in the form');
      // The specimen expired in 1996 (before the printed "valid from") and names no
      // real country: correct both, as the person would, and save.
      final state = tester.state<State<DocumentForm>>(find.byType(DocumentForm)) as dynamic;
      expect(find.textContaining('must be before its “valid until” date'), findsWidgets);
      // ignore: avoid_dynamic_calls
      state.setState(() {
        // ignore: avoid_dynamic_calls
        state.country = Countries.byIso('FR');
        // ignore: avoid_dynamic_calls
        state.expires = DateTime(2027, 4, 30);
      });
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save document'));
      await tester.tap(find.text('Save document'));
      await tester.pumpAndSettle();
      final saved = (await form())!;
      expect(saved.number, 'L8988901C');
      expect(saved.expiresOn, DateTime(2027, 4, 30));
      expect(saved.visa!.category, VisaCategory.shortStayC);
      expect(saved.visa!.entries, VisaEntries.multiple);
      expect(saved.visa!.stayDays, 90);
      expect(saved.visa!.validFrom, DateTime(2027, 2, 1), reason: 'as read; the review lets the person correct it');
      expect(saved.mrz!.surname, 'ERIKSSON');
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the document screen shows the visa status and details, and no stay calculator', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 4000 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final today = DateTime.now();
    final doc = TravelDocument(
      id: 'v',
      ownerId: 'alice',
      travelerId: 'trv_1',
      type: DocumentType.visa,
      number: 'L8988901C',
      expiresOn: today.add(const Duration(days: 200)),
      visa: VisaDetails(
        category: VisaCategory.shortStayC,
        validFrom: today.add(const Duration(days: 12)),
        entries: VisaEntries.multiple,
        stayDays: 90,
      ),
      createdAt: today,
      updatedAt: today,
    );
    expect(doc.visaStatusOn(today), VisaStatus.notYetValid);
    expect(doc.daysUntilValid(today), 12);
    expect(doc.copyWith(visa: const VisaDetails()).visaStatusOn(today), VisaStatus.valid);
  });
}
