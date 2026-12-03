import 'package:flutter/foundation.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'traveler_models.dart';

/// What NOMAD can and cannot say about a document. Four separate answers,
/// never merged into one "valid":
///
/// - [formatOk]: the number looks like that kind of document number.
/// - [problems]: the information is missing or inconsistent (blocks saving).
/// - [state]: valid, expiring soon or expired, from the dates.
/// - authenticity: always unverified. NOMAD has no way to check it.
@immutable
class DocumentCheck {
  const DocumentCheck({required this.formatOk, required this.problems, required this.warnings, required this.state});

  final bool formatOk;

  /// Errors that must be fixed before saving.
  final List<String> problems;

  /// Things worth knowing that don't block saving (e.g. already expired).
  final List<String> warnings;
  final DocumentState state;

  bool get canSave => problems.isEmpty;

  static const authenticityNote =
      'Authenticity not verified: NOMAD only checks that the details are well formed and consistent.';
}

abstract final class DocumentValidation {
  /// ICAO Doc 9303: a passport number is at most 9 characters, letters and
  /// digits only. Fewer than 6 is not used by any current issuer we know of.
  static final passportNumber = RegExp(r'^[A-Z0-9]{6,9}$');
  static final genericNumber = RegExp(r'^[A-Z0-9][A-Z0-9 \-/]{2,39}$');

  /// A residence permit card carries its number in an MRZ like an identity
  /// card: letters and digits only. Issuers use 5 to 15 characters.
  static final residencePermitNumber = RegExp(r'^[A-Z0-9]{5,15}$');

  /// Vaccination certificate identifiers are long and structured, e.g. the
  /// EU's `URN:UVCI:01:NL:187/37512422923` or `01/IT/ABC#4`.
  static final vaccinationNumber = RegExp(r'^[A-Z0-9][A-Z0-9:/#.\-]{2,79}$');

  /// Electronic travel authorisations (ESTA, eTA and the like) are referred
  /// to by an application or authorisation number of letters and digits.
  static final travelAuthorisationNumber = RegExp(r'^[A-Z0-9]{6,20}$');

  /// The number as it's stored and compared: upper case, no spaces.
  static String normalizeNumber(String raw) => raw.toUpperCase().replaceAll(RegExp(r'\s'), '');

  /// The number rule for [type] with the sentence shown when it isn't met.
  static (RegExp, String) numberRule(DocumentType type) => switch (type) {
    DocumentType.passport => (
      passportNumber,
      'A passport number has 6 to 9 letters and digits (no spaces or symbols).',
    ),
    DocumentType.residencePermit => (
      residencePermitNumber,
      'A residence permit number has 5 to 15 letters and digits (no spaces or symbols).',
    ),
    DocumentType.vaccination => (
      vaccinationNumber,
      'The certificate identifier can use letters, digits, “:”, “/”, “#”, “.” and “-” (3 to 80 characters).',
    ),
    DocumentType.travelAuthorisation => (
      travelAuthorisationNumber,
      'An authorisation number has 6 to 20 letters and digits (no spaces or symbols).',
    ),
    _ => (genericNumber, 'The document number can use letters, digits, “-” and “/” (3 to 40 characters).'),
  };

