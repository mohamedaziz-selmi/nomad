import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'traveler_models.dart';

/// The code couldn't be read as an EU Digital COVID Certificate. [message]
/// is a sentence for the person; it never contains what was in the code.
class HealthCertificateException implements Exception {
  const HealthCertificateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Base45 (RFC 9285): the text encoding of QR codes in alphanumeric mode.
abstract final class Base45 {
  static const alphabet = r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:';

  static final _values = {for (var i = 0; i < alphabet.length; i++) alphabet.codeUnitAt(i): i};

  /// Three characters carry two bytes, least significant first; a final
  /// pair carries one byte. Throws [FormatException] for anything else.
  static Uint8List decode(String text) {
    if (text.length % 3 == 1) throw const FormatException('Base45: wrong length');
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < text.length; i += 3) {
      final pair = i + 2 >= text.length;
      var n = 0;
      for (var j = pair ? 1 : 2; j >= 0; j--) {
        final v = _values[text.codeUnitAt(i + j)];
        if (v == null) throw const FormatException('Base45: character outside the alphabet');
        n = n * 45 + v;
      }
      if (pair) {
        if (n > 0xFF) throw const FormatException('Base45: value out of range');
        out.addByte(n);
      } else {
        if (n > 0xFFFF) throw const FormatException('Base45: value out of range');
        out
          ..addByte(n >> 8)
          ..addByte(n & 0xFF);
      }
    }
    return out.toBytes();
  }

  static String encode(List<int> bytes) {
    final out = StringBuffer();
    for (var i = 0; i < bytes.length; i += 2) {
      if (i + 1 < bytes.length) {
        final n = (bytes[i] << 8) + bytes[i + 1];
        out
          ..write(alphabet[n % 45])
          ..write(alphabet[(n ~/ 45) % 45])
          ..write(alphabet[n ~/ (45 * 45)]);
      } else {
        out
          ..write(alphabet[bytes[i] % 45])
          ..write(alphabet[bytes[i] ~/ 45]);
      }
    }
    return out.toString();
  }
}

/// A CBOR value with a tag in front (RFC 8949 major type 6), e.g. tag 18
/// around a COSE_Sign1 message.
@immutable
class CborTagged {
  const CborTagged(this.tag, this.value);
  final int tag;
  final Object? value;
}

/// The part of CBOR (RFC 8949) a health certificate uses: integers, byte and
/// text strings, arrays, maps, tags, booleans, null and floats. Values come
/// out as `int`, [Uint8List], `String`, `List`, `Map`, [CborTagged], `bool`,
/// `null` and `double`. Throws [FormatException] on damaged input.
abstract final class Cbor {
  static const maxDepth = 24;

  /// Decodes exactly one value; bytes left over are an error.
  static Object? decode(Uint8List bytes) {
    final r = _CborReader(bytes);
    final value = r.read(0);
    if (r.offset != bytes.length) throw const FormatException('CBOR: bytes after the value');
    return value;
  }
}

/// Marks the "break" that ends an indefinite-length item.
const _break = Object();

class _CborReader {
  _CborReader(this.bytes);
  final Uint8List bytes;
  int offset = 0;

  int _byte() {
    if (offset >= bytes.length) throw const FormatException('CBOR: ended early');
    return bytes[offset++];
  }

  Uint8List _take(int n) {
    if (n < 0 || offset + n > bytes.length) throw const FormatException('CBOR: ended early');
    final out = Uint8List.sublistView(bytes, offset, offset + n);
    offset += n;
    return out;
  }

  /// The argument that follows the initial byte; -1 for indefinite length.
  int _argument(int info) {
    if (info < 24) return info;
    if (info == 31) return -1;
    if (info > 27) throw const FormatException('CBOR: reserved length');
    final size = 1 << (info - 24);
    var n = 0;
    for (final b in _take(size)) {
      if (n > 0x7FFFFFFFFFFFFF) throw const FormatException('CBOR: number too large');
      n = (n << 8) | b;
    }
    return n;
  }

  Uint8List _string(int major, int info, int depth) {
    final length = _argument(info);
    if (length >= 0) return _take(length);
    // Indefinite length: definite chunks of the same type until "break".
    final out = BytesBuilder(copy: true);
    while (true) {
      final head = _byte();
      if (head == 0xFF) return out.toBytes();
      if (head >> 5 != major || head & 0x1F == 31) throw const FormatException('CBOR: bad string chunk');
      out.add(_take(_argument(head & 0x1F)));
    }
  }

