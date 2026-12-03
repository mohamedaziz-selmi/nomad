import 'package:flutter/foundation.dart';

/// ABO/Rh groups, as stored and shown.
const bloodTypes = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

enum HealthItemKind { allergy, condition }

/// How bad an allergic reaction gets. Severe is what a responder must see first.
enum Severity {
  mild('Mild'),
  moderate('Moderate'),
  severe('Severe');

  const Severity(this.label);
  final String label;

  static Severity? parse(Object? name) => values.where((s) => s.name == name).firstOrNull;
}

/// An allergy or a long-term condition on the medical card.
@immutable
class HealthItem {
  const HealthItem({
    required this.id,
    required this.userId,
    required this.kind,
    required this.name,
    required this.createdAt,
    this.severity,
    this.note,
  });

  final String id;
  final String userId;
  final HealthItemKind kind;
  final String name;

  /// Allergies only.
  final Severity? severity;
  final String? note;
  final DateTime createdAt;

  /// "Penicillin (severe)" — how the emergency screen lists it.
  String get line => severity == null ? name : '$name (${severity!.label.toLowerCase()})';
}

@immutable
class Medication {
  const Medication({
    required this.id,
    required this.userId,
    required this.name,
    required this.createdAt,
    this.dose,
    this.schedule,
    this.reason,
    this.ingredient,
    this.times = const [],
    this.startDate,
    this.endDate,
    this.asNeeded = false,
    this.remind = false,
    this.homeZone,
  });

  final String id;
  final String userId;
  final String name;

  /// When to take it each day, "HH:MM", in order (empty: no set times).
  final List<String> times;

  /// First and last day (dates only); null end: ongoing.
  final DateTime? startDate;
  final DateTime? endDate;

  /// Taken only when needed: no times, no reminders.
  final bool asNeeded;

  /// Notify at each time.
  final bool remind;

  /// Abroad: the times are kept in this time zone (IANA, e.g. "Africa/Tunis")
  /// instead of following the phone's clock. Null: the phone's clock.
  final String? homeZone;

  /// "08:00 · 20:00 · until 6 Nov", "When needed", or the free-text schedule.
  String? get whenLine {
    if (asNeeded) return 'When needed';
    if (times.isEmpty) return schedule;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final until = endDate == null ? null : 'until ${endDate!.day} ${months[endDate!.month - 1]}';
    return [times.join(' · '), ?until].join(' · ');
  }

  /// Taken on [day] (by date): within its start and end.
  bool activeOn(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    if (startDate case final s? when d.isBefore(DateTime(s.year, s.month, s.day))) return false;
    if (endDate case final e? when d.isAfter(DateTime(e.year, e.month, e.day))) return false;
    return true;
  }

  Medication copyWith({
    List<String>? times,
    DateTime? startDate,
    DateTime? endDate,
    bool clearEnd = false,
    bool? asNeeded,
    bool? remind,
    String? homeZone,
    bool clearZone = false,
  }) => Medication(
    id: id,
    userId: userId,
    name: name,
    createdAt: createdAt,
    dose: dose,
    schedule: schedule,
    reason: reason,
    ingredient: ingredient,
    times: times ?? this.times,
    startDate: startDate ?? this.startDate,
    endDate: clearEnd ? null : (endDate ?? this.endDate),
    asNeeded: asNeeded ?? this.asNeeded,
    remind: remind ?? this.remind,
    homeZone: clearZone ? null : (homeZone ?? this.homeZone),
  );

  /// The active ingredient (international name), e.g. "paracetamol" for
  /// Doliprane: the same medicine has other brand names abroad.
  final String? ingredient;

  /// "100 µg, 2 puffs"
  final String? dose;

  /// "When needed", "Every morning"
  final String? schedule;

  /// "Asthma"
  final String? reason;
  final DateTime createdAt;

  /// "Ventolin · 100 µg, 2 puffs · when needed"
  String get line => [name, ?dose, if (schedule case final s?) s.toLowerCase()].join(' · ');
}

@immutable
class CareContact {
  const CareContact({
    required this.id,
    required this.userId,
    required this.name,
    required this.phone,
    required this.createdAt,
    this.relation,
    this.primary = false,
  });

  final String id;
  final String userId;
  final String name;

  /// Dialable as typed (spaces allowed).
  final String phone;

  /// "Brother", "Doctor"
  final String? relation;

  /// The one the SOS screen calls and texts.
  final bool primary;
  final DateTime createdAt;

  CareContact copyWith({bool? primary}) => CareContact(
    id: id,
    userId: userId,
    name: name,
    phone: phone,
    createdAt: createdAt,
    relation: relation,
    primary: primary ?? this.primary,
  );
}

/// What to do when something specific happens ("Asthma attack").
@immutable
class CarePlan {
  const CarePlan({
    required this.id,
    required this.userId,
    required this.title,
    required this.steps,
    required this.updatedAt,
    this.situation,
    this.reviewedAt,
    this.forEmergency = false,
  });

  final String id;
  final String userId;
  final String title;

  /// When to use it: "Breathless, wheezing, can't finish a sentence".
  final String? situation;
  final List<String> steps;

  /// Null = not reviewed: never shown in an emergency (handoff §3.4).
  final DateTime? reviewedAt;

  /// The plan the SOS screen offers (one at a time).
  final bool forEmergency;
  final DateTime updatedAt;

  bool get reviewed => reviewedAt != null;

  CarePlan copyWith({DateTime? Function()? reviewedAt, bool? forEmergency, DateTime? updatedAt}) => CarePlan(
    id: id,
    userId: userId,
    title: title,
    steps: steps,
    situation: situation,
    reviewedAt: reviewedAt == null ? this.reviewedAt : reviewedAt(),
    forEmergency: forEmergency ?? this.forEmergency,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// Blood type and a free note for a responder ("Inhaler in my left pocket").
@immutable
class MedicalBasics {
  const MedicalBasics({this.bloodType, this.notes, this.updatedAt});

  final String? bloodType;
  final String? notes;
  final DateTime? updatedAt;
}

/// Everything Care holds for one person.
@immutable
class CareRecord {
  const CareRecord({
    this.basics = const MedicalBasics(),
    this.items = const [],
    this.medications = const [],
    this.contacts = const [],
    this.plans = const [],
  });

  final MedicalBasics basics;
  final List<HealthItem> items;
  final List<Medication> medications;
  final List<CareContact> contacts;
  final List<CarePlan> plans;

  /// Severe first, then by name.
  List<HealthItem> get allergies => items.where((i) => i.kind == HealthItemKind.allergy).toList()
    ..sort((a, b) {
      final s = (b.severity?.index ?? -1).compareTo(a.severity?.index ?? -1);
      return s != 0 ? s : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

  List<HealthItem> get conditions => items.where((i) => i.kind == HealthItemKind.condition).toList();

  CareContact? get primaryContact => contacts.where((c) => c.primary).firstOrNull ?? contacts.firstOrNull;

  /// The plan the SOS screen shows: the chosen one, if it has been reviewed.
  CarePlan? get emergencyPlan => plans.where((p) => p.forEmergency && p.reviewed).firstOrNull;

  bool get hasMedicalCard => basics.bloodType != null || items.isNotEmpty || medications.isNotEmpty;

  /// Ready for an emergency: medical card, a contact, a reviewed plan.
  int get readiness => [hasMedicalCard, contacts.isNotEmpty, emergencyPlan != null].where((x) => x).length;

  bool get isEmpty =>
      basics.bloodType == null &&
      basics.notes == null &&
      items.isEmpty &&
      medications.isEmpty &&
      contacts.isEmpty &&
      plans.isEmpty;
}