  /// Checks everything that can be checked offline. [birthDate] is the
  /// holder's date of birth when known (a document can't predate it).
  static DocumentCheck check(TravelDocument d, {DateTime? today, DateTime? birthDate}) {
    final now = today ?? DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final problems = <String>[];
    final warnings = <String>[];
    final number = normalizeNumber(d.number);

    var formatOk = true;
    if (number.isEmpty) {
      problems.add('Enter the ${d.type.numberLabel.toLowerCase()}.');
      formatOk = false;
    } else if (numberRule(d.type) case (final rule, final message) when !rule.hasMatch(number)) {
      problems.add(message);
      formatOk = false;
    }

    if (d.type.requiresExpiry && d.expiresOn == null) {
      problems.add('Add the expiry date: every ${d.type.label.toLowerCase()} has one.');
    }
    if (!d.type.hasExpiry && d.expiresOn != null) {
      problems.add('A ${d.type.label.toLowerCase()} has no expiry date. Remove it.');
    }
    if (d.type == DocumentType.passport && Countries.lookup(d.issuingCountry) == null) {
      problems.add('Choose the country that issued the passport.');
    }

    final issued = d.issuedOn;
    final expires = d.expiresOn;
    if (issued != null && DateTime(issued.year, issued.month, issued.day).isAfter(day)) {
      problems.add('The issue date can’t be in the future.');
    }
    if (issued != null && issued.year < 1900) problems.add('Check the issue date.');
    if (expires != null && expires.year > day.year + 30) {
      problems.add('Check the expiry date: it’s more than 30 years away.');
    }
    if (issued != null && expires != null) {
      if (!expires.isAfter(issued)) {
        problems.add('The expiry date must be after the issue date.');
      } else if (d.type == DocumentType.passport && expires.difference(issued).inDays > 366 * 15) {
        // Passports are issued for at most 10 years almost everywhere; 15 leaves room.
        problems.add('A passport valid for more than 15 years isn’t plausible. Check both dates.');
      }
    }
    if (d.type == DocumentType.visa) {
      final from = d.visa?.validFrom;
      if (from != null && expires != null && !expires.isAfter(from)) {
        problems.add('The visa’s “valid from” date must be before its “valid until” date.');
      }
      final days = d.visa?.stayDays;
      if (days != null && (days < 1 || days > 3660)) problems.add('Check the duration of stay (in days).');
    }
    if (birthDate != null && issued != null && issued.isBefore(birthDate)) {
      problems.add('The issue date is before the holder’s date of birth.');
    }

    final state = d.stateOn(day);
    if (state == DocumentState.expired) warnings.add('This document has expired.');
    if (state == DocumentState.expiringSoon) warnings.add('This document expires soon.');
    return DocumentCheck(formatOk: formatOk, problems: problems, warnings: warnings, state: state);
  }
}

/// The machine-readable zone of a passport (TD3, 2 lines of 44), an identity
/// card (TD1, 3 lines of 30, or TD2, 2 lines of 36) or a visa (MRV-A, MRV-B),
/// with ICAO 9303 check digits.
@immutable
class MrzData {
  const MrzData({
    required this.format,
    required this.documentCode,
    required this.issuingState,
    required this.documentNumber,
    required this.nationality,
    required this.birthDate,
    required this.expiryDate,
    required this.surname,
    required this.givenNames,
    required this.sex,
    required this.checksOk,
    required this.failedChecks,
    this.corrections = const [],
  });

  /// `TD3` (passport), `TD1` or `TD2` (card), `MRV-A` or `MRV-B` (visa).
  final String format;
  final String documentCode;

  /// ICAO three-letter code (e.g. `TUN`).
  final String issuingState;
  final String documentNumber;
  final String nationality;
  final DateTime? birthDate;
  final DateTime? expiryDate;
  final String surname;
  final String givenNames;
  final String sex;

  /// True when every check digit matches.
  final bool checksOk;
  final List<String> failedChecks;

  /// Likely OCR misreads that were corrected, e.g. "expiry date: 2O1215 → 201215".
  final List<String> corrections;

  bool get isPassport => documentCode.startsWith('P');
  bool get isVisa => documentCode.startsWith('V');
}

abstract final class Mrz {
  static int _value(String ch) {
    final c = ch.codeUnitAt(0);
    if (c >= 48 && c <= 57) return c - 48; // 0-9
    if (c >= 65 && c <= 90) return c - 55; // A=10 … Z=35
    return 0; // '<'
  }