  Object? read(int depth, {bool allowBreak = false}) {
    if (depth > Cbor.maxDepth) throw const FormatException('CBOR: nested too deep');
    final head = _byte();
    final major = head >> 5, info = head & 0x1F;
    switch (major) {
      case 0:
      case 1:
        final n = _argument(info);
        if (n < 0) throw const FormatException('CBOR: bad integer');
        return major == 0 ? n : -1 - n;
      case 2:
        return _string(2, info, depth);
      case 3:
        try {
          return utf8.decode(_string(3, info, depth));
        } on FormatException {
          throw const FormatException('CBOR: text is not UTF-8');
        }
      case 4:
        final length = _argument(info);
        final list = <Object?>[];
        if (length < 0) {
          while (true) {
            final item = read(depth + 1, allowBreak: true);
            if (identical(item, _break)) return list;
            list.add(item);
          }
        }
        if (length > bytes.length - offset) throw const FormatException('CBOR: ended early');
        for (var i = 0; i < length; i++) {
          list.add(read(depth + 1));
        }
        return list;
      case 5:
        final length = _argument(info);
        final map = <Object?, Object?>{};
        if (length < 0) {
          while (true) {
            final key = read(depth + 1, allowBreak: true);
            if (identical(key, _break)) return map;
            map[_key(key)] = read(depth + 1);
          }
        }
        if (length > bytes.length - offset) throw const FormatException('CBOR: ended early');
        for (var i = 0; i < length; i++) {
          final key = _key(read(depth + 1));
          map[key] = read(depth + 1);
        }
        return map;
      case 6:
        final tag = _argument(info);
        if (tag < 0) throw const FormatException('CBOR: bad tag');
        return CborTagged(tag, read(depth + 1));
      default:
        switch (info) {
          case 20:
            return false;
          case 21:
            return true;
          case 22:
          case 23:
            return null;
          case 25:
            return _half(_take(2));
          case 26:
            return ByteData.sublistView(_take(4)).getFloat32(0);
          case 27:
            return ByteData.sublistView(_take(8)).getFloat64(0);
          case 31:
            if (allowBreak) return _break;
            throw const FormatException('CBOR: unexpected break');
          case 24:
            _byte();
            return null;
          default:
            if (info < 20) return null; // unassigned simple values
            throw const FormatException('CBOR: reserved simple value');
        }
    }
  }

  /// Map keys are integers or text in everything we read.
  static Object _key(Object? key) =>
      key is int || key is String ? key! : throw const FormatException('CBOR: unsupported map key');

  static double _half(Uint8List b) {
    final bits = (b[0] << 8) | b[1];
    final sign = bits & 0x8000 == 0 ? 1.0 : -1.0;
    final exponent = (bits >> 10) & 0x1F, fraction = bits & 0x3FF;
    if (exponent == 0) return sign * fraction * 5.960464477539063e-8; // 2^-24
    if (exponent == 31) return fraction == 0 ? sign * double.infinity : double.nan;
    var value = (fraction + 1024) * 9.5367431640625e-7; // 2^-20
    for (var i = 0; i < exponent - 5; i++) {
      value *= 2;
    }
    for (var i = exponent; i < 5; i++) {
      value /= 2;
    }
    return sign * value;
  }
}

/// What kind of certificate a code holds.
enum HealthCertificateKind {
  vaccination('vaccination certificate'),
  test('test certificate'),
  recovery('recovery certificate'),
  unknown('certificate');

  const HealthCertificateKind(this.label);
  final String label;
}

/// An EU Digital COVID Certificate as read from its QR code. Read, not
/// verified: the signature is not checked (see [signatureVerified]).
@immutable
class HealthCertificate {
  const HealthCertificate({
    required this.kind,
    required this.holderName,
    required this.standardName,
    required this.birthDate,
    required this.schemaVersion,
    this.doses = const [],
    this.issuerCountry = '',
    this.issuedAt,
    this.expiresAt,
    this.signatureAlgorithm,
  });

  final HealthCertificateKind kind;

  /// "Gabriele Musterfrau-Gößinger" (given names, then surname).
  final String holderName;

  /// The ICAO 9303 spelling, e.g. "GABRIELE MUSTERFRAU GOESSINGER".
  final String standardName;

  /// As written: `1998-02-26`, or only `1998-02` or `1998`, or empty.
  final String birthDate;
  final String schemaVersion;

  /// One entry for a vaccination certificate; empty for the other kinds.
  final List<VaccinationDose> doses;

