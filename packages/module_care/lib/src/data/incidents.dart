import 'package:flutter/foundation.dart';

import 'care_models.dart';

/// Where an incident stands.
enum IncidentStatus {
  ongoing('Ongoing'),
  treated('Being treated'),
  resolved('Resolved');

  const IncidentStatus(this.label);
  final String label;

  static IncidentStatus parse(Object? name) => values.where((s) => s.name == name).firstOrNull ?? ongoing;
}

/// Something that happened to the person's health: a fall, a fever, an
/// allergic reaction. A journal entry for the person and for a doctor later
/// (what, when, where, what was done), not a diagnosis.
@immutable
class Incident {
  const Incident({
    required this.id,
    required this.userId,
    required this.title,
    required this.happenedAt,
    required this.createdAt,
    required this.updatedAt,
    this.symptoms,
    this.notes,
    this.severity = Severity.mild,
    this.treatment,
    this.status = IncidentStatus.ongoing,
    this.latitude,
    this.longitude,
    this.place,
  });

  final String id;
  final String userId;

  /// "Fell on the stairs", "Fever".
  final String title;
  final DateTime happenedAt;
  final String? symptoms;
  final String? notes;
  final Severity severity;

  /// What was done: "Paracetamol 1 g, ice", "Seen at Hospital São José".
  final String? treatment;
  final IncidentStatus status;

  /// Where it happened, from the phone (when the person allowed it).
  final double? latitude, longitude;

  /// The country, or a place the person typed.
  final String? place;
  final DateTime createdAt, updatedAt;

  bool get located => latitude != null && longitude != null;

  Incident copyWith({
    String? title,
    DateTime? happenedAt,
    String? Function()? symptoms,
    String? Function()? notes,
    Severity? severity,
    String? Function()? treatment,
    IncidentStatus? status,
    ({double latitude, double longitude})? Function()? location,
    String? Function()? place,
    DateTime? updatedAt,
  }) {
    final at = location == null ? (latitude: latitude, longitude: longitude) : location();
    return Incident(
      id: id,
      userId: userId,
      title: title ?? this.title,
      happenedAt: happenedAt ?? this.happenedAt,
      symptoms: symptoms == null ? this.symptoms : symptoms(),
      notes: notes == null ? this.notes : notes(),
      severity: severity ?? this.severity,
      treatment: treatment == null ? this.treatment : treatment(),
      status: status ?? this.status,
      latitude: at?.latitude,
      longitude: at?.longitude,
      place: place == null ? this.place : place(),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// How worrying an incident looks from what was written: decision support,
/// never a diagnosis.
enum IncidentRisk { low, watch, urgent }

@immutable
class RiskReading {
  const RiskReading(this.risk, this.reasons);

  final IncidentRisk risk;

  /// The warning signs found, in plain words ("trouble breathing").
  final List<String> reasons;
}

/// Warning signs that mean "call the emergency number now", whatever else is
/// written. From the usual first-aid red flags (breathing, chest pain,
/// consciousness, stroke signs, heavy bleeding, anaphylaxis, seizures, a head
/// injury with vomiting or confusion, self-harm). English and French.
const _urgent = <String, String>{
  r"can'?t breathe|cannot breathe|trouble breathing|difficulty breathing|hard to breathe|short(ness)? of breath|choking|du mal à respirer|respire mal|étouff":
      'trouble breathing',
  r'chest (pain|tight|pressure)|pain in (my |the )?chest|douleur (à la|dans la) poitrine|oppression': 'chest pain',
  r'faint(ed)?|passed out|unconscious|collapsed|unresponsive|évanoui|perdu connaissance|inconscient':
      'fainting or unconsciousness',
  r"face droop|slurred|can'?t speak|cannot speak|numb(ness)? on one side|weak(ness)? on one side|paralys":
      'signs of a stroke',
  r"heavy bleeding|bleeding heavily|won'?t stop bleeding|lot of blood|saigne beaucoup|hémorragie": 'heavy bleeding',
  r'swollen (lips|tongue|throat|face)|swelling of the (lips|tongue|throat|face)|throat\b[^.]{0,20}\b(closing|tight|swell)|tight throat|anaphyla|gorge (gonflée|serrée)':
      'swelling or tightness in the face or throat',
  r'seizure|convuls|épilep|crise convulsive': 'a seizure',
  r'suicid|kill myself|hurt myself|self-harm|me tuer|me faire du mal': 'thoughts of harming yourself',
  r'stiff neck|nuque raide': 'a stiff neck with illness',
};

/// Worth watching: see a doctor or pharmacist if it doesn't get better.
const _watch = <String, String>{
  r'fever|temperature|fièvre': 'fever',
  r'vomit|throw(ing)? up|vomi': 'vomiting',
  r'diarrh': 'diarrhoea',
  r'dizz|vertig|étourdi': 'dizziness',
  r'rash|hives|urticaire|éruption': 'a rash',
  r'swell|swollen|gonfl': 'swelling',
  r'burn|brûl': 'a burn',
  r'bite|bitten|sting|stung|piqûre|morsure': 'a bite or sting',
  r'fractur|broken|cassé|sprain|entorse': 'a possible sprain or fracture',
  r'\bhead\b|tête': 'a knock to the head',
};

RiskReading assessIncident(Incident i, CareRecord card) {
  final text = [i.title, i.symptoms, i.notes].whereType<String>().join(' . ').toLowerCase();
  bool has(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(text);
  final urgent = [
    for (final MapEntry(:key, :value) in _urgent.entries)
      if (has(key)) value,
    // A knock to the head that brings vomiting, confusion or drowsiness.
    if (has(r'\bhead\b|tête') && has(r'vomit|confus|drows|sleepy|vomi|somnol'))
      'a head injury with vomiting or confusion',
    // One of the person's own severe allergies, named in what happened.
    for (final a in card.allergies)
      if (a.severity == Severity.severe && has(RegExp.escape(a.name.toLowerCase()))) 'your severe allergy to ${a.name}',
  ];
  if (urgent.isNotEmpty) return RiskReading(IncidentRisk.urgent, urgent.toSet().toList());
  final watch = [
    for (final MapEntry(:key, :value) in _watch.entries)
      if (has(key)) value,
  ];
  if (watch.isNotEmpty || i.severity != Severity.mild) {
    return RiskReading(IncidentRisk.watch, [if (i.severity == Severity.severe) 'you marked it severe', ...watch]);
  }
  return const RiskReading(IncidentRisk.low, []);
}
