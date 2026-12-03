import 'package:flutter/foundation.dart';

import 'document_validation.dart';
import 'traveler_models.dart';

/// Where a scanned value came from, shown beside it on the review screen.
enum ScanSource {
  mrz('from MRZ'),
  text('from text'),
  notFound('not found: enter it'),
  edited('entered by you');

  const ScanSource(this.label);
  final String label;
}

/// One value read from a visa, with where it came from.
@immutable
class Scanned<T> {
  const Scanned(this.value, this.source);
  const Scanned.missing() : value = null, source = ScanSource.notFound;
  final T? value;
  final ScanSource source;
  bool get found => value != null;
}

/// What could be read from a photo of a visa sticker. Nothing here is saved
/// until the person has reviewed it.
@immutable
class VisaScan {
  const VisaScan({
    required this.number,
    required this.validUntil,
    required this.validFrom,
    required this.category,
    required this.entries,
    required this.stayDays,
    required this.issuingState,
    required this.holderName,
    required this.birthDate,
    required this.nationality,
    this.mrz,
  });

  final Scanned<String> number;
  final Scanned<DateTime> validUntil;
  final Scanned<DateTime> validFrom;
  final Scanned<VisaCategory> category;
  final Scanned<VisaEntries> entries;
  final Scanned<int> stayDays;

  /// ICAO three-letter code of the issuing state.
  final Scanned<String> issuingState;
  final Scanned<String> holderName;
  final Scanned<DateTime> birthDate;

  /// ICAO three-letter code.
  final Scanned<String> nationality;

  /// The visa's machine-readable zone, when one was found.
  final MrzData? mrz;

  /// True when nothing at all was recognised.
  bool get isEmpty =>
      mrz == null && !validUntil.found && !validFrom.found && !category.found && !entries.found && !stayDays.found;
}

/// Reads a visa sticker from OCR text.
///
/// The machine-readable zone of a visa (MRV-A, 2 lines of 44, or MRV-B, 2 of
/// 36) carries only the visa number, expiry date, holder name, birth date and
/// nationality. The visa type, number of entries, duration of stay and
/// "valid from" are printed above it, so they are looked for by their English
/// and French labels. Those are best guesses for the person to review, which
/// is why every value says where it came from.
abstract final class VisaTextParser {
  static const _accents = {
    'À': 'A', 'Â': 'A', 'Ä': 'A', 'Ç': 'C', 'È': 'E', 'É': 'E', 'Ê': 'E', 'Ë': 'E', //
    'Î': 'I', 'Ï': 'I', 'Ô': 'O', 'Ö': 'O', 'Ù': 'U', 'Û': 'U', 'Ü': 'U',
  };

  /// Upper case, accents dropped, MRZ fillers and odd quotes as spaces.
  static String _normal(String text) {
    final out = StringBuffer();
    for (final code in text.toUpperCase().runes) {
      final ch = String.fromCharCode(code);
      out.write(_accents[ch] ?? (ch == '<' || ch == '’' || ch == '`' || ch == '\t' ? ' ' : ch));
    }
    return out.toString();
  }

  static final _date = RegExp(r'(?<!\d)(\d{1,2})\s?[-./]\s?(\d{1,2})\s?[-./]\s?(\d{4}|\d{2})(?!\d)');

  static DateTime? _toDate(RegExpMatch m, DateTime today) {
    final d = int.parse(m[1]!), mo = int.parse(m[2]!);
    var y = int.parse(m[3]!);
    if (m[3]!.length == 2) {
      y += 2000;
      if (y > today.year + 30) y -= 100;
    }
    if (mo < 1 || mo > 12 || d < 1 || d > 31 || y < 1950) return null;
    final date = DateTime(y, mo, d);
    return date.month == mo ? date : null;
  }

  /// What follows a label: separators and the label's other-language twin
  /// ("/ TYPE DE VISA") are skipped by trying after every label match.
  static const _gap = r'[\s/:.,\-]*';
  static const _notLetter = r'(?![A-Z])';
  static const _notAfterLetter = r'(?<![A-Z])';

  static final _typeLabel = RegExp(r'TYPE(\s*(OF|DE|DU)\s*VISA)?|CATEGOR(Y|IE)');
  static final _typeValue = RegExp('^$_gap([ACD])(?![A-Z0-9])');
  static final _entriesLabel = RegExp(r"(NUMBER\s*OF\s*|NOMBRE\s*D\s*['’]?\s*)?ENTR(IES|EES)");
  static final _entriesValue = RegExp('^$_gap(MULT[A-Z]*|SINGLE|ONE|UNE|TWO|DOUBLE|DEUX|\\d{1,2})$_notLetter');
  static final _stayLabel = RegExp(r'DURATION\s*OF\s*STAY|DUREE\s*(DE|DU)\s*SEJOUR');
  static final _stayValue = RegExp('^$_gap(\\d{1,3})(?!\\d)');
  static final _stayLoose = RegExp(r'(?<!\d)(\d{1,3})\s*(DAYS|JOURS)' + _notLetter);
  static final _fromLabel = RegExp('VALID\\s*FROM|VALABLE\\s*DU|${_notAfterLetter}FROM$_notLetter');
  static final _untilLabel = RegExp('UNTIL|JUSQU|VALABLE\\s*AU|${_notAfterLetter}AU$_notLetter');

