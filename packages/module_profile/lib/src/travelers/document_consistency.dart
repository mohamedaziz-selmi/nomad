import 'package:flutter/foundation.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'document_validation.dart';
import 'traveler_models.dart';

/// The answer for one compared field. Never merged into one verdict, and
/// never a statement about whether a document is genuine.
enum ConsistencyResult {
  match('MATCH'),
  mismatch('MISMATCH'),
  notCompared('NOT COMPARED');

  const ConsistencyResult(this.label);
  final String label;
}

/// One compared field with a sentence saying what was compared and why.
@immutable
class ConsistencyLine {
  const ConsistencyLine(this.field, this.result, this.explanation);
  final String field;
  final ConsistencyResult result;
  final String explanation;
}

/// Two records compared field by field (e.g. traveler profile and passport).
@immutable
class ConsistencyReport {
  const ConsistencyReport({required this.title, required this.lines, this.notes = const []});
  final String title;
  final List<ConsistencyLine> lines;

  /// Informational remarks (e.g. the passport expires before the visa ends).
  final List<String> notes;

  bool get hasMismatch => lines.any((l) => l.result == ConsistencyResult.mismatch);
  ConsistencyLine line(String field) => lines.firstWhere((l) => l.field == field);
}

/// Compares what is on file: a traveler's profile with their passport, and a
/// visa with the passport. Works only from what was typed or read on this
/// phone; a difference means "look at the documents", nothing more.
abstract final class Consistency {
  static const name = 'Name';
  static const birthDate = 'Date of birth';
  static const nationality = 'Nationality';

  static const _plain = {
    'À': 'A', 'Á': 'A', 'Â': 'A', 'Ã': 'A', 'Ä': 'A', 'Å': 'A', 'Ā': 'A', 'Ă': 'A', 'Ą': 'A', //
    'Æ': 'AE', 'Ç': 'C', 'Ć': 'C', 'Č': 'C', 'Ď': 'D', 'Đ': 'D', 'Ð': 'D',
    'È': 'E', 'É': 'E', 'Ê': 'E', 'Ë': 'E', 'Ē': 'E', 'Ė': 'E', 'Ę': 'E', 'Ě': 'E',
    'Ğ': 'G', 'Ì': 'I', 'Í': 'I', 'Î': 'I', 'Ï': 'I', 'İ': 'I', 'Ī': 'I', 'Ł': 'L', 'Ľ': 'L',
    'Ñ': 'N', 'Ń': 'N', 'Ň': 'N', 'Ò': 'O', 'Ó': 'O', 'Ô': 'O', 'Õ': 'O', 'Ö': 'O', 'Ø': 'O', 'Ő': 'O',
    'Œ': 'OE', 'Ř': 'R', 'Ś': 'S', 'Š': 'S', 'Ş': 'S', 'Ș': 'S', 'ẞ': 'SS', 'ß': 'SS', 'Ť': 'T', 'Ț': 'T',
    'Þ': 'TH', 'Ù': 'U', 'Ú': 'U', 'Û': 'U', 'Ü': 'U', 'Ū': 'U', 'Ů': 'U', 'Ű': 'U',
    'Ý': 'Y', 'Ÿ': 'Y', 'Ź': 'Z', 'Ż': 'Z', 'Ž': 'Z',
  };

  /// ICAO 9303 transliterations that differ from simply dropping the accent
  /// (a passport prints MÜLLER as MUELLER in its MRZ).
  static const _icao = {'Ä': 'AE', 'Å': 'AA', 'Ö': 'OE', 'Ø': 'OE', 'Ü': 'UE', 'Ñ': 'N', 'Ð': 'D', 'Þ': 'TH'};

  static final _letterOrDigit = RegExp(r'[A-Z0-9]');
  static final _separator = RegExp('[\\s<\\-‐‑–—\'’`.,]');

  /// The words of a name, comparable: upper case, accents removed, hyphens,
  /// apostrophes and MRZ fillers read as spaces, in alphabetical order.
  /// With [icao], accents are respelled as an MRZ does (Ü → UE).
  static List<String> nameWords(String raw, {bool icao = false}) {
    final out = StringBuffer();
    for (final code in raw.toUpperCase().runes) {
      final ch = String.fromCharCode(code);
      final mapped = (icao ? _icao[ch] : null) ?? _plain[ch];
      if (mapped != null) {
        out.write(mapped);
      } else if (_letterOrDigit.hasMatch(ch)) {
        out.write(ch);
      } else if (_separator.hasMatch(ch)) {
        out.write(' ');
      } else if (code < 0x300 || code > 0x36F) {
        // Combining marks left by a decomposed accent are dropped; any other
        // letter (another script) is kept so two different names never match.
        out.write(ch);
      }
    }
    return out.toString().split(' ').where((w) => w.isNotEmpty).toList()..sort();
  }