  /// ICAO 9303 check digit: weights 7, 3, 1 repeating, sum modulo 10.
  static int checkDigit(String field) {
    const weights = [7, 3, 1];
    var sum = 0;
    for (var i = 0; i < field.length; i++) {
      sum += _value(field[i]) * weights[i % 3];
    }
    return sum % 10;
  }

  static bool _check(String field, String digit) => digit != '<' && int.tryParse(digit) == checkDigit(field);

  /// YYMMDD. Birth dates are always in the past (century chosen accordingly);
  /// expiry dates are within the next 50 years.
  static DateTime? _date(String yymmdd, {required bool expiry, required DateTime today}) {
    if (!RegExp(r'^\d{6}$').hasMatch(yymmdd)) return null;
    final yy = int.parse(yymmdd.substring(0, 2));
    final mm = int.parse(yymmdd.substring(2, 4));
    final dd = int.parse(yymmdd.substring(4, 6));
    if (mm < 1 || mm > 12 || dd < 1 || dd > 31) return null;
    var year = 2000 + yy;
    if (expiry) {
      if (year > today.year + 50) year -= 100;
    } else if (year > today.year) {
      year -= 100;
    }
    final d = DateTime(year, mm, dd);
    return d.month == mm ? d : null; // rejects 31 February etc.
  }

  /// Cleans OCR or typed text into MRZ candidate lines: upper case, only
  /// A–Z, 0–9 and '<' ('«', '‹' and look-alikes read as '<'; spaces and
  /// stray marks dropped).
  static List<String> lines(String text) => [
    for (final raw in text.toUpperCase().split(RegExp(r'[\r\n]+')))
      if (_clean(raw) case final l when l.length >= 12) l,
  ];

  /// Rebuilds text rows from OCR pieces with their positions: pieces on the
  /// same row are joined left to right, and the gap between two pieces is
  /// filled with '<' by the row's character width (OCR skips long runs of
  /// '<' and splits the line there). Rows come out top to bottom.
  static String rowsFromPieces(List<({double left, double top, double right, double bottom, String text})> pieces) {
    final sorted = [...pieces.where((p) => p.text.trim().isNotEmpty)]..sort((a, b) => a.top.compareTo(b.top));
    final rows = <List<({double left, double top, double right, double bottom, String text})>>[];
    for (final piece in sorted) {
      final middle = (piece.top + piece.bottom) / 2;
      final row = rows.where((r) {
        final first = r.first;
        return middle > first.top && middle < first.bottom;
      }).firstOrNull;
      row == null ? rows.add([piece]) : row.add(piece);
    }
    return [
      for (final row in rows)
        () {
          row.sort((a, b) => a.left.compareTo(b.left));
          final widths = [for (final p in row) (p.right - p.left) / _clean(p.text.toUpperCase()).length.clamp(1, 999)];
          final charWidth = widths.reduce((a, b) => a > b ? a : b);
          final out = StringBuffer(row.first.text.replaceAll(' ', ''));
          for (var i = 1; i < row.length; i++) {
            final gap = row[i].left - row[i - 1].right;
            final missing = charWidth <= 0 ? 0 : (gap / charWidth).round();
            if (missing > 0) out.write('<' * missing);
            out.write(row[i].text.replaceAll(' ', ''));
          }
          return out.toString();
        }(),
    ].join('\n');
  }

  static String _clean(String raw) => raw.replaceAll(RegExp('[«‹〈＜≤]'), '<').replaceAll(RegExp('[^A-Z0-9<]'), '');