  /// The `iss` claim (a country code), when present.
  final String issuerCountry;
  final DateTime? issuedAt;

  /// Until when the code itself is technically valid (the `exp` claim).
  final DateTime? expiresAt;

  /// COSE algorithm label from the header (-7: ES256, -37: PS256), if any.
  final int? signatureAlgorithm;

  /// Always false: NOMAD has no trusted issuer keys and doesn't check the
  /// signature. Anyone can make a code that reads like this one.
  bool get signatureVerified => false;

  /// The record to keep with a vaccination document.
  VaccinationRecord toRecord() => VaccinationRecord(
    holderName: holderName,
    standardName: standardName,
    birthDate: birthDate,
    doses: doses,
    codeExpiresOn: expiresAt,
  );
}

/// Reads the QR code of an EU Digital COVID Certificate, offline:
/// `HC1:` prefix → Base45 → zlib → COSE_Sign1 (CBOR) → CWT payload → the
/// certificate under claim -260, key 1.
///
/// Format from the eHealth Network's "Electronic Health Certificate
/// Specification" (hcert-spec) and the EU DCC JSON schema 1.3.0. The
/// signature is **not** verified.
abstract final class DigitalCovidCertificate {
  static const prefix = 'HC1:';

  /// A QR code holds at most 4296 alphanumeric characters.
  static const maxTextLength = 4400;
  static const maxPayloadBytes = 64 * 1024;

  static const _hcertClaim = -260;
  static const _dccKey = 1;
  static const _coseSign1Tag = 18;
  static const _cwtTag = 61;

  /// Vaccine medicinal product codes (`mp`) and their names, from the EU DCC
  /// value set `vaccine-medicinal-product`. An unknown code is shown as is.
  static const products = {
    'EU/1/20/1528': 'Comirnaty',
    'EU/1/20/1507': 'Spikevax',
    'EU/1/21/1529': 'Vaxzevria',
    'EU/1/20/1525': 'Jcovden',
    'EU/1/21/1618': 'Nuvaxovid',
    'EU/1/21/1624': 'COVID-19 Vaccine Valneva',
    'EU/1/21/1580': 'VidPrevtyn Beta',
    'EU/1/22/1709': 'Bimervax',
    'CVnCoV': 'CVnCoV',
    'NVX-CoV2373': 'NVX-CoV2373',
    'Sputnik-V': 'Sputnik V',
    'Sputnik-Light': 'Sputnik Light',
    'Sputnik-M': 'Sputnik M',
    'Convidecia': 'Convidecia',
    'EpiVacCorona': 'EpiVacCorona',
    'EpiVacCorona-N': 'EpiVacCorona-N',
    'BBIBP-CorV': 'BBIBP-CorV',
    'WIBP-CorV': 'WIBP-CorV',
    'Inactivated-SARS-CoV-2-Vero-Cell': 'Inactivated SARS-CoV-2 (Vero Cell)',
    'CoronaVac': 'CoronaVac',
    'Covaxin': 'Covaxin',
    'Covishield': 'Covishield',
    'Covovax': 'Covovax',
    'Covid-19-recombinant': 'Covid-19 (recombinant)',
    'R-COVI': 'R-COVI',
    'CoviVac': 'CoviVac',
    'Hayat-Vax': 'Hayat-Vax',
    'Abdala': 'Abdala',
    'Soberana-02': 'Soberana 02',
    'Soberana-Plus': 'Soberana Plus',
    'MVC-COV1901': 'MVC COVID-19 vaccine',
    'Vidprevtyn': 'Vidprevtyn',
    'VLA2001': 'VLA2001',
    'Covifenz': 'Covifenz',
    'AZD2816': 'AZD2816',
  };

  /// The product's name for a code, or the code itself when it isn't known.
  static String productName(String code) => products[code.trim()] ?? code.trim();

  /// True when [text] looks like a health certificate code at all.
  static bool looksLikeOne(String text) => text.trimLeft().toUpperCase().startsWith(prefix);

