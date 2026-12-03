import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';

import 'fixtures/dcc_test_certificates.dart' as dcc;

Uint8List hex(String h) =>
    Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

void main() {
  group('Base45 (RFC 9285)', () {
    test('the RFC’s test vectors', () {
      expect(Base45.encode(utf8.encode('AB')), 'BB8');
      expect(Base45.encode(utf8.encode('Hello!!')), '%69 VD92EX0');
      expect(Base45.encode(utf8.encode('base-45')), 'UJCLQE7W581');
      expect(utf8.decode(Base45.decode('QED8WEX0')), 'ietf!');
      expect(utf8.decode(Base45.decode('BB8')), 'AB');
      expect(utf8.decode(Base45.decode('%69 VD92EX0')), 'Hello!!');
      expect(Base45.decode(''), isEmpty);
    });

    test('every byte value round-trips, odd and even lengths', () {
      final all = Uint8List.fromList(List.generate(256, (i) => i));
      expect(Base45.decode(Base45.encode(all)), all);
      expect(Base45.decode(Base45.encode(all.sublist(0, 255))), all.sublist(0, 255));
      expect(Base45.decode('FGW'), [0xFF, 0xFF], reason: '65535 is the largest valid triple');
    });

    test('invalid input is rejected', () {
      expect(() => Base45.decode('GGW'), throwsFormatException, reason: '65536');
      expect(() => Base45.decode('::'), throwsFormatException, reason: 'a pair above 255');
      expect(() => Base45.decode('A'), throwsFormatException, reason: 'a lone character');
      expect(() => Base45.decode('ab8'), throwsFormatException, reason: 'lower case is outside the alphabet');
      expect(() => Base45.decode('BB8='), throwsFormatException);
    });
  });

  group('CBOR (RFC 8949)', () {
    test('the RFC’s appendix A examples', () {
      expect(Cbor.decode(hex('00')), 0);
      expect(Cbor.decode(hex('17')), 23);
      expect(Cbor.decode(hex('1818')), 24);
      expect(Cbor.decode(hex('1903e8')), 1000);
      expect(Cbor.decode(hex('1a000f4240')), 1000000);
      expect(Cbor.decode(hex('1b000000e8d4a51000')), 1000000000000);
      expect(Cbor.decode(hex('20')), -1);
      expect(Cbor.decode(hex('3863')), -100);
      expect(Cbor.decode(hex('390103')), -260, reason: 'the hcert claim key');
      expect(Cbor.decode(hex('f4')), false);
      expect(Cbor.decode(hex('f5')), true);
      expect(Cbor.decode(hex('f6')), isNull);
      expect(Cbor.decode(hex('f93c00')), 1.0);
      expect(Cbor.decode(hex('f93e00')), 1.5);
      expect(Cbor.decode(hex('f97bff')), 65504.0);
      expect(Cbor.decode(hex('f90001')), closeTo(5.960464477539063e-8, 1e-20));
      expect(Cbor.decode(hex('f9c400')), -4.0);
      expect(Cbor.decode(hex('fa47c35000')), 100000.0);
      expect(Cbor.decode(hex('fb3ff199999999999a')), 1.1);
      expect(Cbor.decode(hex('4401020304')), [1, 2, 3, 4]);
      expect(Cbor.decode(hex('60')), '');
      expect(Cbor.decode(hex('6449455446')), 'IETF');
      expect(Cbor.decode(hex('62c3bc')), 'ü');
      expect(Cbor.decode(hex('83010203')), [1, 2, 3]);
      expect(Cbor.decode(hex('8301820203820405')), [
        1,
        [2, 3],
        [4, 5],
      ]);
      expect(Cbor.decode(hex('a201020304')), {1: 2, 3: 4});
      expect(Cbor.decode(hex('a26161016162820203')), {
        'a': 1,
        'b': [2, 3],
      });
      final tagged = Cbor.decode(hex('c11a514b67b0'))! as CborTagged;
      expect(tagged.tag, 1);
      expect(tagged.value, 1363896240);
    });

    test('indefinite lengths', () {
      expect(Cbor.decode(hex('5f42010243030405ff')), [1, 2, 3, 4, 5]);
      expect(Cbor.decode(hex('7f657374726561646d696e67ff')), 'streaming');
      expect(Cbor.decode(hex('9f018202039f0405ffff')), [
        1,
        [2, 3],
        [4, 5],
      ]);
      expect(Cbor.decode(hex('bf61610161629f0203ffff')), {
        'a': 1,
        'b': [2, 3],
      });
    });

    test('damaged input is rejected, never read past the end', () {
      for (final bad in ['', '18', '1903', '44010203', '6449', '8301', 'a20102', 'ff', '1c', '9f01', 'c1', '0000']) {
        expect(() => Cbor.decode(hex(bad)), throwsFormatException, reason: bad);
      }
      expect(() => Cbor.decode(hex('62c328')), throwsFormatException, reason: 'not UTF-8');
      expect(() => Cbor.decode(hex('9b00000000ffffffff')), throwsFormatException, reason: 'a huge array length');
      expect(() => Cbor.decode(hex('81' * 40 + '00')), throwsFormatException, reason: 'nested too deep');
      expect(
        () => Cbor.decode(
          hex(
            'a1820102'
            '03',
          ),
        ),
        throwsFormatException,
        reason: 'an array as a map key',
      );
    });
  });

  group('EU Digital COVID Certificate', () {
    // Public test certificates from the EU's dgc-testdata repository:
    // AT/2DCode/raw/1.json, DE/2DCode/raw/1.json, SE/2DCode/raw/1.json (vaccination)
    // and FR/2DCode/raw/DCC_Test_0001.json (a test certificate).

    test('AT/2DCode/raw/1.json: first of two doses', () {
      final c = DigitalCovidCertificate.parse(dcc.at1);
      expect(c.kind, HealthCertificateKind.vaccination);
      expect(c.holderName, 'Gabriele Musterfrau-Gößinger');
      expect(c.standardName, 'GABRIELE MUSTERFRAU GOESSINGER');
      expect(c.birthDate, '1998-02-26');
      expect(c.schemaVersion, '1.0.0');
      expect(c.issuerCountry, 'AT');
      expect(c.signatureAlgorithm, -7, reason: 'ES256, read from the protected header');
      expect(c.signatureVerified, isFalse);
      final d = c.doses.single;
      expect(d.productCode, 'EU/1/20/1528');
      expect(d.product, 'Comirnaty');
      expect([d.doseNumber, d.totalDoses], [1, 2]);
      expect(d.date, DateTime(2021, 2, 18));
      expect(d.country, 'AT');
      expect(d.issuer, 'Ministry of Health, Austria');
      expect(d.certificateId, 'URN:UVCI:01:AT:10807843F94AEE0EE5093FBC254BD813#B');
      expect(c.issuedAt!.toUtc().year, 2021);
      expect(c.expiresAt!.isAfter(c.issuedAt!), isTrue);
    });

    test('DE/2DCode/raw/1.json: second of two doses', () {
      final c = DigitalCovidCertificate.parse(dcc.de1);
      expect(c.holderName, 'Erika Mustermann');
      expect(c.birthDate, '1964-08-12');
      expect(c.issuerCountry, 'DE');
      final d = c.doses.single;
      expect(d.product, 'Spikevax');
      expect([d.doseNumber, d.totalDoses], [2, 2]);
      expect(d.date, DateTime(2021, 5, 29));
      expect(d.country, 'DE');
      expect(d.issuer, 'Robert Koch-Institut');
      expect(d.certificateId, 'URN:UVCI:01DE/IZ12345A/5CWLU12RNOB9RXSEOP6FG8#W');
      expect(c.toRecord().summary, '2 of 2 doses, last on 2021-05-29');
    });

    test('SE/2DCode/raw/1.json: schema 1.3.0, accented name', () {
      final c = DigitalCovidCertificate.parse(dcc.se1);
      expect(c.holderName, 'Oscar Lövström');
      expect(c.standardName, 'OSCAR LOEVSTROEM');
      expect(c.birthDate, '1958-11-11');
      expect(c.schemaVersion, '1.3.0');
      final d = c.doses.single;
      expect(d.product, 'Vaxzevria');
      expect([d.doseNumber, d.totalDoses], [2, 2]);
      expect(d.date, DateTime(2021, 5, 18));
      expect(d.certificateId, 'URN:UVCI:01:SE:EHM/V100000024GI5HM');
    });

    test('FR/2DCode/raw/DCC_Test_0001.json: a test certificate is told apart', () {
      final c = DigitalCovidCertificate.parse(dcc.frTest1);
      expect(c.kind, HealthCertificateKind.test);
      expect(c.doses, isEmpty);
      expect(c.holderName, 'Test');
      expect(c.birthDate, '2009-02-28');
    });

    test('the certificate identifiers are valid document numbers', () {
      final now = DateTime(2026, 11, 8);
      for (final text in [dcc.at1, dcc.de1, dcc.se1]) {
        final id = DigitalCovidCertificate.parse(text).doses.single.certificateId;
        final check = DocumentValidation.check(
          TravelDocument(
            id: 'd',
            ownerId: 'o',
            travelerId: 't',
            type: DocumentType.vaccination,
            number: id,
            createdAt: now,
            updatedAt: now,
          ),
          today: now,
        );
        expect(check.canSave, isTrue, reason: id);
      }
    });

    test('whitespace around the code and a lower-case prefix are accepted', () {
      expect(DigitalCovidCertificate.parse('  \n${dcc.de1}\n').holderName, 'Erika Mustermann');
      expect(DigitalCovidCertificate.parse('hc1:${dcc.de1.substring(4)}').holderName, 'Erika Mustermann');
      expect(DigitalCovidCertificate.looksLikeOne(dcc.at1), isTrue);
      expect(DigitalCovidCertificate.looksLikeOne('https://example.org'), isFalse);
    });

    test('anything else is refused with a plain sentence that never repeats the code', () {
      String message(String text) {
        try {
          DigitalCovidCertificate.parse(text);
        } on HealthCertificateException catch (e) {
          return e.message;
        }
        fail('accepted: ${text.length} characters');
      }

      expect(message(''), contains('no code'));
      expect(message('https://example.org/x'), contains('HC1:'));
      expect(message('HC1:'), contains('damaged'));
      expect(message('HC1:NOT BASE45 ???'), contains('damaged'));
      expect(message(dcc.de1.substring(0, dcc.de1.length - 40)), contains('damaged'), reason: 'truncated');
      expect(message('HC1:${'A' * 5000}'), contains('too long'));
      // Valid Base45 + zlib, but not a COSE message.
      final notCose = 'HC1:${Base45.encode(ZLibCodec().encode(utf8.encode('{"hello":"world"}')))}';
      expect(message(notCose), contains('damaged'));
      // A COSE_Sign1 whose payload has no health certificate claim.
      final empty = 'HC1:${Base45.encode(ZLibCodec().encode(hex('d28443a10126a043a1010240')))}';
      expect(message(empty), contains('no EU Digital COVID Certificate'));
      for (final text in [dcc.de1.substring(0, 300), notCose]) {
        final m = message(text);
        expect(m.contains('Mustermann') || m.contains(text.substring(4, 30)), isFalse);
      }
    });

    test('untagged, CWT-tagged and uncompressed messages are read too', () {
      final cose = Uint8List.fromList(ZLibCodec().decode(Base45.decode(dcc.de1.substring(4))));
      expect(cose[0], 0xD2, reason: 'tag 18: COSE_Sign1');
      final untagged = cose.sublist(1);
      final cwtTagged = Uint8List.fromList([0xD8, 0x3D, ...cose]);
      for (final message in [untagged, cwtTagged]) {
        final text = 'HC1:${Base45.encode(ZLibCodec().encode(message))}';
        expect(DigitalCovidCertificate.parse(text).holderName, 'Erika Mustermann');
      }
      expect(DigitalCovidCertificate.parse('HC1:${Base45.encode(cose)}').holderName, 'Erika Mustermann');
    });

    test('product codes map to names; unknown ones stay as written', () {
      expect(DigitalCovidCertificate.productName('EU/1/20/1525'), 'Jcovden');
      expect(DigitalCovidCertificate.productName('EU/1/21/1618'), 'Nuvaxovid');
      expect(DigitalCovidCertificate.productName('QA-NEW-1'), 'QA-NEW-1');
    });
  });

  group('one document, a list of doses', () {
    test('two codes of the same person merge into "2 of 2 doses"', () {
      // Same series for the sake of the test: dose 1 (AT file) then dose 2 (DE file).
      final first = DigitalCovidCertificate.parse(dcc.at1).toRecord();
      final second = DigitalCovidCertificate.parse(dcc.de1).toRecord();
      expect(first.summary, '1 of 2 doses, last on 2021-02-18');
      final both = first.merge(second);
      expect(both.doses.map((d) => d.doseNumber), [1, 2]);
      expect(both.summary, '2 of 2 doses, last on 2021-05-29');
      expect(both.latest!.certificateId, 'URN:UVCI:01DE/IZ12345A/5CWLU12RNOB9RXSEOP6FG8#W');
      // Scanning the same code again adds nothing; order doesn't matter.
      expect(both.merge(second).doses, hasLength(2));
      expect(second.merge(first).doses.map((d) => d.doseNumber), [1, 2]);
      expect(both.without(both.doses.first).summary, '2 of 2 doses, last on 2021-05-29');
    });

    test('the record is kept in the sealed blob and reads back; old rows have none', () {
      final now = DateTime(2026, 11, 8);
      final record = DigitalCovidCertificate.parse(dcc.at1)
          .toRecord()
          .merge(DigitalCovidCertificate.parse(dcc.de1).toRecord());
      final doc = TravelDocument(
        id: 'd',
        ownerId: 'o',
        travelerId: 't',
        type: DocumentType.vaccination,
        number: record.latest!.certificateId,
        vaccination: record,
        createdAt: now,
        updatedAt: now,
      );
      final json = (jsonDecode(jsonEncode(doc.secretJson())) as Map).cast<String, Object?>();
      expect((json['vaccination']! as Map)['signatureVerified'], isFalse);
      final read = TravelDocument.fromParts(
        id: 'd',
        ownerId: 'o',
        travelerId: 't',
        type: DocumentType.vaccination,
        createdAt: now,
        updatedAt: now,
        secret: json,
      );
      expect(read.vaccination!.summary, '2 of 2 doses, last on 2021-05-29');
      expect(read.vaccination!.doses.first.product, 'Comirnaty');
      expect(read.vaccination!.holderName, 'Erika Mustermann');
      final old = TravelDocument.fromParts(
        id: 'd',
        ownerId: 'o',
        travelerId: 't',
        type: DocumentType.vaccination,
        createdAt: now,
        updatedAt: now,
        secret: const {'number': 'QA-1'},
      );
      expect(old.vaccination, isNull);
      expect(old.secretJson().containsKey('vaccination'), isFalse);
      expect(VaccinationRecord.fromJson({'doses': 'x'})!.doses, isEmpty);
    });
  });
}