  /// Parses an MRZ: passport (TD3, 2×44), ID card (TD1, 3×30, or TD2, 2×36)
  /// or visa (MRV-A 2×44, MRV-B 2×36). Lines up to 3 characters too short or
  /// long are fitted, and common OCR misreads are corrected where the field's
  /// type leaves no doubt: digits in dates and check digits, letters in country
  /// codes, '<' in filler (listed in [MrzData.corrections]).
  /// Null when the text isn't an MRZ.
  static MrzData? parse(String text, {DateTime? today}) {
    final now = today ?? DateTime.now();
    final ls = lines(text);
    final found = <MrzData>[];
    for (final (width, count) in const [(44, 2), (36, 2), (30, 3)]) {
      final group = _lastGroup(ls, width, count);
      if (group == null) continue;
      found.add(count == 3 ? _td1(group[0], group[1], group[2], now) : _twoLine(group[0], group[1], width, now));
    }
    if (found.isEmpty) return null;
    return found.where((m) => m.checksOk).firstOrNull ?? found.first;
  }

  /// The last [count] consecutive lines that fit [width], fitted to it.
  /// The names line (first of two, last of three) may come out short: its end
  /// is filler that OCR drops, so it is padded as long as it has the
  /// document code and some of the name (12 characters or more).
  static List<String>? _lastGroup(List<String> ls, int width, int count) {
    final names = count == 3 ? 2 : 0;
    bool fits(String l, int i) => i == names ? l.length >= 12 && l.length <= width + 3 : (l.length - width).abs() <= 3;
    for (var i = ls.length - count; i >= 0; i--) {
      final group = ls.sublist(i, i + count);
      if ([for (var j = 0; j < count; j++) fits(group[j], j)].every((ok) => ok)) {
        return [for (final l in group) _fit(l, width)];
      }
    }
    return null;
  }

  /// Pads with '<' (filler lost at the end) or trims to [width].
  static String _fit(String l, int width) => l.length >= width ? l.substring(0, width) : l.padRight(width, '<');

  static const _toDigit = {
    'O': '0',
    'Q': '0',
    'D': '0',
    'U': '0',
    'I': '1',
    'L': '1',
    'Z': '2',
    'S': '5',
    'B': '8',
    'G': '6',
    'T': '7',
  };
  static const _toLetter = {'0': 'O', '1': 'I', '2': 'Z', '5': 'S', '8': 'B', '6': 'G'};

  /// Rewrites [length] characters at [start] with [map], noting a correction.
  static String _fixed(String line, int start, int length, Map<String, String> map, String what, List<String> notes) {
    final old = line.substring(start, start + length);
    final value = old.split('').map((c) => map[c] ?? c).join();
    if (value == old) return line;
    notes.add('$what: $old → $value');
    return line.replaceRange(start, start + length, value);
  }

  /// '<' read as 'K' in the filler at the end of a names field ("ANNA<<<KK<<").
  /// A run counts as filler only from its first '<' and with at least two '<'.
  static String _filler(String field, List<String> notes) {
    final run = RegExp(r'[<K]+$').firstMatch(field);
    if (run == null) return field;
    final start = field.indexOf('<', run.start);
    if (start < 0 || field.length - start < 3 || '<'.allMatches(field.substring(start)).length < 2) return field;
    final tail = field.substring(start);
    if (!tail.contains('K')) return field;
    notes.add('filler: K read for <');
    return field.substring(0, start) + '<' * tail.length;
  }

  // Document numbers are never "corrected": letters and digits are both valid
  // there, and the overall check can't tell a right swap from a wrong one (the
  // number has the same weights in both sums), so a misread stays visible.

  static (String, String) _names(String field) {
    final parts = field.split('<<');
    final surname = parts.first.replaceAll('<', ' ').trim();
    final given = parts.length > 1 ? parts.sublist(1).join(' ').replaceAll('<', ' ').trim() : '';
    return (surname, given.replaceAll(RegExp(r'\s+'), ' '));
  }

