import 'package:flutter/foundation.dart';

import 'care_models.dart';

/// Something to check with a pharmacist before taking a medicine.
@immutable
class MedicineWarning {
  const MedicineWarning(this.text, {this.allergy = false});

  final String text;

  /// It touches one of the person's allergies (shown in red).
  final bool allergy;
}

/// Common brands and what they contain (international names). Small on
/// purpose: the usual travel medicines. The person's own "active ingredient"
/// always counts first.
const _brands = <String, String>{
  'doliprane': 'paracetamol',
  'dafalgan': 'paracetamol',
  'efferalgan': 'paracetamol',
  'panadol': 'paracetamol',
  'tylenol': 'paracetamol',
  'acetaminophen': 'paracetamol',
  'advil': 'ibuprofen',
  'nurofen': 'ibuprofen',
  'brufen': 'ibuprofen',
  'motrin': 'ibuprofen',
  'aspegic': 'aspirin',
  'aspirine': 'aspirin',
  'kardegic': 'aspirin',
  'voltaren': 'diclofenac',
  'voltarene': 'diclofenac',
  'aleve': 'naproxen',
  'augmentin': 'amoxicillin clavulanic acid',
  'clamoxyl': 'amoxicillin',
  'amoxil': 'amoxicillin',
  'bactrim': 'sulfamethoxazole trimethoprim',
  'ventolin': 'salbutamol',
  'ventoline': 'salbutamol',
  'albuterol': 'salbutamol',
};

/// Families: an allergy to one member usually means avoiding the others.
const _families = <String, Set<String>>{
  'penicillin': {
    'penicillin',
    'pénicilline',
    'penicilline',
    'amoxicillin',
    'amoxicilline',
    'ampicillin',
    'flucloxacillin',
    'piperacillin',
  },
  'anti-inflammatory (NSAID)': {
    'aspirin',
    'aspirine',
    'ibuprofen',
    'ibuprofène',
    'naproxen',
    'diclofenac',
    'ketoprofen',
    'nsaid',
    'nsaids',
  },
  'sulfa drug': {'sulfa', 'sulfamethoxazole', 'sulfonamide', 'sulfonamides', 'cotrimoxazole'},
};

Set<String> _words(String? s) =>
    (s ?? '').toLowerCase().split(RegExp(r'[^\p{L}]+', unicode: true)).where((w) => w.length > 2).toSet();

/// What a medicine contains, as words: its ingredient, its name, and what its
/// brand is known to contain.
Set<String> _contents(String name, String? ingredient) {
  final words = {..._words(name), ..._words(ingredient)};
  for (final w in [...words]) {
    if (_brands[w] case final known?) words.addAll(_words(known));
  }
  return words;
}

String? _family(Set<String> words) {
  for (final MapEntry(:key, :value) in _families.entries) {
    if (words.intersection(value).isNotEmpty) return key;
  }
  return null;
}

/// Checks a medicine about to be added against the person's own card: their
/// allergies (the same substance, or its family) and the medicines they
/// already take (the same ingredient twice). Only what the card says; it is
/// a prompt to ask a pharmacist, never a clearance.
List<MedicineWarning> checkMedicine({
  required String name,
  String? ingredient,
  required CareRecord card,
  String? replacingId,
}) {
  final has = _contents(name, ingredient);
  if (has.isEmpty) return const [];
  final out = <MedicineWarning>[];
  final family = _family(has);

  for (final a in card.allergies) {
    final allergy = _contents(a.name, null);
    final same = allergy.intersection(has).difference(const {'acid', 'drug', 'drugs'});
    final severe = a.severity == Severity.severe ? ' (severe)' : '';
    if (same.isNotEmpty) {
      out.add(MedicineWarning('You are allergic to ${a.name}$severe, and this contains ${same.first}.', allergy: true));
    } else if (family != null && _family(allergy) == family) {
      out.add(
        MedicineWarning(
          'You are allergic to ${a.name}$severe. This is in the same family ($family): ask before taking it.',
          allergy: true,
        ),
      );
    }
  }

  // The same ingredient twice: the doses add up.
  final mine = _contents('', ingredient).isEmpty
      ? has.intersection(_brands.values.expand(_words).toSet())
      : _contents('', ingredient);
  for (final m in card.medications) {
    if (m.id == replacingId || m.name.toLowerCase() == name.trim().toLowerCase()) continue;
    final theirs = _contents(m.name, m.ingredient);
    final shared = mine.intersection(theirs).difference(const {'acid'});
    if (shared.isNotEmpty) {
      out.add(MedicineWarning('You already take ${shared.first} in ${m.name}: together the doses add up.'));
    }
  }
  return out;
}