  /// The first value that directly follows any match of [label].
  static String? _after(String text, RegExp label, RegExp value) {
    for (final m in label.allMatches(text)) {
      final found = value.firstMatch(text.substring(m.end));
      if (found != null) return found[1];
    }
    return null;
  }

  static VisaCategory? _category(String text) {
    switch (_after(text, _typeLabel, _typeValue)) {
      case 'A':
        return VisaCategory.airportTransitA;
      case 'C':
        return VisaCategory.shortStayC;
      case 'D':
        return VisaCategory.longStayD;
    }
    if (RegExp(r'TOURIS').hasMatch(text)) return VisaCategory.tourist;
    if (RegExp(r'BUSINESS|AFFAIRES').hasMatch(text)) return VisaCategory.business;
    if (RegExp(r'STUDENT|ETUDIANT|ETUDES').hasMatch(text)) return VisaCategory.student;
    if (RegExp(r'TRANSIT').hasMatch(text)) return VisaCategory.transit;
    return null;
  }

  static VisaEntries? _entries(String text) {
    final v = _after(text, _entriesLabel, _entriesValue);
    if (v == null) return null;
    if (v.startsWith('MULT')) return VisaEntries.multiple;
    if (const {'SINGLE', 'ONE', 'UNE', '1', '01'}.contains(v)) return VisaEntries.single;
    if (const {'TWO', 'DOUBLE', 'DEUX', '2', '02'}.contains(v)) return VisaEntries.two;
    return null;
  }

  static int? _stay(String text) {
    final v = _after(text, _stayLabel, _stayValue) ?? _stayLoose.firstMatch(text)?[1];
    final days = v == null ? null : int.tryParse(v);
    return days != null && days > 0 && days <= 999 ? days : null;
  }

  /// The dates after the "from" and "until" labels. When both labels come
  /// before both dates (labels on one row, dates on the next), the first
  /// date is "from" and the second is "until".
  static (DateTime?, DateTime?) _validity(String text, DateTime today) {
    // Every date-looking piece keeps its place, readable or not: an
    // impossible date after a label means "not found", not "take the next".
    final dates = [for (final m in _date.allMatches(text)) (m.start, _toDate(m, today))];
    (int, DateTime)? after(int position, {int beyond = -1}) {
      final next = dates.where((d) => d.$1 >= position && d.$1 > beyond).firstOrNull;
      return next?.$2 == null ? null : (next!.$1, next.$2!);
    }

    final fromAt = _fromLabel.firstMatch(text)?.end;
    final from = fromAt == null ? null : after(fromAt);
    (int, DateTime)? until;
    for (final m in _untilLabel.allMatches(text)) {
      until = after(m.end, beyond: from?.$1 ?? -1);
      if (until != null) break;
    }
    // "From" can't be after "until": a misread pair is dropped, not guessed.
    if (from != null && until != null && !until.$2.isAfter(from.$2)) return (null, until.$2);
    return (from?.$2, until?.$2);
  }

  /// Reads [ocrText] (the whole visa sticker, MRZ included).
  static VisaScan parse(String ocrText, {DateTime? today}) {
    final now = today ?? DateTime.now();
    final parsed = Mrz.parse(ocrText, today: now);
    final mrz = parsed != null && parsed.isVisa ? parsed : null;
    final text = _normal(ocrText);
    final (from, until) = _validity(text, now);
    final category = _category(text), entries = _entries(text), stay = _stay(text);
    Scanned<T> fromMrz<T>(T? v) =>
        v == null || (v is String && v.isEmpty) ? Scanned<T>.missing() : Scanned(v, ScanSource.mrz);
    Scanned<T> fromText<T>(T? v) => v == null ? Scanned<T>.missing() : Scanned(v, ScanSource.text);
    return VisaScan(
      mrz: mrz,
      number: fromMrz(mrz?.documentNumber),
      validUntil: mrz?.expiryDate != null ? Scanned(mrz!.expiryDate, ScanSource.mrz) : fromText(until),
      validFrom: fromText(from),
      category: fromText(category),
      entries: fromText(entries),
      stayDays: fromText(stay),
      issuingState: fromMrz(mrz?.issuingState),
      holderName: fromMrz(mrz == null ? null : '${mrz.givenNames} ${mrz.surname}'.trim()),
      birthDate: fromMrz(mrz?.birthDate),
      nationality: fromMrz(mrz?.nationality),
    );
  }
}