  /// TD3 and TD2 (passport, ID card) and MRV-A and MRV-B (visa) share line 2's
  /// layout up to the expiry date; visas have no composite check.
  static MrzData _twoLine(String l1, String l2, int width, DateTime now) {
    final notes = <String>[];
    final visa = l1.startsWith('V');
    final format = width == 44 ? (visa ? 'MRV-A' : 'TD3') : (visa ? 'MRV-B' : 'TD2');
    l1 = _fixed(l1, 2, 3, _toLetter, 'issuing state', notes);
    l1 = l1.substring(0, 5) + _filler(l1.substring(5), notes);
    l2 = _fixed(l2, 9, 1, _toDigit, 'check digit', notes);
    l2 = _fixed(l2, 10, 3, _toLetter, 'nationality', notes);
    l2 = _fixed(l2, 13, 7, _toDigit, 'date of birth', notes);
    l2 = _fixed(l2, 21, 7, _toDigit, 'expiry date', notes);
    final optionalEnd = switch (format) {
      'TD3' => 42,
      'TD2' => 35,
      _ => width,
    };
    final optional = l2.substring(28, optionalEnd);
    if (RegExp(r'^[<K]+$').hasMatch(optional) && optional.contains('K') && optional.contains('<')) {
      l2 = l2.replaceRange(28, optionalEnd, '<' * optional.length);
      notes.add('filler: K read for <');
    }
    if (format == 'TD3') {
      if (l2.substring(28, 42).replaceAll('<', '').isEmpty && l2[42] == 'K') l2 = l2.replaceRange(42, 43, '<');
      if (l2[42] != '<') l2 = _fixed(l2, 42, 1, _toDigit, 'check digit', notes);
    }
    final last = width - 1;
    if (!visa) l2 = _fixed(l2, last, 1, _toDigit, 'check digit', notes);
    bool compositeOk(String line) =>
        _check(line.substring(0, 10) + line.substring(13, 20) + line.substring(21, last), line[last]);
    final number = l2.substring(0, 9);
    final failed = <String>[];
    if (!_check(number, l2[9])) failed.add('document number');
    final birth = l2.substring(13, 19);
    if (!_check(birth, l2[19])) failed.add('date of birth');
    final expiry = l2.substring(21, 27);
    if (!_check(expiry, l2[27])) failed.add('expiry date');
    if (format == 'TD3') {
      final personal = l2.substring(28, 42);
      if (l2[42] != '<' || personal.replaceAll('<', '').isNotEmpty) {
        if (!_check(personal, l2[42])) failed.add('personal number');
      }
    }
    if (!visa && !compositeOk(l2)) failed.add('overall check');
    final (surname, given) = _names(l1.substring(5));
    return MrzData(
      format: format,
      documentCode: l1.substring(0, 2).replaceAll('<', ''),
      issuingState: l1.substring(2, 5).replaceAll('<', ''),
      documentNumber: number.replaceAll('<', ''),
      nationality: l2.substring(10, 13).replaceAll('<', ''),
      birthDate: _date(birth, expiry: false, today: now),
      expiryDate: _date(expiry, expiry: true, today: now),
      surname: surname,
      givenNames: given,
      sex: l2[20] == '<' ? '' : l2[20],
      checksOk: failed.isEmpty,
      failedChecks: failed,
      corrections: notes,
    );
  }