  /// Same name, ignoring case, accents, hyphens, word order and MRZ fillers.
  static bool sameName(String a, String b) {
    if (nameWords(a).isEmpty || nameWords(b).isEmpty) return false;
    for (final ia in const [false, true]) {
      for (final ib in const [false, true]) {
        if (listEquals(nameWords(a, icao: ia), nameWords(b, icao: ib))) return true;
      }
    }
    return false;
  }

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// ISO code for an MRZ three-letter code, a stored ISO code or a country
  /// or nationality name; null when it isn't recognised.
  static String? countryIso(String stored) {
    final v = stored.trim();
    if (v.isEmpty) return null;
    return (Mrz.country(v.toUpperCase()) ?? Countries.lookup(v))?.iso;
  }

  static ConsistencyLine _names(String a, String b, {required String aLabel, required String bLabel}) {
    if (a.trim().isEmpty || b.trim().isEmpty) {
      final missing = a.trim().isEmpty ? aLabel : bLabel;
      return ConsistencyLine(name, ConsistencyResult.notCompared, 'There is no name from $missing to compare.');
    }
    if (sameName(a, b)) {
      return const ConsistencyLine(
        name,
        ConsistencyResult.match,
        'Same name, ignoring capitals, accents, hyphens and word order.',
      );
    }
    return ConsistencyLine(
      name,
      ConsistencyResult.mismatch,
      '${_cap(aLabel)} says “${a.trim()}”; $bLabel says “${b.trim()}”. '
      'A machine-readable zone shortens long names and respells some letters, so compare with the document itself.',
    );
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static ConsistencyLine _births(DateTime? a, DateTime? b, {required String aLabel, required String bLabel}) {
    if (a == null || b == null) {
      final missing = a == null ? aLabel : bLabel;
      return ConsistencyLine(
        birthDate,
        ConsistencyResult.notCompared,
        'There is no date of birth from $missing to compare.',
      );
    }
    if (a.year == b.year && a.month == b.month && a.day == b.day) {
      return ConsistencyLine(birthDate, ConsistencyResult.match, 'Both say ${_ymd(a)}.');
    }
    return ConsistencyLine(
      birthDate,
      ConsistencyResult.mismatch,
      '${_cap(aLabel)} says ${_ymd(a)}; $bLabel says ${_ymd(b)}. One of them may have been typed or read wrongly.',
    );
  }

  static ConsistencyLine _nationalities(String a, String b, {required String aLabel, required String bLabel}) {
    if (a.trim().isEmpty || b.trim().isEmpty) {
      final missing = a.trim().isEmpty ? aLabel : bLabel;
      return ConsistencyLine(
        nationality,
        ConsistencyResult.notCompared,
        'There is no nationality from $missing to compare.',
      );
    }
    final ia = countryIso(a), ib = countryIso(b);
    if (ia == null || ib == null) {
      return ConsistencyLine(
        nationality,
        ConsistencyResult.notCompared,
        'NOMAD doesn’t recognise “${ia == null ? a.trim() : b.trim()}” as a country, so it can’t compare.',
      );
    }
    final ca = Countries.byIso(ia)!, cb = Countries.byIso(ib)!;
    if (ia == ib) return ConsistencyLine(nationality, ConsistencyResult.match, 'Both say ${ca.name}.');
    return ConsistencyLine(
      nationality,
      ConsistencyResult.mismatch,
      '${_cap(aLabel)} says ${ca.name}; $bLabel says ${cb.name}. '
      'Someone with two nationalities may hold a passport from the other one.',
    );
  }

  static List<ConsistencyLine> _unread(String what) => [
    for (final field in const [name, birthDate, nationality])
      ConsistencyLine(
        field,
        ConsistencyResult.notCompared,
        'The machine-readable zone of $what hasn’t been read. Scan or type it (edit the document) to compare.',
      ),
  ];

  /// The passport to compare with: not archived, the one valid the longest.
  static TravelDocument? currentPassport(Iterable<TravelDocument> docs) {
    final passports = docs.where((d) => d.type == DocumentType.passport && !d.archived).toList()
      ..sort((a, b) => (b.expiresOn ?? DateTime(0)).compareTo(a.expiresOn ?? DateTime(0)));
    return passports.firstOrNull;
  }

  /// A traveler's (or companion's) profile against their passport's MRZ.
  /// A companion's record has no birth date or nationality: those two are
  /// not compared rather than guessed.
  static ConsistencyReport profileAndPassport({
    required String profileName,
    required DateTime? profileBirthDate,
    required String profileNationality,
    required TravelDocument passport,
    bool companion = false,
  }) {
    const title = 'Profile and passport';
    final m = passport.mrz;
    if (m == null) return ConsistencyReport(title: title, lines: _unread('the passport'));
    const a = 'the profile', b = 'the passport';
    return ConsistencyReport(
      title: title,
      lines: [
        _names(profileName, m.fullName, aLabel: a, bLabel: b),
        if (companion)
          const ConsistencyLine(
            birthDate,
            ConsistencyResult.notCompared,
            'A companion’s record has no date of birth to compare.',
          )
        else
          _births(profileBirthDate, m.birthDate, aLabel: a, bLabel: b),
        if (companion)
          const ConsistencyLine(
            nationality,
            ConsistencyResult.notCompared,
            'A companion’s record has no nationality to compare.',
          )
        else
          _nationalities(profileNationality, m.nationality, aLabel: a, bLabel: b),
      ],
    );
  }

  /// A visa against the holder's passport, both from their MRZ.
  static ConsistencyReport visaAndPassport(TravelDocument visa, TravelDocument? passport) {
    final title = 'Visa and passport${visa.title.trim().isEmpty ? '' : ' · ${visa.title.trim()}'}';
    if (passport == null) {
      return ConsistencyReport(
        title: title,
        lines: [
          for (final field in const [name, birthDate, nationality])
            ConsistencyLine(field, ConsistencyResult.notCompared, 'There is no passport on file for this person.'),
        ],
      );
    }
    final note = passportEndsBeforeVisa(visa, passport);
    final notes = [?note];
    final v = visa.mrz, p = passport.mrz;
    if (v == null || p == null) {
      return ConsistencyReport(
        title: title,
        lines: _unread(
          v == null && p == null
              ? 'the visa and of the passport'
              : v == null
              ? 'the visa'
              : 'the passport',
        ),
        notes: notes,
      );
    }
    const a = 'the visa', b = 'the passport';
    return ConsistencyReport(
      title: title,
      lines: [
        _names(v.fullName, p.fullName, aLabel: a, bLabel: b),
        _births(v.birthDate, p.birthDate, aLabel: a, bLabel: b),
        _nationalities(v.nationality, p.nationality, aLabel: a, bLabel: b),
      ],
      notes: notes,
    );
  }

  /// A plain remark when the passport's expiry date is before the visa's.
  /// Information only: NOMAD doesn't know what any country requires.
  static String? passportEndsBeforeVisa(TravelDocument visa, TravelDocument passport) {
    final v = visa.expiresOn, p = passport.expiresOn;
    if (v == null || p == null) return null;
    final vd = DateTime(v.year, v.month, v.day), pd = DateTime(p.year, p.month, p.day);
    if (!pd.isBefore(vd)) return null;
    return 'The passport expires on ${_ymd(pd)}, before the visa ends on ${_ymd(vd)}. '
        'Check with the issuing authority what that means for the visa.';
  }

  /// Every comparison that concerns one person, from their documents:
  /// profile and passport, then each visa and the passport. Archived
  /// documents are left out. Empty when there is no passport and no visa.
  static List<ConsistencyReport> forPerson({
    required String profileName,
    required DateTime? profileBirthDate,
    required String profileNationality,
    required Iterable<TravelDocument> documents,
    bool companion = false,
  }) {
    final passport = currentPassport(documents);
    return [
      if (passport != null)
        profileAndPassport(
          profileName: profileName,
          profileBirthDate: profileBirthDate,
          profileNationality: profileNationality,
          passport: passport,
          companion: companion,
        ),
      for (final d in documents)
        if (d.type == DocumentType.visa && !d.archived) visaAndPassport(d, passport),
    ];
  }

  /// The comparisons shown on one document's screen: a passport against the
  /// profile, a visa against the passport. Empty for other documents.
  static List<ConsistencyReport> forDocument({
    required TravelDocument document,
    required String profileName,
    required DateTime? profileBirthDate,
    required String profileNationality,
    required Iterable<TravelDocument> holderDocuments,
    bool companion = false,
  }) => switch (document.type) {
    DocumentType.passport => [
      profileAndPassport(
        profileName: profileName,
        profileBirthDate: profileBirthDate,
        profileNationality: profileNationality,
        passport: document,
        companion: companion,
      ),
    ],
    DocumentType.visa => [visaAndPassport(document, currentPassport(holderDocuments))],
    _ => const [],
  };
}
