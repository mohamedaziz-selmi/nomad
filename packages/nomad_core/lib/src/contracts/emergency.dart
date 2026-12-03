import 'package:flutter/widgets.dart';

/// Information the Emergency screen shows (handoff §3.3, §9.1).
///
/// **Synchronous local reads only.** Each call must return within 50 ms from
/// local storage, with no network. Keep the data in memory (load it at start-up
/// and update it on change) so these are plain field reads. Unimplemented
/// methods return null and the section is hidden.
abstract class EmergencyInfoProvider {
  const EmergencyInfoProvider();

  /// Care.
  EmergencyContact? emergencyContact() => null;

  /// Care.
  MedicalCard? medicalCard() => null;

  /// Care. Only shown once reviewed.
  EmergencyPlan? emergencyPlan() => null;

  /// Bookings: a booking that covers [date]. A saved address, never a location.
  StayAddress? stayAddressFor(DateTime date) => null;
}

@immutable
class EmergencyContact {
  const EmergencyContact({required this.name, required this.phone, this.displayPhone});

  final String name;

  /// Dialable number (E.164 preferred).
  final String phone;

  /// How to show it, if different (e.g. spaced or partly masked).
  final String? displayPhone;
}

@immutable
class MedicalCard {
  const MedicalCard({
    this.holderName,
    this.allergies = const [],
    this.conditions = const [],
    this.medications = const [],
    this.bloodType,
    this.notes,
    this.translation,
  });

  final String? holderName;

  /// The same card in the language of the country the person is in (or the
  /// one they prepared last), for a responder who doesn't read theirs.
  final MedicalCardTranslation? translation;
  final List<String> allergies;
  final List<String> conditions;
  final List<String> medications;
  final String? bloodType;
  final String? notes;

  bool get isEmpty =>
      allergies.isEmpty && conditions.isEmpty && medications.isEmpty && bloodType == null && notes == null;
}

/// [MedicalCard] in another language: labels and entries, already translated.
@immutable
class MedicalCardTranslation {
  const MedicalCardTranslation({
    required this.language,
    required this.title,
    required this.labels,
    this.allergies = const [],
    this.conditions = const [],
    this.medications = const [],
    this.notes,
  });

  /// Its own name, e.g. "Português".
  final String language;

  /// "Cartão médico".
  final String title;

  /// Translated labels: `allergies`, `conditions`, `medicines`, `blood`, `note`.
  final Map<String, String> labels;
  final List<String> allergies;
  final List<String> conditions;
  final List<String> medications;
  final String? notes;
}

@immutable
class EmergencyPlan {
  const EmergencyPlan({required this.title, this.reviewedAt, this.reader});

  final String title;

  /// Null = never reviewed: the plan is not shown.
  final DateTime? reviewedAt;

  /// Read-only view opened above the emergency screen. Must render from local data.
  final WidgetBuilder? reader;
}

@immutable
class StayAddress {
  const StayAddress({required this.name, required this.address});

  final String name;
  final String address;
}