  static MrzData _td1(String l1, String l2, String l3, DateTime now) {
    final notes = <String>[];
    l1 = _fixed(l1, 2, 3, _toLetter, 'issuing state', notes);
    l1 = _fixed(l1, 14, 1, _toDigit, 'check digit', notes);
    l2 = _fixed(l2, 0, 7, _toDigit, 'date of birth', notes);
    l2 = _fixed(l2, 8, 7, _toDigit, 'expiry date', notes);
    l2 = _fixed(l2, 15, 3, _toLetter, 'nationality', notes);
    l2 = _fixed(l2, 29, 1, _toDigit, 'check digit', notes);
    l3 = _filler(l3, notes);
    bool compositeOk(String line1) =>
        _check(line1.substring(5, 30) + l2.substring(0, 7) + l2.substring(8, 15) + l2.substring(18, 29), l2[29]);
    final number = l1.substring(5, 14);
    final failed = <String>[];
    if (!_check(number, l1[14])) failed.add('document number');
    final birth = l2.substring(0, 6);
    if (!_check(birth, l2[6])) failed.add('date of birth');
    final expiry = l2.substring(8, 14);
    if (!_check(expiry, l2[14])) failed.add('expiry date');
    if (!compositeOk(l1)) failed.add('overall check');
    final (surname, given) = _names(l3);
    return MrzData(
      format: 'TD1',
      documentCode: l1.substring(0, 2).replaceAll('<', ''),
      issuingState: l1.substring(2, 5).replaceAll('<', ''),
      documentNumber: number.replaceAll('<', ''),
      nationality: l2.substring(15, 18).replaceAll('<', ''),
      birthDate: _date(birth, expiry: false, today: now),
      expiryDate: _date(expiry, expiry: true, today: now),
      surname: surname,
      givenNames: given,
      sex: l2[7] == '<' ? '' : l2[7],
      checksOk: failed.isEmpty,
      failedChecks: failed,
      corrections: notes,
    );
  }

  /// ICAO alpha-3 codes that differ from simply looking up ISO alpha-3, for
  /// the few the MRZ uses specially; everything else maps through [alpha3].
  static const _icaoSpecial = {
    'D': 'DE',
    'GBD': 'GB',
    'GBN': 'GB',
    'GBO': 'GB',
    'GBP': 'GB',
    'GBS': 'GB',
    'RKS': 'XK',
    'UNK': 'XK',
  };