  /// Reads [qrText]. Throws [HealthCertificateException] with a plain
  /// sentence when it isn't a readable certificate.
  static HealthCertificate parse(String qrText) {
    final text = qrText.trim();
    if (text.isEmpty) throw const HealthCertificateException('There is no code to read.');
    if (!looksLikeOne(text)) {
      throw const HealthCertificateException(
        'This isn’t an EU Digital COVID Certificate code: it should start with “HC1:”.',
      );
    }
    if (text.length > maxTextLength) {
      throw const HealthCertificateException('This code is too long to be a certificate.');
    }
    const damaged = HealthCertificateException(
      'The code couldn’t be read: part of it is missing or damaged. Scan it again, or paste all of it.',
    );
    try {
      final packed = Base45.decode(text.substring(prefix.length));
      // The specification asks for zlib; a few issuers skipped it.
      final cose = packed.isNotEmpty && packed[0] == 0x78 ? Uint8List.fromList(ZLibCodec().decode(packed)) : packed;
      if (cose.length > maxPayloadBytes) throw damaged;
      var message = Cbor.decode(cose);
      // Optional tags: 61 (CWT) around 18 (COSE_Sign1), or neither.
      while (message is CborTagged && (message.tag == _coseSign1Tag || message.tag == _cwtTag)) {
        message = message.value;
      }
      // COSE_Sign1 = [protected: bstr, unprotected: map, payload: bstr, signature: bstr]
      if (message is! List || message.length != 4) throw damaged;
      final protected = message[0], unprotected = message[1], payload = message[2];
      if (payload is! Uint8List || message[3] is! Uint8List) throw damaged;
      int? algorithm;
      if (protected is Uint8List && protected.isNotEmpty) {
        final header = Cbor.decode(protected);
        if (header is Map && header[1] is int) algorithm = header[1]! as int;
      }
      if (algorithm == null && unprotected is Map && unprotected[1] is int) algorithm = unprotected[1]! as int;
      final claims = Cbor.decode(payload);
      if (claims is! Map) throw damaged;
      final hcert = claims[_hcertClaim];
      final dcc = hcert is Map ? hcert[_dccKey] : null;
      if (dcc is! Map) {
        throw const HealthCertificateException('The code holds no EU Digital COVID Certificate.');
      }
      return _certificate(dcc, claims, algorithm);
    } on HealthCertificateException {
      rethrow;
    } catch (_) {
      // Never report what was in the code.
      throw damaged;
    }
  }

  static String _text(Object? v) => v is String ? v.trim() : '';

  static DateTime? _instant(Object? v) => v is num && v > 0 && v < 1e11
      ? DateTime.fromMillisecondsSinceEpoch((v * 1000).round(), isUtc: true).toLocal()
      : null;

  /// `2021-05-29`, also when a time follows it (some issuers add one).
  static DateTime? _day(Object? v) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(_text(v));
    if (m == null) return null;
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    final date = DateTime(y, mo, d);
    return date.month == mo && date.day == d ? date : null;
  }

  static HealthCertificate _certificate(Map<Object?, Object?> dcc, Map<Object?, Object?> claims, int? algorithm) {
    final nam = dcc['nam'];
    final names = nam is Map ? nam : const <Object?, Object?>{};
    final given = _text(names['gn']), family = _text(names['fn']);
    final standard = '${_text(names['gnt'])} ${_text(names['fnt'])}'.replaceAll('<', ' ');
    List<Object?> group(String key) => dcc[key] is List ? dcc[key]! as List : const [];
    final vaccinations = group('v');
    final kind = vaccinations.isNotEmpty
        ? HealthCertificateKind.vaccination
        : group('t').isNotEmpty
        ? HealthCertificateKind.test
        : group('r').isNotEmpty
        ? HealthCertificateKind.recovery
        : HealthCertificateKind.unknown;
    int count(Object? v) => v is int && v > 0 && v < 100 ? v : 0;
    return HealthCertificate(
      kind: kind,
      holderName: '$given $family'.trim(),
      standardName: standard.replaceAll(RegExp(r'\s+'), ' ').trim(),
      birthDate: RegExp(r'^\d{4}(-\d{2}){0,2}').firstMatch(_text(dcc['dob']))?.group(0) ?? '',
      schemaVersion: _text(dcc['ver']),
      issuerCountry: _text(claims[1]),
      expiresAt: _instant(claims[4]),
      issuedAt: _instant(claims[6]),
      signatureAlgorithm: algorithm,
      doses: [
        for (final v in vaccinations)
          if (v is Map)
            VaccinationDose(
              productCode: _text(v['mp']),
              product: productName(_text(v['mp'])),
              doseNumber: count(v['dn']),
              totalDoses: count(v['sd']),
              date: _day(v['dt']),
              country: _text(v['co']),
              issuer: _text(v['is']),
              certificateId: _text(v['ci']),
            ),
      ],
    );
  }
}
