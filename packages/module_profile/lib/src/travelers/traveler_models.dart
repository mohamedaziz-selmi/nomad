import 'package:flutter/foundation.dart';

DateTime? _date(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
int? _ms(DateTime? d) => d?.millisecondsSinceEpoch;
List<String> _strings(Object? v) => v is List
    ? [
        for (final x in v)
          if (x is String && x.trim().isNotEmpty) x.trim(),
      ]
    : const [];
String _s(Object? v) => v is String ? v : '';

/// Whole years between [birth] and [on].
int ageOn(DateTime birth, DateTime on) {
  var age = on.year - birth.year;
  if (on.month < birth.month || (on.month == birth.month && on.day < birth.day)) age--;
  return age;
}

/// A person this account travels as or for (themself, a child, a parent…).
/// Not an account: the account is `UserAccount` (who signs in).
@immutable
class Traveler {
  const Traveler({
    required this.id,
    required this.ownerId,
    required this.fullName,
    required this.createdAt,
    required this.updatedAt,
    this.primary = false,
    this.dateOfBirth,
    this.nationality = '',
    this.phone = '',
    this.preferredLanguage = '',
    this.specialRequirements = '',
    this.accessibility = '',
    this.dietary = '',
    this.tags = const [],
    this.guardianId,
    this.relationshipToAccount = '',
  });

  final String id;

  /// The account (`NomadSession.userId`) that manages this traveler.
  final String ownerId;
  final bool primary;
  final String fullName;
  final DateTime? dateOfBirth;
  final String nationality;
  final String phone;
  final String preferredLanguage;
  final String specialRequirements;
  final String accessibility;

  /// Only what the person chose to give.
  final String dietary;
  final List<String> tags;

  /// Another traveler of the same account who is this traveler's guardian.
  final String? guardianId;

  /// e.g. "Me", "Daughter". Free text, never inferred.
  final String relationshipToAccount;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool isMinorOn(DateTime day) => dateOfBirth != null && ageOn(dateOfBirth!, day) < 18;

  /// Share of the useful fields filled in (0–1). Optional, voluntary fields
  /// like dietary needs are not counted against the person.
  double get completeness {
    final checks = [
      fullName.trim().isNotEmpty,
      dateOfBirth != null,
      nationality.trim().isNotEmpty,
      phone.trim().isNotEmpty,
      preferredLanguage.trim().isNotEmpty,
    ];
    return checks.where((c) => c).length / checks.length;
  }

  List<String> get missing => [
    if (dateOfBirth == null) 'Date of birth',
    if (nationality.trim().isEmpty) 'Nationality',
    if (phone.trim().isEmpty) 'Phone number',
    if (preferredLanguage.trim().isEmpty) 'Preferred language',
  ];

  Map<String, Object?> secretJson() => {
    'fullName': fullName,
    'dateOfBirth': _ms(dateOfBirth),
    'nationality': nationality,
    'phone': phone,
    'preferredLanguage': preferredLanguage,
    'specialRequirements': specialRequirements,
    'accessibility': accessibility,
    'dietary': dietary,
    'tags': tags,
    'relationship': relationshipToAccount,
  };

  static Traveler fromParts({
    required String id,
    required String ownerId,
    required bool primary,
    required String? guardianId,
    required DateTime createdAt,
    required DateTime updatedAt,
    required Map<String, Object?> secret,
  }) => Traveler(
    id: id,
    ownerId: ownerId,
    primary: primary,
    guardianId: guardianId,
    createdAt: createdAt,
    updatedAt: updatedAt,
    fullName: _s(secret['fullName']),
    dateOfBirth: _date(secret['dateOfBirth']),
    nationality: _s(secret['nationality']),
    phone: _s(secret['phone']),
    preferredLanguage: _s(secret['preferredLanguage']),
    specialRequirements: _s(secret['specialRequirements']),
    accessibility: _s(secret['accessibility']),
    dietary: _s(secret['dietary']),
    tags: _strings(secret['tags']),
    relationshipToAccount: _s(secret['relationship']),
  );
}

/// Whose document it is: one of the account's travelers or companions.
/// Both live in the same wallet; a companion's papers are never filed under
/// the main traveler.
enum DocumentHolder {
  traveler,
  companion;

  static DocumentHolder parse(Object? v) => values.where((h) => h.name == v).firstOrNull ?? traveler;
}

enum CompanionRelationship {
  family('Family member'),
  friend('Friend'),
  partner('Partner'),
  colleague('Colleague'),
  other('Other');

  const CompanionRelationship(this.label);
  final String label;
  static CompanionRelationship parse(Object? v) => values.where((r) => r.name == v).firstOrNull ?? other;
}

/// Someone this account travels with. A record only, not an account.
@immutable
class Companion {
  const Companion({
    required this.id,
    required this.ownerId,
    required this.fullName,
    required this.relationship,
    required this.createdAt,
    required this.updatedAt,
    this.phone = '',
    this.medicalProfessional = false,
    this.preferredLanguage = '',
    this.travelPreferences = '',
    this.accessibility = '',
    this.photoFile,
  });

  final String id;
  final String ownerId;
  final String fullName;
  final String phone;
  final CompanionRelationship relationship;

  /// Only ever set by the person, never guessed.
  final bool medicalProfessional;
  final String preferredLanguage;
  final String travelPreferences;
  final String accessibility;

  /// An encrypted photo file name in the Profile file store; null for none.
  final String? photoFile;
  final DateTime createdAt;
  final DateTime updatedAt;

  Map<String, Object?> secretJson() => {
    'fullName': fullName,
    'phone': phone,
    'relationship': relationship.name,
    'medical': medicalProfessional,
    'preferredLanguage': preferredLanguage,
    'travelPreferences': travelPreferences,
    'accessibility': accessibility,
    'photo': photoFile,
  };

  static Companion fromParts({
    required String id,
    required String ownerId,
    required DateTime createdAt,
    required DateTime updatedAt,
    required Map<String, Object?> secret,
  }) => Companion(
    id: id,
    ownerId: ownerId,
    createdAt: createdAt,
    updatedAt: updatedAt,
    fullName: _s(secret['fullName']),
    phone: _s(secret['phone']),
    relationship: CompanionRelationship.parse(secret['relationship']),
    medicalProfessional: secret['medical'] == true,
    preferredLanguage: _s(secret['preferredLanguage']),
    travelPreferences: _s(secret['travelPreferences']),
    accessibility: _s(secret['accessibility']),
    photoFile: secret['photo'] is String ? secret['photo']! as String : null,
  );
}

enum DocumentType {
  passport('Passport'),
  nationalId('National identity card'),
  visa('Visa'),
  drivingLicence('Driving licence'),
  insurance('Travel insurance'),
  residencePermit('Residence permit'),
  vaccination('Vaccination certificate'),
  travelAuthorisation('Travel authorisation'),
  birthCertificate('Birth certificate'),
  other('Other document');

  const DocumentType(this.label);
  final String label;

  /// A stored type this version doesn't know (a newer app, an old backup)
  /// reads as [other]: the document is never lost.
  static DocumentType parse(Object? v) => values.where((t) => t.name == v).firstOrNull ?? other;

  /// False for documents that never expire: no expiry date is asked or kept.
  bool get hasExpiry => this != birthCertificate;

  /// The expiry date can't be left out.
  bool get requiresExpiry => this == passport || this == visa;

  /// Carries a machine-readable zone that NOMAD can read.
  bool get hasMrz => this == passport || this == nationalId || this == residencePermit || this == visa;

  /// How early NOMAD flags an upcoming expiry. Many countries ask for a
  /// passport valid six months beyond the trip, so passports warn earlier;
  /// a residence permit takes long to renew; an authorisation is quick.
  Duration get warnBefore => switch (this) {
    passport => const Duration(days: 183),
    residencePermit => const Duration(days: 90),
    travelAuthorisation || vaccination => const Duration(days: 30),
    _ => const Duration(days: 60),
  };

  /// What the number field is called for this kind of document.
  String get numberLabel => switch (this) {
    vaccination => 'Certificate identifier',
    travelAuthorisation => 'Authorisation or application number',
    birthCertificate => 'Certificate or register number',
    residencePermit => 'Permit number',
    _ => 'Document number',
  };
}

enum RenewalStatus {
  notNeeded('No renewal needed'),
  planned('Renewal planned'),
  inProgress('Renewal in progress'),
  renewed('Renewed');

  const RenewalStatus(this.label);
  final String label;
  static RenewalStatus parse(Object? v) => values.where((r) => r.name == v).firstOrNull ?? notNeeded;
}

enum DocumentState {
  valid('Valid'),
  expiringSoon('Expiring soon'),
  expired('Expired'),
  noExpiry('No expiry date');

  const DocumentState(this.label);
  final String label;
}

/// A calendar day as `yyyy-MM-dd` text (no time zone to shift it).
String? _dayText(DateTime? d) => d == null
    ? null
    : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _dayFrom(Object? v) {
  if (v is! String) return null;
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(v);
  if (m == null) return null;
  final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  return d.month == int.parse(m[2]!) ? d : null;
}

/// What a document's machine-readable zone says about its holder, kept with
/// the document (encrypted) so it can be compared with the traveler's
/// profile and other documents. It is what was read, not proof of anything.
@immutable
class MrzIdentity {
  const MrzIdentity({
    this.surname = '',
    this.givenNames = '',
    this.birthDate,
    this.nationality = '',
    this.sex = '',
    this.format = '',
    this.checksOk = false,
  });

  final String surname;
  final String givenNames;
  final DateTime? birthDate;

  /// ICAO three-letter code as printed in the MRZ (e.g. `TUN`, `D`).
  final String nationality;

  /// `M`, `F`, `X` or empty when the MRZ leaves it out.
  final String sex;

  /// `TD3`, `TD1`, `TD2`, `MRV-A` or `MRV-B`.
  final String format;

  /// Whether every check digit matched when it was read.
  final bool checksOk;

  String get fullName => '$givenNames $surname'.trim();

  Map<String, Object?> toJson() => {
    'surname': surname,
    'givenNames': givenNames,
    'birthDate': _dayText(birthDate),
    'nationality': nationality,
    'sex': sex,
    'format': format,
    'checksOk': checksOk,
  };

  /// Null for a missing or unreadable value: older rows have none.
  static MrzIdentity? fromJson(Object? v) {
    if (v is! Map) return null;
    return MrzIdentity(
      surname: _s(v['surname']),
      givenNames: _s(v['givenNames']),
      birthDate: _dayFrom(v['birthDate']),
      nationality: _s(v['nationality']),
      sex: _s(v['sex']),
      format: _s(v['format']),
      checksOk: v['checksOk'] == true,
    );
  }
}

/// One dose on a vaccination certificate, as written in the certificate.
@immutable
class VaccinationDose {
  const VaccinationDose({
    this.productCode = '',
    this.product = '',
    this.doseNumber = 0,
    this.totalDoses = 0,
    this.date,
    this.country = '',
    this.issuer = '',
    this.certificateId = '',
  });

  /// The product's code in the certificate (e.g. `EU/1/20/1528`).
  final String productCode;

  /// Its name (e.g. "Comirnaty"); the code itself when it isn't a known one.
  final String product;

  /// "Dose [doseNumber] of [totalDoses]"; 0 when the certificate doesn't say.
  final int doseNumber;
  final int totalDoses;
  final DateTime? date;

  /// Country of vaccination (ISO code where the certificate uses one).
  final String country;
  final String issuer;

  /// The certificate's unique identifier (UVCI).
  final String certificateId;

  Map<String, Object?> toJson() => {
    'productCode': productCode,
    'product': product,
    'dose': doseNumber,
    'of': totalDoses,
    'date': _dayText(date),
    'country': country,
    'issuer': issuer,
    'id': certificateId,
  };

  static VaccinationDose? fromJson(Object? v) {
    if (v is! Map) return null;
    int n(Object? x) => x is int && x > 0 && x < 100 ? x : 0;
    return VaccinationDose(
      productCode: _s(v['productCode']),
      product: _s(v['product']),
      doseNumber: n(v['dose']),
      totalDoses: n(v['of']),
      date: _dayFrom(v['date']),
      country: _s(v['country']),
      issuer: _s(v['issuer']),
      certificateId: _s(v['id']),
    );
  }
}

/// What was read from vaccination certificate codes, kept with one
/// vaccination document: the holder as the code names them and the doses.
/// Read from the code only: its signature was not verified.
@immutable
class VaccinationRecord {
  const VaccinationRecord({
    this.holderName = '',
    this.standardName = '',
    this.birthDate = '',
    this.doses = const [],
    this.codeExpiresOn,
  });

  final String holderName;

  /// The ICAO 9303 spelling of the name, as in a passport's MRZ.
  final String standardName;

  /// As written in the code: a full date, or only a year or year and month.
  final String birthDate;

  /// In order: lowest dose number first, then by date.
  final List<VaccinationDose> doses;

  /// Until when the scanned code itself is technically valid, if it says.
  final DateTime? codeExpiresOn;

  /// The most recent dose (highest number, then latest date).
  VaccinationDose? get latest => doses.lastOrNull;

  /// "2 of 2 doses, last on 2021-05-29". Empty without doses.
  String get summary {
    final last = latest;
    if (last == null) return '';
    final count = last.doseNumber == 0
        ? '${doses.length} ${doses.length == 1 ? 'dose' : 'doses'}'
        : last.totalDoses == 0
        ? 'Dose ${last.doseNumber}'
        : '${last.doseNumber} of ${last.totalDoses} doses';
    return last.date == null ? count : '$count, last on ${_dayText(last.date)}';
  }

  static List<VaccinationDose> _ordered(Iterable<VaccinationDose> doses) => [...doses]
    ..sort((a, b) {
      if (a.doseNumber != b.doseNumber) return a.doseNumber.compareTo(b.doseNumber);
      return (a.date ?? DateTime(0)).compareTo(b.date ?? DateTime(0));
    });

  /// This record with the doses of [other] added. The same dose scanned
  /// twice (same identifier, or same number and date) is kept once.
  VaccinationRecord merge(VaccinationRecord other) {
    final all = [...doses];
    for (final d in other.doses) {
      final same = all.any(
        (x) =>
            (d.certificateId.isNotEmpty && x.certificateId == d.certificateId) ||
            (x.doseNumber == d.doseNumber && x.date == d.date && x.productCode == d.productCode),
      );
      if (!same) all.add(d);
    }
    final exp = [codeExpiresOn, other.codeExpiresOn].whereType<DateTime>().toList()..sort();
    return VaccinationRecord(
      holderName: other.holderName.isEmpty ? holderName : other.holderName,
      standardName: other.standardName.isEmpty ? standardName : other.standardName,
      birthDate: other.birthDate.isEmpty ? birthDate : other.birthDate,
      doses: _ordered(all),
      codeExpiresOn: exp.lastOrNull,
    );
  }

  VaccinationRecord without(VaccinationDose dose) => VaccinationRecord(
    holderName: holderName,
    standardName: standardName,
    birthDate: birthDate,
    doses: [
      for (final d in doses)
        if (!identical(d, dose)) d,
    ],
    codeExpiresOn: codeExpiresOn,
  );

  Map<String, Object?> toJson() => {
    'holderName': holderName,
    'standardName': standardName,
    'birthDate': birthDate,
    'doses': [for (final d in doses) d.toJson()],
    'codeExpiresOn': _dayText(codeExpiresOn),
    // Kept in the record so it is never mistaken for a checked certificate.
    'signatureVerified': false,
  };

  static VaccinationRecord? fromJson(Object? v) {
    if (v is! Map) return null;
    final doses = v['doses'];
    return VaccinationRecord(
      holderName: _s(v['holderName']),
      standardName: _s(v['standardName']),
      birthDate: _s(v['birthDate']),
      doses: _ordered([
        if (doses is List)
          for (final d in doses) ?VaccinationDose.fromJson(d),
      ]),
      codeExpiresOn: _dayFrom(v['codeExpiresOn']),
    );
  }
}

/// What kind of visa it is, as printed on it or chosen by the person.
enum VisaCategory {
  airportTransitA('A · airport transit'),
  shortStayC('C · short stay'),
  longStayD('D · long stay'),
  tourist('Tourist'),
  business('Business'),
  transit('Transit'),
  student('Student'),
  other('Other');

  const VisaCategory(this.label);
  final String label;
  static VisaCategory? parse(Object? v) => values.where((c) => c.name == v).firstOrNull;
}

/// How many times the visa lets its holder enter, as printed on it.
enum VisaEntries {
  single('Single entry'),
  two('Two entries'),
  multiple('Multiple entries');

  const VisaEntries(this.label);
  final String label;
  static VisaEntries? parse(Object? v) => values.where((e) => e.name == v).firstOrNull;
}

/// Where a visa stands today, from its own dates only.
enum VisaStatus {
  notYetValid('Not yet valid'),
  valid('Valid'),
  expiringSoon('Expiring soon'),
  expired('Expired');

  const VisaStatus(this.label);
  final String label;
}

/// The details printed on a visa, kept with the visa document. The visa's
/// "valid until" is the document's expiry date and its issuing country is
/// the document's. NOMAD records them; it doesn't work out any stay rules.
@immutable
class VisaDetails {
  const VisaDetails({this.category, this.validFrom, this.entries, this.stayDays, this.remarks = ''});

  final VisaCategory? category;
  final DateTime? validFrom;
  final VisaEntries? entries;

  /// Authorised duration of stay in days, as printed.
  final int? stayDays;
  final String remarks;

  bool get isEmpty =>
      category == null && validFrom == null && entries == null && stayDays == null && remarks.trim().isEmpty;

  Map<String, Object?> toJson() => {
    'category': category?.name,
    'validFrom': _dayText(validFrom),
    'entries': entries?.name,
    'stayDays': stayDays,
    'remarks': remarks,
  };

  static VisaDetails? fromJson(Object? v) {
    if (v is! Map) return null;
    final days = v['stayDays'];
    return VisaDetails(
      category: VisaCategory.parse(v['category']),
      validFrom: _dayFrom(v['validFrom']),
      entries: VisaEntries.parse(v['entries']),
      stayDays: days is int && days > 0 && days <= 3660 ? days : null,
      remarks: _s(v['remarks']),
    );
  }
}

/// A travel document in the wallet. NOMAD stores what the person typed; it
/// never checks or claims that a document is authentic.
@immutable
class TravelDocument {
  const TravelDocument({
    required this.id,
    required this.ownerId,
    required this.travelerId,
    required this.type,
    required this.number,
    required this.createdAt,
    required this.updatedAt,
    this.title = '',
    this.issuingCountry = '',
    this.issuedOn,
    this.expiresOn,
    this.renewal = RenewalStatus.notNeeded,
    this.notes = '',
    this.holder = DocumentHolder.traveler,
    this.mrz,
    this.archivedAt,
    this.replacesId,
    this.visa,
    this.vaccination,
  });

  final String id;
  final String ownerId;

  /// Structured details of a visa (type, valid from, entries, stay); null
  /// for other documents and for visas saved before they existed.
  final VisaDetails? visa;

  /// Doses read from vaccination certificate codes; null when none was read.
  final VaccinationRecord? vaccination;

  /// A visa's status from its dates: not yet valid before "valid from",
  /// otherwise as its expiry says. Null for other documents.
  VisaStatus? visaStatusOn(DateTime today) {
    if (type != DocumentType.visa) return null;
    final day = DateTime(today.year, today.month, today.day);
    final from = visa?.validFrom;
    final state = stateOn(day);
    if (state == DocumentState.expired) return VisaStatus.expired;
    if (from != null && DateTime(from.year, from.month, from.day).isAfter(day)) return VisaStatus.notYetValid;
    return state == DocumentState.expiringSoon ? VisaStatus.expiringSoon : VisaStatus.valid;
  }

  /// Whole days until a visa starts (positive while it is not yet valid).
  int? daysUntilValid(DateTime today) {
    final from = visa?.validFrom;
    if (from == null) return null;
    return DateTime(from.year, from.month, from.day).difference(DateTime(today.year, today.month, today.day)).inDays;
  }

  /// The holder as read from the document's MRZ, when it was scanned or typed.
  final MrzIdentity? mrz;

  /// When the document was put away (replaced by a new one, usually). An
  /// archived document stays in the wallet under "Archived" but no longer
  /// counts for alerts, banners or checks. Reversible.
  final DateTime? archivedAt;

  /// The older document this one renews, if any.
  final String? replacesId;

  bool get archived => archivedAt != null;

  /// False once the document is archived or marked renewed: its expiry is
  /// dealt with and must not raise banners, alerts or failed checks.
  bool get watched => !archived && renewal != RenewalStatus.renewed;

  /// Expired and still needing attention.
  bool needsAttentionOn(DateTime today) => watched && stateOn(today) == DocumentState.expired;

  /// The id of the person it belongs to: a traveler, or a companion when
  /// [holder] is [DocumentHolder.companion].
  final String travelerId;
  final DocumentHolder holder;

  String get holderId => travelerId;
  final DocumentType type;

  /// e.g. the visa's country or the insurer; optional.
  final String title;

  /// Encrypted at rest and never logged.
  final String number;
  final String issuingCountry;
  final DateTime? issuedOn;
  final DateTime? expiresOn;
  final RenewalStatus renewal;
  final String notes;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Whole days until expiry (negative once expired); null without a date.
  int? daysLeft(DateTime today) {
    final e = expiresOn;
    if (e == null) return null;
    return DateTime(e.year, e.month, e.day).difference(DateTime(today.year, today.month, today.day)).inDays;
  }

  DocumentState stateOn(DateTime today) {
    final left = daysLeft(today);
    if (left == null) return DocumentState.noExpiry;
    if (left < 0) return DocumentState.expired;
    if (left <= type.warnBefore.inDays) return DocumentState.expiringSoon;
    return DocumentState.valid;
  }

  /// "1234" → "•••• 34": enough to recognise it on screen.
  String get maskedNumber {
    final n = number.replaceAll(RegExp(r'\s'), '');
    if (n.length <= 2) return '••••';
    return '•••• ${n.substring(n.length - 2)}';
  }

  String get displayName => title.trim().isEmpty ? type.label : '${type.label} · ${title.trim()}';

  Map<String, Object?> secretJson() => {
    'title': title,
    'number': number,
    'issuingCountry': issuingCountry,
    'issuedOn': _ms(issuedOn),
    'expiresOn': _ms(expiresOn),
    'renewal': renewal.name,
    'notes': notes,
    // Added later: left out when empty, so older rows and backups look the same.
    if (mrz != null) 'mrz': mrz!.toJson(),
    if (archivedAt != null) 'archivedAt': _ms(archivedAt),
    if (replacesId != null) 'replaces': replacesId,
    if (visa != null && !visa!.isEmpty) 'visa': visa!.toJson(),
    if (vaccination != null) 'vaccination': vaccination!.toJson(),
  };

  /// A copy with some fields changed. [clearExpiry], [clearMrz], [clearArchived]
  /// and [clearReplaces] empty a field (null means "keep").
  TravelDocument copyWith({
    String? id,
    String? travelerId,
    DocumentHolder? holder,
    DocumentType? type,
    String? number,
    String? title,
    String? issuingCountry,
    DateTime? issuedOn,
    DateTime? expiresOn,
    RenewalStatus? renewal,
    String? notes,
    DateTime? createdAt,
    DateTime? updatedAt,
    MrzIdentity? mrz,
    DateTime? archivedAt,
    String? replacesId,
    bool clearExpiry = false,
    bool clearMrz = false,
    bool clearArchived = false,
    bool clearReplaces = false,
    VisaDetails? visa,
    VaccinationRecord? vaccination,
    bool clearVisa = false,
    bool clearVaccination = false,
  }) => TravelDocument(
    visa: clearVisa ? null : visa ?? this.visa,
    vaccination: clearVaccination ? null : vaccination ?? this.vaccination,
    id: id ?? this.id,
    ownerId: ownerId,
    travelerId: travelerId ?? this.travelerId,
    holder: holder ?? this.holder,
    type: type ?? this.type,
    number: number ?? this.number,
    title: title ?? this.title,
    issuingCountry: issuingCountry ?? this.issuingCountry,
    issuedOn: issuedOn ?? this.issuedOn,
    expiresOn: clearExpiry ? null : expiresOn ?? this.expiresOn,
    renewal: renewal ?? this.renewal,
    notes: notes ?? this.notes,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    mrz: clearMrz ? null : mrz ?? this.mrz,
    archivedAt: clearArchived ? null : archivedAt ?? this.archivedAt,
    replacesId: clearReplaces ? null : replacesId ?? this.replacesId,
  );

  static TravelDocument fromParts({
    required String id,
    required String ownerId,
    required String travelerId,
    required DocumentType type,
    required DateTime createdAt,
    required DateTime updatedAt,
    required Map<String, Object?> secret,
    DocumentHolder holder = DocumentHolder.traveler,
  }) => TravelDocument(
    id: id,
    ownerId: ownerId,
    travelerId: travelerId,
    holder: holder,
    type: type,
    createdAt: createdAt,
    updatedAt: updatedAt,
    title: _s(secret['title']),
    number: _s(secret['number']),
    issuingCountry: _s(secret['issuingCountry']),
    issuedOn: _date(secret['issuedOn']),
    expiresOn: _date(secret['expiresOn']),
    renewal: RenewalStatus.parse(secret['renewal']),
    notes: _s(secret['notes']),
    mrz: MrzIdentity.fromJson(secret['mrz']),
    archivedAt: _date(secret['archivedAt']),
    replacesId: secret['replaces'] is String ? secret['replaces']! as String : null,
    visa: VisaDetails.fromJson(secret['visa']),
    vaccination: VaccinationRecord.fromJson(secret['vaccination']),
  );
}

/// The steps of renewing a document, in order.
enum RenewalStep {
  expiryDetected('Expiry detected'),
  appointmentBooked('Appointment booked'),
  applicationSubmitted('Application submitted'),
  documentReceived('New document received');

  const RenewalStep(this.label);
  final String label;
}

/// The renewal of one document: an appointment, the application, the new
/// document. One per document; the person fills it in, NOMAD only reminds.
@immutable
class RenewalTask {
  const RenewalTask({
    required this.id,
    required this.ownerId,
    required this.documentId,
    required this.createdAt,
    required this.updatedAt,
    this.appointmentOn,
    this.appointmentMinutes,
    this.submittedOn,
    this.receivedOn,
    this.notes = '',
    this.replacementId,
  });

  final String id;
  final String ownerId;

  /// The document being renewed.
  final String documentId;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// The day of the appointment; null until one is booked.
  final DateTime? appointmentOn;

  /// Its time as minutes after midnight (630 = 10:30); optional.
  final int? appointmentMinutes;
  final DateTime? submittedOn;
  final DateTime? receivedOn;
  final String notes;

  /// The new document that replaced the old one, once it is in the wallet.
  final String? replacementId;

  /// "10:30", or null when no time was given.
  String? get appointmentTime {
    final m = appointmentMinutes;
    if (m == null) return null;
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  bool done(RenewalStep step) => switch (step) {
    RenewalStep.expiryDetected => true,
    RenewalStep.appointmentBooked => appointmentOn != null,
    RenewalStep.applicationSubmitted => submittedOn != null,
    RenewalStep.documentReceived => receivedOn != null,
  };

  /// The furthest step reached.
  RenewalStep get reached => RenewalStep.values.lastWhere(done);
  bool get finished => receivedOn != null;

  /// The document's renewal status that goes with this task.
  RenewalStatus get status => receivedOn != null
      ? RenewalStatus.renewed
      : submittedOn != null
      ? RenewalStatus.inProgress
      : RenewalStatus.planned;

  Map<String, Object?> secretJson() => {
    'appointmentOn': _dayText(appointmentOn),
    'appointmentMinutes': appointmentMinutes,
    'submittedOn': _dayText(submittedOn),
    'receivedOn': _dayText(receivedOn),
    'notes': notes,
    'replacement': replacementId,
  };

  static RenewalTask fromParts({
    required String id,
    required String ownerId,
    required String documentId,
    required DateTime createdAt,
    required DateTime updatedAt,
    required Map<String, Object?> secret,
  }) {
    final minutes = secret['appointmentMinutes'];
    return RenewalTask(
      id: id,
      ownerId: ownerId,
      documentId: documentId,
      createdAt: createdAt,
      updatedAt: updatedAt,
      appointmentOn: _dayFrom(secret['appointmentOn']),
      appointmentMinutes: minutes is int && minutes >= 0 && minutes < 24 * 60 ? minutes : null,
      submittedOn: _dayFrom(secret['submittedOn']),
      receivedOn: _dayFrom(secret['receivedOn']),
      notes: _s(secret['notes']),
      replacementId: secret['replacement'] is String ? secret['replacement']! as String : null,
    );
  }

  /// A copy with some fields changed; the `clear…` flags empty a field.
  RenewalTask copyWith({
    DateTime? appointmentOn,
    int? appointmentMinutes,
    DateTime? submittedOn,
    DateTime? receivedOn,
    String? notes,
    String? replacementId,
    bool clearAppointment = false,
    bool clearTime = false,
    bool clearSubmitted = false,
    bool clearReceived = false,
  }) => RenewalTask(
    id: id,
    ownerId: ownerId,
    documentId: documentId,
    createdAt: createdAt,
    updatedAt: updatedAt,
    appointmentOn: clearAppointment ? null : appointmentOn ?? this.appointmentOn,
    appointmentMinutes: clearAppointment || clearTime ? null : appointmentMinutes ?? this.appointmentMinutes,
    submittedOn: clearSubmitted ? null : submittedOn ?? this.submittedOn,
    receivedOn: clearReceived ? null : receivedOn ?? this.receivedOn,
    notes: notes ?? this.notes,
    replacementId: clearReceived ? null : replacementId ?? this.replacementId,
  );
}

/// One page or image attached to a document (stored encrypted).
@immutable
class DocumentPage {
  const DocumentPage({
    required this.id,
    required this.documentId,
    required this.position,
    required this.addedAt,
    this.mime = 'image/jpeg',
  });
  final String id;
  final String documentId;
  final int position;
  final DateTime addedAt;

  /// `image/jpeg`, `image/png` or `application/pdf`.
  final String mime;
  bool get isPdf => mime == 'application/pdf';
}

/// A previous state of a document, kept when it is edited.
@immutable
class DocumentVersion {
  const DocumentVersion({required this.id, required this.documentId, required this.savedAt, required this.document});
  final String id;
  final String documentId;
  final DateTime savedAt;
  final TravelDocument document;
}

/// Temporary access for another account on this phone. Explicit, time-limited
/// and revocable; files are included only when the owner says so.
@immutable
class DocumentShare {
  const DocumentShare({
    required this.id,
    required this.documentId,
    required this.ownerId,
    required this.granteeId,
    required this.includeFiles,
    required this.createdAt,
    required this.expiresAt,
    this.revokedAt,
  });

  final String id;
  final String documentId;
  final String ownerId;
  final String granteeId;
  final bool includeFiles;
  final DateTime createdAt;
  final DateTime expiresAt;
  final DateTime? revokedAt;

  bool activeAt(DateTime now) => revokedAt == null && expiresAt.isAfter(now);
}

enum DocumentAction {
  created('Added'),
  edited('Edited'),
  viewed('Viewed'),
  pageAdded('Page added'),
  pageRemoved('Page removed'),
  pageViewed('Page opened'),
  shared('Shared'),
  shareRevoked('Sharing stopped'),
  viewedByShare('Viewed through a share'),
  archived('Archived'),
  unarchived('Taken out of the archive');

  const DocumentAction(this.label);
  final String label;
  static DocumentAction? parse(Object? v) => values.where((a) => a.name == v).firstOrNull;
}

/// Who did what to a document. Never holds the document's content.
@immutable
class DocumentAccess {
  const DocumentAccess({required this.documentId, required this.actorId, required this.action, required this.at});
  final String documentId;
  final String actorId;
  final DocumentAction action;
  final DateTime at;
}

enum AssignmentRole {
  organizer('Trip organizer'),
  guardian('Guardian'),
  primaryTraveler('Primary traveler'),
  companion('Travel companion');

  const AssignmentRole(this.label);
  final String label;
  static AssignmentRole parse(Object? v) => values.where((r) => r.name == v).firstOrNull ?? companion;
}

/// A companion or traveler on a trip. Trips belong to Bookings: Profile only
/// keeps the trip's id, and only for trips the account is shown to own.
@immutable
class TripAssignment {
  const TripAssignment({
    required this.id,
    required this.ownerId,
    required this.tripId,
    required this.role,
    required this.createdAt,
    this.companionId,
    this.travelerId,
    this.startsOn,
    this.endsOn,
  });

  final String id;
  final String ownerId;
  final String tripId;
  final String? companionId;
  final String? travelerId;
  final AssignmentRole role;
  final DateTime? startsOn;
  final DateTime? endsOn;
  final DateTime createdAt;
}

/// What "Add everyone" did to a trip: who was added (so it can be undone)
/// and how many people were on it already.
@immutable
class BulkAssignment {
  const BulkAssignment({required this.added, required this.alreadyOnTrip});
  final List<TripAssignment> added;
  final int alreadyOnTrip;

  /// "Added 4 people, 1 was already on the trip."
  String get summary {
    final n = added.length;
    if (n == 0) {
      return alreadyOnTrip == 0 ? 'There is no one to add yet.' : 'Everyone is already on this trip.';
    }
    final people = 'Added $n ${n == 1 ? 'person' : 'people'}';
    if (alreadyOnTrip == 0) return '$people.';
    return '$people, $alreadyOnTrip ${alreadyOnTrip == 1 ? 'was' : 'were'} already on the trip.';
  }
}

/// Someone on a trip, with the assignment that put them there.
@immutable
class TripParticipant {
  const TripParticipant({required this.assignment, required this.name, required this.holder, required this.personId});
  final TripAssignment assignment;
  final String name;
  final DocumentHolder holder;
  final String personId;
}

/// One thing to prepare for a trip, optionally for one person.
@immutable
class ChecklistItem {
  const ChecklistItem({
    required this.id,
    required this.ownerId,
    required this.tripId,
    required this.title,
    required this.createdAt,
    this.notes = '',
    this.done = false,
    this.dueOn,
    this.personKind,
    this.personId,
    this.requirementId,
  });

  final String id;
  final String ownerId;
  final String tripId;
  final String title;
  final String notes;
  final bool done;
  final DateTime? dueOn;
  final DocumentHolder? personKind;
  final String? personId;

  /// The destination requirement it came from, if any.
  final String? requirementId;
  final DateTime createdAt;
}

/// Something the person wrote down as needed to enter a country. Their own
/// notes, never official advice: NOMAD doesn't know or invent entry rules.
@immutable
class DestinationRequirement {
  const DestinationRequirement({
    required this.id,
    required this.ownerId,
    required this.countryIso,
    required this.title,
    required this.createdAt,
    this.notes = '',
    this.tripId,
    this.personKind,
    this.personId,
  });

  final String id;
  final String ownerId;
  final String countryIso;
  final String title;
  final String notes;

  /// Null: applies to every trip to that country.
  final String? tripId;
  final DocumentHolder? personKind;
  final String? personId;
  final DateTime createdAt;
}