  /// ISO 3166 alpha-3 → alpha-2 for the countries NOMAD lists.
  static const alpha3 = {
    'AFG': 'AF',
    'ALB': 'AL',
    'DZA': 'DZ',
    'AND': 'AD',
    'AGO': 'AO',
    'ATG': 'AG',
    'ARG': 'AR',
    'ARM': 'AM',
    'AUS': 'AU',
    'AUT': 'AT',
    'AZE': 'AZ',
    'BHS': 'BS',
    'BHR': 'BH',
    'BGD': 'BD',
    'BRB': 'BB',
    'BLR': 'BY',
    'BEL': 'BE',
    'BLZ': 'BZ',
    'BEN': 'BJ',
    'BTN': 'BT',
    'BOL': 'BO',
    'BIH': 'BA',
    'BWA': 'BW',
    'BRA': 'BR',
    'BRN': 'BN',
    'BGR': 'BG',
    'BFA': 'BF',
    'BDI': 'BI',
    'CPV': 'CV',
    'KHM': 'KH',
    'CMR': 'CM',
    'CAN': 'CA',
    'CAF': 'CF',
    'TCD': 'TD',
    'CHL': 'CL',
    'CHN': 'CN',
    'COL': 'CO',
    'COM': 'KM',
    'COG': 'CG',
    'COD': 'CD',
    'CRI': 'CR',
    'CIV': 'CI',
    'HRV': 'HR',
    'CUB': 'CU',
    'CYP': 'CY',
    'CZE': 'CZ',
    'DNK': 'DK',
    'DJI': 'DJ',
    'DMA': 'DM',
    'DOM': 'DO',
    'ECU': 'EC',
    'EGY': 'EG',
    'SLV': 'SV',
    'GNQ': 'GQ',
    'ERI': 'ER',
    'EST': 'EE',
    'SWZ': 'SZ',
    'ETH': 'ET',
    'FJI': 'FJ',
    'FIN': 'FI',
    'FRA': 'FR',
    'GAB': 'GA',
    'GMB': 'GM',
    'GEO': 'GE',
    'DEU': 'DE',
    'GHA': 'GH',
    'GRC': 'GR',
    'GRD': 'GD',
    'GTM': 'GT',
    'GIN': 'GN',
    'GNB': 'GW',
    'GUY': 'GY',
    'HTI': 'HT',
    'HND': 'HN',
    'HKG': 'HK',
    'HUN': 'HU',
    'ISL': 'IS',
    'IND': 'IN',
    'IDN': 'ID',
    'IRN': 'IR',
    'IRQ': 'IQ',
    'IRL': 'IE',
    'ISR': 'IL',
    'ITA': 'IT',
    'JAM': 'JM',
    'JPN': 'JP',
    'JOR': 'JO',
    'KAZ': 'KZ',
    'KEN': 'KE',
    'KIR': 'KI',
    'PRK': 'KP',
    'KOR': 'KR',
    'KWT': 'KW',
    'KGZ': 'KG',
    'LAO': 'LA',
    'LVA': 'LV',
    'LBN': 'LB',
    'LSO': 'LS',
    'LBR': 'LR',
    'LBY': 'LY',
    'LIE': 'LI',
    'LTU': 'LT',
    'LUX': 'LU',
    'MAC': 'MO',
    'MDG': 'MG',
    'MWI': 'MW',
    'MYS': 'MY',
    'MDV': 'MV',
    'MLI': 'ML',
    'MLT': 'MT',
    'MHL': 'MH',
    'MRT': 'MR',
    'MUS': 'MU',
    'MEX': 'MX',
    'FSM': 'FM',
    'MDA': 'MD',
    'MCO': 'MC',
    'MNG': 'MN',
    'MNE': 'ME',
    'MAR': 'MA',
    'MOZ': 'MZ',
    'MMR': 'MM',
    'NAM': 'NA',
    'NRU': 'NR',
    'NPL': 'NP',
    'NLD': 'NL',
    'NZL': 'NZ',
    'NIC': 'NI',
    'NER': 'NE',
    'NGA': 'NG',
    'MKD': 'MK',
    'NOR': 'NO',
    'OMN': 'OM',
    'PAK': 'PK',
    'PLW': 'PW',
    'PSE': 'PS',
    'PAN': 'PA',
    'PNG': 'PG',
    'PRY': 'PY',
    'PER': 'PE',
    'PHL': 'PH',
    'POL': 'PL',
    'PRT': 'PT',
    'QAT': 'QA',
    'ROU': 'RO',
    'RUS': 'RU',
    'RWA': 'RW',
    'KNA': 'KN',
    'LCA': 'LC',
    'VCT': 'VC',
    'WSM': 'WS',
    'SMR': 'SM',
    'STP': 'ST',
    'SAU': 'SA',
    'SEN': 'SN',
    'SRB': 'RS',
    'SYC': 'SC',
    'SLE': 'SL',
    'SGP': 'SG',
    'SVK': 'SK',
    'SVN': 'SI',
    'SLB': 'SB',
    'SOM': 'SO',
    'ZAF': 'ZA',
    'SSD': 'SS',
    'ESP': 'ES',
    'LKA': 'LK',
    'SDN': 'SD',
    'SUR': 'SR',
    'SWE': 'SE',
    'CHE': 'CH',
    'SYR': 'SY',
    'TWN': 'TW',
    'TJK': 'TJ',
    'TZA': 'TZ',
    'THA': 'TH',
    'TLS': 'TL',
    'TGO': 'TG',
    'TON': 'TO',
    'TTO': 'TT',
    'TUN': 'TN',
    'TUR': 'TR',
    'TKM': 'TM',
    'TUV': 'TV',
    'UGA': 'UG',
    'UKR': 'UA',
    'ARE': 'AE',
    'GBR': 'GB',
    'USA': 'US',
    'URY': 'UY',
    'UZB': 'UZ',
    'VUT': 'VU',
    'VAT': 'VA',
    'VEN': 'VE',
    'VNM': 'VN',
    'YEM': 'YE',
    'ZMB': 'ZM',
    'ZWE': 'ZW',
  };

  /// The country for an MRZ three-letter code, or null.
  static Country? country(String code) => Countries.byIso(_icaoSpecial[code] ?? alpha3[code]);
}
