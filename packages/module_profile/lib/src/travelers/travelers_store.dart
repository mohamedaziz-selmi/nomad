import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'document_validation.dart';
import 'profile_cipher.dart';
import 'traveler_models.dart';

class ProfileRecordException implements Exception {
  const ProfileRecordException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Travelers, companions, the travel document wallet and trip assignments
/// (Profile's own tables, `profile_…`). Every row carries the account that
/// owns it (`owner_id`) and every read and write checks it.
///
/// Personal fields are one AES-GCM sealed blob per row ([ProfileCipher]);
/// only ids, flags, types and timestamps stay readable for queries. Files
/// (document pages, companion photos) are sealed files in the app's private
/// storage, decrypted only in memory. Nothing here goes over the network.
class TravelersStore extends ChangeNotifier {
  TravelersStore._(this._db, this._cipher, this._files, this._clock, this.tripAccess, this.reminders);

  static Future<TravelersStore> open(
    Database db, {
    ProfileCipher? cipher,
    String? fileDirectory,
    DateTime Function() clock = DateTime.now,
    TripAccess? tripAccess,
    DatedReminders? reminders,
  }) async {
    await createTables(db);
    final files = fileDirectory ?? p.join(await getDatabasesPath(), 'profile_vault');
    return TravelersStore._(db, cipher, files, clock, tripAccess, reminders);
  }

  final Database _db;

  /// For the backup (same database, same account checks).
  Database get rawDatabase => _db;
  final ProfileCipher? _cipher;
  final String _files;
  final DateTime Function() _clock;

  /// Which trips belong to an account (Bookings). Null: trip features off.
  final TripAccess? tripAccess;

  /// Local notifications for document expiry (the phone's reminder service).
  /// Null: no alerts (tests, platforms without it).
  final DatedReminders? reminders;

  static final _random = Random.secure();
  static final phonePattern = RegExp(r'^\+?[0-9][0-9 ().-]{5,19}$');

  /// False when the phone gave no key: the wallet is off rather than unencrypted.
  bool get secure => _cipher != null;
  bool get canAssignTrips => tripAccess != null;

  /// Profile changes and trip changes (from Bookings), for trip screens.
  Listenable get tripScreenChanges => Listenable.merge([this, ?tripAccess?.changes]);

  static Future<void> createTables(DatabaseExecutor db) async {
    for (final sql in const [
      '''CREATE TABLE IF NOT EXISTS profile_travelers (
        id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, is_primary INTEGER NOT NULL DEFAULT 0 CHECK (is_primary IN (0, 1)),
        guardian_id TEXT, secret TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS profile_companions (
        id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, lookup TEXT NOT NULL, secret TEXT NOT NULL,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS profile_documents (
        id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, traveler_id TEXT NOT NULL, type TEXT NOT NULL,
        lookup TEXT NOT NULL, secret TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS profile_document_pages (
        id TEXT PRIMARY KEY, document_id TEXT NOT NULL, owner_id TEXT NOT NULL, file TEXT NOT NULL,
        position INTEGER NOT NULL, added_at INTEGER NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS profile_document_versions (
        id TEXT PRIMARY KEY, document_id TEXT NOT NULL, owner_id TEXT NOT NULL, secret TEXT NOT NULL,
        saved_at INTEGER NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS profile_document_shares (
        id TEXT PRIMARY KEY, document_id TEXT NOT NULL, owner_id TEXT NOT NULL, grantee_id TEXT NOT NULL,
        include_files INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL,
        revoked_at INTEGER)''',
      '''CREATE TABLE IF NOT EXISTS profile_document_access (
        id INTEGER PRIMARY KEY AUTOINCREMENT, document_id TEXT NOT NULL, owner_id TEXT NOT NULL,
        actor_id TEXT NOT NULL, action TEXT NOT NULL, at INTEGER NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS profile_trip_assignments (
        id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, trip_id TEXT NOT NULL, companion_id TEXT, traveler_id TEXT,
        role TEXT NOT NULL, starts_on INTEGER, ends_on INTEGER, created_at INTEGER NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS profile_trip_checklist (
        id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, trip_id TEXT NOT NULL, person_kind TEXT, person_id TEXT,
        title TEXT NOT NULL, notes TEXT NOT NULL DEFAULT '', done INTEGER NOT NULL DEFAULT 0 CHECK (done IN (0, 1)),
        due_on INTEGER, requirement_id TEXT, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      '''CREATE TABLE IF NOT EXISTS profile_destination_requirements (
        id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, country_iso TEXT NOT NULL, title TEXT NOT NULL,
        notes TEXT NOT NULL DEFAULT '', trip_id TEXT, person_kind TEXT, person_id TEXT,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      // One renewal task per document; its content is sealed like a document's.
      '''CREATE TABLE IF NOT EXISTS profile_renewal_tasks (
        id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, document_id TEXT NOT NULL, secret TEXT NOT NULL,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      'CREATE INDEX IF NOT EXISTS profile_renewals_document ON profile_renewal_tasks(owner_id, document_id)',
      'CREATE INDEX IF NOT EXISTS profile_checklist_trip ON profile_trip_checklist(owner_id, trip_id)',
      'CREATE INDEX IF NOT EXISTS profile_requirements_country ON profile_destination_requirements(owner_id, country_iso)',
      'CREATE INDEX IF NOT EXISTS profile_travelers_owner ON profile_travelers(owner_id)',
      'CREATE INDEX IF NOT EXISTS profile_companions_owner ON profile_companions(owner_id, lookup)',
      'CREATE INDEX IF NOT EXISTS profile_documents_owner ON profile_documents(owner_id, traveler_id)',
      'CREATE INDEX IF NOT EXISTS profile_documents_lookup ON profile_documents(owner_id, lookup)',
      'CREATE INDEX IF NOT EXISTS profile_pages_document ON profile_document_pages(document_id, position)',
      'CREATE INDEX IF NOT EXISTS profile_shares_grantee ON profile_document_shares(grantee_id, expires_at)',
      'CREATE INDEX IF NOT EXISTS profile_access_document ON profile_document_access(document_id, at)',
      'CREATE INDEX IF NOT EXISTS profile_assignments_trip ON profile_trip_assignments(owner_id, trip_id)',
    ]) {
      await db.execute(sql);
    }
    await _addMissingColumns(db);
    await _unassignRemovedPeople(db);
  }

  /// Checklist items and entry requirements for someone who was removed stay,
  /// for no one in particular (they used to keep a link that blocked editing).
  static Future<void> _unassignRemovedPeople(DatabaseExecutor db) async {
    for (final table in ['profile_trip_checklist', 'profile_destination_requirements']) {
      await db.execute(
        """UPDATE $table SET person_kind = NULL, person_id = NULL
        WHERE person_id IS NOT NULL AND NOT (
          (person_kind = 'traveler' AND EXISTS (SELECT 1 FROM profile_travelers t WHERE t.id = $table.person_id AND t.owner_id = $table.owner_id))
          OR (person_kind = 'companion' AND EXISTS (SELECT 1 FROM profile_companions c WHERE c.id = $table.person_id AND c.owner_id = $table.owner_id)))""",
      );
    }
  }

  /// Columns added after the first release. Existing rows take the defaults
  /// (documents belong to travelers, pages are JPEGs), so nothing is lost.
  static const _addedColumns = {
    'profile_documents': {'holder_kind': "TEXT NOT NULL DEFAULT 'traveler'"},
    'profile_document_pages': {'mime': "TEXT NOT NULL DEFAULT 'image/jpeg'"},
  };

  static Future<void> _addMissingColumns(DatabaseExecutor db) async {
    for (final MapEntry(key: table, value: columns) in _addedColumns.entries) {
      final existing = {for (final r in await db.rawQuery('PRAGMA table_info($table)')) r['name']! as String};
      for (final MapEntry(key: column, value: definition) in columns.entries) {
        if (!existing.contains(column)) await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
      }
    }
    await db.execute(
      'CREATE INDEX IF NOT EXISTS profile_documents_holder ON profile_documents(owner_id, holder_kind, traveler_id)',
    );
  }

  /// A phone number is optional; when given it must be a valid international
  /// number (stored E.164, e.g. "+21620123456").
  static bool _phoneOk(String phone) => phone.isEmpty || PhoneNumbers.isValid(phone);

  // Helpers -------------------------------------------------------------------

  ProfileCipher get _c {
    final c = _cipher;
    if (c == null) {
      throw const ProfileRecordException(
        'Secure storage isn’t available on this device, so travelers and documents can’t be saved.',
      );
    }
    return c;
  }

  static String newId(String prefix) =>
      '${prefix}_${List.generate(16, (_) => _random.nextInt(16).toRadixString(16)).join()}';

  String _seal(Map<String, Object?> json) => _c.seal(jsonEncode(json));

  Map<String, Object?> _open(Object? stored) => (jsonDecode(_c.open(stored! as String)) as Map).cast<String, Object?>();

  DateTime _at(Object? v) => DateTime.fromMillisecondsSinceEpoch(v! as int);

  static String _clean(String v, int max) {
    final t = v.trim();
    return t.length <= max ? t : t.substring(0, max);
  }

  static String _normal(String v) => v.toLowerCase().replaceAll(RegExp(r'[\s.\-/]'), '');

  // Travelers -----------------------------------------------------------------

  Future<List<Traveler>> travelers(String ownerId) async {
    _c;
    final rows = await _db.query('profile_travelers', where: 'owner_id = ?', whereArgs: [ownerId]);
    final list = [for (final r in rows) _traveler(r)];
    list.sort((a, b) {
      if (a.primary != b.primary) return a.primary ? -1 : 1;
      return a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase());
    });
    return list;
  }

  Future<Traveler?> traveler(String ownerId, String id) async {
    _c;
    final rows = await _db.query(
      'profile_travelers',
      where: 'id = ? AND owner_id = ?',
      whereArgs: [id, ownerId],
      limit: 1,
    );
    return rows.isEmpty ? null : _traveler(rows.single);
  }

  Traveler _traveler(Map<String, Object?> r) => Traveler.fromParts(
    id: r['id']! as String,
    ownerId: r['owner_id']! as String,
    primary: r['is_primary'] == 1,
    guardianId: r['guardian_id'] as String?,
    createdAt: _at(r['created_at']),
    updatedAt: _at(r['updated_at']),
    secret: _open(r['secret']),
  );

  Future<Traveler> saveTraveler(Traveler t) async {
    _c;
    final name = _clean(t.fullName, 80);
    if (name.isEmpty) throw const ProfileRecordException('Enter the traveler’s full name.');
    final today = _clock();
    if (t.dateOfBirth != null && t.dateOfBirth!.isAfter(today)) {
      throw const ProfileRecordException('The date of birth can’t be in the future.');
    }
    if (t.dateOfBirth != null && ageOn(t.dateOfBirth!, today) > 130) {
      throw const ProfileRecordException('Check the date of birth.');
    }
    final phone = t.phone.trim();
    if (!_phoneOk(phone)) throw const ProfileRecordException('Enter a valid phone number for the chosen country.');
    for (final field in [t.specialRequirements, t.accessibility, t.dietary]) {
      if (field.length > 1000) throw const ProfileRecordException('Keep each note under 1000 characters.');
    }
    final existing = await _db.query(
      'profile_travelers',
      columns: ['owner_id'],
      where: 'id = ?',
      whereArgs: [t.id],
      limit: 1,
    );
    if (existing.isNotEmpty && existing.single['owner_id'] != t.ownerId) {
      throw const ProfileRecordException('This traveler belongs to another account.');
    }
    if (t.guardianId != null) {
      if (t.guardianId == t.id) throw const ProfileRecordException('A traveler can’t be their own guardian.');
      final guardian = await traveler(t.ownerId, t.guardianId!);
      if (guardian == null) throw const ProfileRecordException('Choose a guardian from your own travelers.');
      if (guardian.guardianId == t.id) {
        throw const ProfileRecordException('Two travelers can’t be each other’s guardian.');
      }
    }
    final count =
        Sqflite.firstIntValue(
          await _db.rawQuery('SELECT COUNT(*) FROM profile_travelers WHERE owner_id = ? AND id != ?', [
            t.ownerId,
            t.id,
          ]),
        ) ??
        0;
    // The first traveler is the primary one; there is always exactly one.
    final primary = t.primary || count == 0;
    final clean = Traveler(
      id: t.id,
      ownerId: t.ownerId,
      fullName: name,
      primary: primary,
      dateOfBirth: t.dateOfBirth,
      nationality: _clean(t.nationality, 60),
      phone: phone,
      preferredLanguage: _clean(t.preferredLanguage, 40),
      specialRequirements: t.specialRequirements.trim(),
      accessibility: t.accessibility.trim(),
      dietary: t.dietary.trim(),
      tags: {
        for (final tag in t.tags)
          if (tag.trim().isNotEmpty) _clean(tag, 30),
      }.toList(),
      guardianId: t.guardianId,
      relationshipToAccount: _clean(t.relationshipToAccount, 40),
      createdAt: existing.isEmpty ? today : t.createdAt,
      updatedAt: today,
    );
    final values = {
      'id': clean.id,
      'owner_id': clean.ownerId,
      'is_primary': primary ? 1 : 0,
      'guardian_id': clean.guardianId,
      'secret': _seal(clean.secretJson()),
      'created_at': clean.createdAt.millisecondsSinceEpoch,
      'updated_at': clean.updatedAt.millisecondsSinceEpoch,
    };
    await _db.transaction((tx) async {
      if (primary) {
        await tx.update(
          'profile_travelers',
          {'is_primary': 0},
          where: 'owner_id = ? AND id != ?',
          whereArgs: [t.ownerId, t.id],
        );
      }
      if (existing.isEmpty) {
        await tx.insert('profile_travelers', values);
      } else {
        await tx.update('profile_travelers', values, where: 'id = ? AND owner_id = ?', whereArgs: [t.id, t.ownerId]);
      }
    });
    if (!primary && existing.isNotEmpty) await _ensurePrimary(t.ownerId);
    notifyListeners();
    return clean;
  }

  /// Keeps one primary traveler when the primary one is unset or deleted.
  Future<void> _ensurePrimary(String ownerId) async {
    final rows = await _db.query(
      'profile_travelers',
      columns: ['id', 'is_primary'],
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'created_at',
    );
    if (rows.isEmpty || rows.any((r) => r['is_primary'] == 1)) return;
    await _db.update(
      'profile_travelers',
      {'is_primary': 1},
      where: 'id = ? AND owner_id = ?',
      whereArgs: [rows.first['id'], ownerId],
    );
  }

  /// Deletes a traveler with their documents (and files) and assignments.
  Future<void> deleteTraveler(String ownerId, String id) async {
    final docs = await _db.query(
      'profile_documents',
      columns: ['id'],
      where: "owner_id = ? AND traveler_id = ? AND holder_kind = 'traveler'",
      whereArgs: [ownerId, id],
    );
    for (final d in docs) {
      await deleteDocument(ownerId, d['id']! as String, notify: false);
    }
    await _db.transaction((tx) async {
      await tx.delete('profile_trip_assignments', where: 'owner_id = ? AND traveler_id = ?', whereArgs: [ownerId, id]);
      await tx.update(
        'profile_travelers',
        {'guardian_id': null},
        where: 'owner_id = ? AND guardian_id = ?',
        whereArgs: [ownerId, id],
      );
      await tx.delete('profile_travelers', where: 'owner_id = ? AND id = ?', whereArgs: [ownerId, id]);
      await _unassignRemovedPeople(tx);
    });
    await _ensurePrimary(ownerId);
    notifyListeners();
    await rescheduleExpiryAlerts(ownerId);
  }

  // Companions ----------------------------------------------------------------

  Future<List<Companion>> companions(String ownerId, {String query = ''}) async {
    _c;
    final rows = await _db.query('profile_companions', where: 'owner_id = ?', whereArgs: [ownerId]);
    final q = query.trim().toLowerCase();
    final list = [
      for (final r in rows)
        if (_companion(r) case final c
            when q.isEmpty ||
                c.fullName.toLowerCase().contains(q) ||
                c.phone.contains(q) ||
                c.relationship.label.toLowerCase().contains(q))
          c,
    ];
    list.sort((a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));
    return list;
  }

  Future<Companion?> companion(String ownerId, String id) async {
    _c;
    final rows = await _db.query(
      'profile_companions',
      where: 'id = ? AND owner_id = ?',
      whereArgs: [id, ownerId],
      limit: 1,
    );
    return rows.isEmpty ? null : _companion(rows.single);
  }

  Companion _companion(Map<String, Object?> r) => Companion.fromParts(
    id: r['id']! as String,
    ownerId: r['owner_id']! as String,
    createdAt: _at(r['created_at']),
    updatedAt: _at(r['updated_at']),
    secret: _open(r['secret']),
  );

  Future<Companion> saveCompanion(Companion c) async {
    _c;
    final name = _clean(c.fullName, 80);
    if (name.isEmpty) throw const ProfileRecordException('Enter the companion’s full name.');
    final phone = c.phone.trim();
    if (!_phoneOk(phone)) throw const ProfileRecordException('Enter a valid phone number for the chosen country.');
    final existing = await _db.query(
      'profile_companions',
      columns: ['owner_id', 'secret'],
      where: 'id = ?',
      whereArgs: [c.id],
      limit: 1,
    );
    if (existing.isNotEmpty && existing.single['owner_id'] != c.ownerId) {
      throw const ProfileRecordException('This companion belongs to another account.');
    }
    // Duplicate: same name and phone (or same name, both without a phone).
    final lookup = _c.lookup('companion|${_normal(name)}|${phone.replaceAll(RegExp(r'[^0-9+]'), '')}');
    final dup = await _db.query(
      'profile_companions',
      columns: ['id'],
      where: 'owner_id = ? AND lookup = ? AND id != ?',
      whereArgs: [c.ownerId, lookup, c.id],
      limit: 1,
    );
    if (dup.isNotEmpty) throw const ProfileRecordException('This companion is already in your directory.');
    final now = _clock();
    final clean = Companion(
      id: c.id,
      ownerId: c.ownerId,
      fullName: name,
      phone: phone,
      relationship: c.relationship,
      medicalProfessional: c.medicalProfessional,
      preferredLanguage: _clean(c.preferredLanguage, 40),
      travelPreferences: c.travelPreferences.trim(),
      accessibility: c.accessibility.trim(),
      photoFile: c.photoFile,
      createdAt: existing.isEmpty ? now : c.createdAt,
      updatedAt: now,
    );
    final values = {
      'id': clean.id,
      'owner_id': clean.ownerId,
      'lookup': lookup,
      'secret': _seal(clean.secretJson()),
      'created_at': clean.createdAt.millisecondsSinceEpoch,
      'updated_at': clean.updatedAt.millisecondsSinceEpoch,
    };
    String? oldPhoto;
    if (existing.isEmpty) {
      await _db.insert('profile_companions', values);
    } else {
      oldPhoto = _open(existing.single['secret'])['photo'] as String?;
      await _db.update('profile_companions', values, where: 'id = ? AND owner_id = ?', whereArgs: [c.id, c.ownerId]);
    }
    if (oldPhoto != null && oldPhoto != clean.photoFile) await _deleteFile(c.ownerId, oldPhoto);
    notifyListeners();
    return clean;
  }

  /// Deletes a companion with their own documents (and files) and assignments.
  Future<void> deleteCompanion(String ownerId, String id) async {
    final c = await companion(ownerId, id);
    if (c == null) return;
    final docs = await _db.query(
      'profile_documents',
      columns: ['id'],
      where: "owner_id = ? AND traveler_id = ? AND holder_kind = 'companion'",
      whereArgs: [ownerId, id],
    );
    for (final d in docs) {
      await deleteDocument(ownerId, d['id']! as String, notify: false);
    }
    await _db.transaction((tx) async {
      await tx.delete('profile_trip_assignments', where: 'owner_id = ? AND companion_id = ?', whereArgs: [ownerId, id]);
      await tx.delete('profile_companions', where: 'owner_id = ? AND id = ?', whereArgs: [ownerId, id]);
      await _unassignRemovedPeople(tx);
    });
    if (c.photoFile != null) await _deleteFile(ownerId, c.photoFile!);
    notifyListeners();
    await rescheduleExpiryAlerts(ownerId);
  }

  // Documents -----------------------------------------------------------------

  /// The account's documents; [holderId] with [holder] narrows to one person.
  Future<List<TravelDocument>> documents(
    String ownerId, {
    String? travelerId,
    DocumentType? type,
    DocumentHolder? holder,
  }) async {
    _c;
    final where = [
      'owner_id = ?',
      if (travelerId != null) 'traveler_id = ?',
      if (type != null) 'type = ?',
      if (holder != null) 'holder_kind = ?',
    ];
    final rows = await _db.query(
      'profile_documents',
      where: where.join(' AND '),
      whereArgs: [ownerId, ?travelerId, ?type?.name, ?holder?.name],
    );
    final today = _clock();
    final list = [for (final r in rows) _document(r)];
    // Soonest expiry first; documents without a date last.
    list.sort((a, b) => (a.daysLeft(today) ?? 1 << 30).compareTo(b.daysLeft(today) ?? 1 << 30));
    return list;
  }

  /// The owner reads a document (logged as a view when [log] is true).
  Future<TravelDocument?> document(String ownerId, String id, {bool log = false}) async {
    _c;
    final rows = await _db.query(
      'profile_documents',
      where: 'id = ? AND owner_id = ?',
      whereArgs: [id, ownerId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    if (log) await _log(id, ownerId, ownerId, DocumentAction.viewed);
    return _document(rows.single);
  }

  TravelDocument _document(Map<String, Object?> r) => TravelDocument.fromParts(
    id: r['id']! as String,
    ownerId: r['owner_id']! as String,
    travelerId: r['traveler_id']! as String,
    holder: DocumentHolder.parse(r['holder_kind']),
    type: DocumentType.parse(r['type']),
    createdAt: _at(r['created_at']),
    updatedAt: _at(r['updated_at']),
    secret: _open(r['secret']),
  );

  /// The holder's name (traveler or companion) for display; null if gone.
  Future<String?> holderName(String ownerId, TravelDocument d) async => switch (d.holder) {
    DocumentHolder.traveler => (await traveler(ownerId, d.holderId))?.fullName,
    DocumentHolder.companion => (await companion(ownerId, d.holderId))?.fullName,
  };

  String _documentLookup(TravelDocument d) =>
      _c.lookup('document|${d.type.name}|${_normal(d.issuingCountry)}|${_normal(d.number)}');

  Future<TravelDocument> saveDocument(TravelDocument d) async {
    _c;
    // The holder must be one of this account's own travelers or companions.
    DateTime? birthDate;
    switch (d.holder) {
      case DocumentHolder.traveler:
        final t = await traveler(d.ownerId, d.travelerId);
        if (t == null) throw const ProfileRecordException('Choose one of your travelers for this document.');
        birthDate = t.dateOfBirth;
      case DocumentHolder.companion:
        if (await companion(d.ownerId, d.travelerId) == null) {
          throw const ProfileRecordException('Choose one of your companions for this document.');
        }
    }
    final check = DocumentValidation.check(d, today: _clock(), birthDate: birthDate);
    if (!check.canSave) throw ProfileRecordException(check.problems.first);
    final number = DocumentValidation.normalizeNumber(d.number);
    final existing = await _db.query('profile_documents', where: 'id = ?', whereArgs: [d.id], limit: 1);
    if (existing.isNotEmpty && existing.single['owner_id'] != d.ownerId) {
      throw const ProfileRecordException('This document belongs to another account.');
    }
    final now = _clock();
    final clean = d.copyWith(
      number: number,
      title: _clean(d.title, 60),
      // Stored as the ISO code when it's a known country.
      issuingCountry: Countries.lookup(d.issuingCountry)?.iso ?? _clean(d.issuingCountry, 60),
      notes: _clean(d.notes, 1000),
      createdAt: existing.isEmpty ? now : d.createdAt,
      updatedAt: now,
      // Details that belong to one kind of document don't follow a change of type.
      clearMrz: !d.type.hasMrz,
      clearVisa: d.type != DocumentType.visa,
      clearVaccination: d.type != DocumentType.vaccination,
      visa: d.visa == null
          ? null
          : VisaDetails(
              category: d.visa!.category,
              validFrom: d.visa!.validFrom,
              entries: d.visa!.entries,
              stayDays: d.visa!.stayDays,
              remarks: _clean(d.visa!.remarks, 300),
            ),
    );
    final lookup = _documentLookup(clean);
    final dup = await _db.query(
      'profile_documents',
      columns: ['id'],
      where: 'owner_id = ? AND lookup = ? AND id != ?',
      whereArgs: [d.ownerId, lookup, d.id],
      limit: 1,
    );
    if (dup.isNotEmpty) {
      throw const ProfileRecordException('This document is already in your wallet (same type, country and number).');
    }
    final values = {
      'id': clean.id,
      'owner_id': clean.ownerId,
      'traveler_id': clean.travelerId,
      'holder_kind': clean.holder.name,
      'type': clean.type.name,
      'lookup': lookup,
      'secret': _seal(clean.secretJson()),
      'created_at': clean.createdAt.millisecondsSinceEpoch,
      'updated_at': clean.updatedAt.millisecondsSinceEpoch,
    };
    await _db.transaction((tx) async {
      if (existing.isEmpty) {
        await tx.insert('profile_documents', values);
      } else {
        // The previous state is kept as a version (still encrypted).
        await tx.insert('profile_document_versions', {
          'id': newId('ver'),
          'document_id': d.id,
          'owner_id': d.ownerId,
          'secret': _seal({
            ...(_open(existing.single['secret'])),
            '_type': existing.single['type'],
            '_traveler': existing.single['traveler_id'],
            '_holder': existing.single['holder_kind'],
            '_updated': existing.single['updated_at'],
          }),
          'saved_at': now.millisecondsSinceEpoch,
        });
        await tx.update('profile_documents', values, where: 'id = ? AND owner_id = ?', whereArgs: [d.id, d.ownerId]);
      }
    });
    await _log(d.id, d.ownerId, d.ownerId, existing.isEmpty ? DocumentAction.created : DocumentAction.edited);
    notifyListeners();
    await rescheduleExpiryAlerts(d.ownerId);
    return clean;
  }

  Future<List<DocumentVersion>> versions(String ownerId, String documentId) async {
    _c;
    final rows = await _db.query(
      'profile_document_versions',
      where: 'owner_id = ? AND document_id = ?',
      whereArgs: [ownerId, documentId],
      orderBy: 'saved_at DESC',
      limit: 20,
    );
    return [
      for (final r in rows)
        if (_open(r['secret']) case final s)
          DocumentVersion(
            id: r['id']! as String,
            documentId: documentId,
            savedAt: _at(r['saved_at']),
            document: TravelDocument.fromParts(
              id: documentId,
              ownerId: ownerId,
              travelerId: s['_traveler'] as String? ?? '',
              holder: DocumentHolder.parse(s['_holder']),
              type: DocumentType.parse(s['_type']),
              createdAt: _at(r['saved_at']),
              updatedAt: s['_updated'] is int ? _at(s['_updated']) : _at(r['saved_at']),
              secret: s,
            ),
          ),
    ];
  }

  /// Deletes the document, its encrypted pages (files first), versions,
  /// shares and access history.
  Future<void> deleteDocument(String ownerId, String id, {bool notify = true}) async {
    final pages = await _db.query(
      'profile_document_pages',
      columns: ['file'],
      where: 'owner_id = ? AND document_id = ?',
      whereArgs: [ownerId, id],
    );
    for (final page in pages) {
      await _deleteFile(ownerId, page['file']! as String);
    }
    await _db.transaction((tx) async {
      for (final table in [
        'profile_document_pages',
        'profile_document_versions',
        'profile_document_shares',
        'profile_document_access',
        'profile_renewal_tasks',
      ]) {
        await tx.delete(table, where: 'owner_id = ? AND document_id = ?', whereArgs: [ownerId, id]);
      }
      await tx.delete('profile_documents', where: 'owner_id = ? AND id = ?', whereArgs: [ownerId, id]);
    });
    if (notify) {
      notifyListeners();
      await rescheduleExpiryAlerts(ownerId);
    }
  }

  /// Rewrites a document's sealed content in place: no version is kept and
  /// nothing is validated again. For changes that aren't edits of the
  /// document itself (archiving, the renewal status following its task).
  Future<TravelDocument?> _patchDocument(
    String ownerId,
    String id,
    TravelDocument Function(TravelDocument current) change,
  ) async {
    final current = await document(ownerId, id);
    if (current == null) return null;
    final next = change(current).copyWith(updatedAt: _clock());
    await _db.update(
      'profile_documents',
      {'secret': _seal(next.secretJson()), 'updated_at': next.updatedAt.millisecondsSinceEpoch},
      where: 'id = ? AND owner_id = ?',
      whereArgs: [id, ownerId],
    );
    return next;
  }

  /// Archives a document or takes it back out. An archived document stays in
  /// the wallet (under "Archived") with its pages, but no longer counts for
  /// banners, checklists or alerts.
  Future<TravelDocument> setArchived(String ownerId, String id, {required bool archived}) async {
    _c;
    final now = _clock();
    final next = await _patchDocument(
      ownerId,
      id,
      (d) => archived ? d.copyWith(archivedAt: d.archivedAt ?? now) : d.copyWith(clearArchived: true),
    );
    if (next == null) throw const ProfileRecordException('Document not found.');
    await _log(id, ownerId, ownerId, archived ? DocumentAction.archived : DocumentAction.unarchived);
    notifyListeners();
    await rescheduleExpiryAlerts(ownerId);
    return next;
  }

  // Renewal tasks ---------------------------------------------------------------

  RenewalTask _renewal(Map<String, Object?> r) => RenewalTask.fromParts(
    id: r['id']! as String,
    ownerId: r['owner_id']! as String,
    documentId: r['document_id']! as String,
    createdAt: _at(r['created_at']),
    updatedAt: _at(r['updated_at']),
    secret: _open(r['secret']),
  );

  Future<List<RenewalTask>> renewalTasks(String ownerId) async {
    _c;
    final rows = await _db.query(
      'profile_renewal_tasks',
      where: 'owner_id = ?',
      whereArgs: [ownerId],
      orderBy: 'created_at',
    );
    return [for (final r in rows) _renewal(r)];
  }

  /// The renewal task of a document, or null when none was started.
  Future<RenewalTask?> renewalTask(String ownerId, String documentId) async {
    _c;
    final rows = await _db.query(
      'profile_renewal_tasks',
      where: 'owner_id = ? AND document_id = ?',
      whereArgs: [ownerId, documentId],
      orderBy: 'created_at',
      limit: 1,
    );
    return rows.isEmpty ? null : _renewal(rows.single);
  }

  /// The document's renewal task, created if there is none yet (one per
  /// document: starting twice gives the same task back).
  Future<RenewalTask> startRenewal(String ownerId, String documentId) async {
    final existing = await renewalTask(ownerId, documentId);
    if (existing != null) return existing;
    final now = _clock();
    return saveRenewalTask(
      RenewalTask(id: newId('rnw'), ownerId: ownerId, documentId: documentId, createdAt: now, updatedAt: now),
    );
  }

  /// Adds or updates a renewal task. The document's renewal status follows
  /// it (planned, in progress, renewed) and the reminders are planned again.
  Future<RenewalTask> saveRenewalTask(RenewalTask task) async {
    _c;
    final doc = await document(task.ownerId, task.documentId);
    if (doc == null) throw const ProfileRecordException('Document not found.');
    if (task.notes.length > 1000) throw const ProfileRecordException('Keep the notes under 1000 characters.');
    final today = _clock();
    for (final day in [task.submittedOn, task.receivedOn]) {
      if (day != null && DateTime(day.year, day.month, day.day).isAfter(today)) {
        throw const ProfileRecordException('That date can’t be in the future.');
      }
    }
    final appointment = task.appointmentOn;
    if (appointment != null && (appointment.year < 2000 || appointment.year > today.year + 10)) {
      throw const ProfileRecordException('Check the appointment date.');
    }
    final rows = await _db.query('profile_renewal_tasks', where: 'id = ?', whereArgs: [task.id], limit: 1);
    if (rows.isNotEmpty && rows.single['owner_id'] != task.ownerId) {
      throw const ProfileRecordException('This renewal belongs to another account.');
    }
    final other = await _db.query(
      'profile_renewal_tasks',
      columns: ['id'],
      where: 'owner_id = ? AND document_id = ? AND id != ?',
      whereArgs: [task.ownerId, task.documentId, task.id],
      limit: 1,
    );
    if (other.isNotEmpty) throw const ProfileRecordException('This document already has a renewal task.');
    final clean = RenewalTask(
      id: task.id,
      ownerId: task.ownerId,
      documentId: task.documentId,
      createdAt: rows.isEmpty ? today : _at(rows.single['created_at']),
      updatedAt: today,
      appointmentOn: appointment == null ? null : DateTime(appointment.year, appointment.month, appointment.day),
      appointmentMinutes: appointment == null ? null : task.appointmentMinutes,
      submittedOn: task.submittedOn,
      receivedOn: task.receivedOn,
      notes: task.notes.trim(),
      replacementId: task.replacementId,
    );
    final values = {
      'id': clean.id,
      'owner_id': clean.ownerId,
      'document_id': clean.documentId,
      'secret': _seal(clean.secretJson()),
      'created_at': clean.createdAt.millisecondsSinceEpoch,
      'updated_at': clean.updatedAt.millisecondsSinceEpoch,
    };
    if (rows.isEmpty) {
      await _db.insert('profile_renewal_tasks', values);
    } else {
      await _db.update(
        'profile_renewal_tasks',
        values,
        where: 'id = ? AND owner_id = ?',
        whereArgs: [clean.id, clean.ownerId],
      );
    }
    if (doc.renewal != clean.status) {
      await _patchDocument(task.ownerId, task.documentId, (d) => d.copyWith(renewal: clean.status));
    }
    notifyListeners();
    await rescheduleExpiryAlerts(task.ownerId);
    return clean;
  }

  /// Removes a document's renewal task (the document itself is untouched,
  /// apart from its renewal status going back to "no renewal needed").
  Future<void> deleteRenewalTask(String ownerId, String documentId) async {
    final removed = await _db.delete(
      'profile_renewal_tasks',
      where: 'owner_id = ? AND document_id = ?',
      whereArgs: [ownerId, documentId],
    );
    if (removed == 0) return;
    await _patchDocument(ownerId, documentId, (d) => d.copyWith(renewal: RenewalStatus.notNeeded));
    notifyListeners();
    await rescheduleExpiryAlerts(ownerId);
  }

  /// How long before expiry the "Book your appointment" nudge rings.
  static const bookingNudgeDays = 90;

  static String renewalReminderGroup(String ownerId) => 'profile.renewals.$ownerId';

  /// Renewal reminders still in the future, at 09:00: the day before and the
  /// morning of the appointment, and a nudge [bookingNudgeDays] days before
  /// expiry while no appointment is set. Nothing for a finished task or an
  /// archived document. Ids are fixed per document, so planning again never
  /// repeats one. Never includes document numbers.
  static List<DatedReminder> renewalReminders(
    List<(RenewalTask, TravelDocument)> tasks,
    Map<String, String> names,
    DateTime now,
  ) {
    final out = <DatedReminder>[];
    for (final (task, d) in tasks) {
      if (task.finished || d.archived) continue;
      final who = names['${d.holder.name}:${d.holderId}'] ?? 'Someone on your account';
      final appointment = task.appointmentOn;
      if (appointment != null) {
        final time = task.appointmentTime == null ? '' : ' at ${task.appointmentTime}';
        for (final (days, id, title) in const [
          (1, 'appt-1d', 'Renewal appointment tomorrow'),
          (0, 'appt-0d', 'Renewal appointment today'),
        ]) {
          final at = daysBefore(appointment, days);
          if (!at.isAfter(now)) continue;
          out.add(
            DatedReminder(
              id: '${d.id}@$id',
              title: title,
              body: '$who · ${d.type.label} · ${_ymd(appointment)}$time.',
              at: at,
            ),
          );
        }
      } else if (task.submittedOn == null) {
        final e = d.expiresOn;
        if (e == null) continue;
        final at = daysBefore(e, bookingNudgeDays);
        if (!at.isAfter(now)) continue;
        out.add(
          DatedReminder(
            id: '${d.id}@book',
            title: 'Book your appointment',
            body: '$who · ${d.type.label} expires ${_ymd(e)}. No renewal appointment is set yet.',
            at: at,
          ),
        );
      }
    }
    return out;
  }

  // Pages (attachments) ---------------------------------------------------------

  Future<List<DocumentPage>> pages(String ownerId, String documentId) async {
    final rows = await _db.query(
      'profile_document_pages',
      where: 'owner_id = ? AND document_id = ?',
      whereArgs: [ownerId, documentId],
      orderBy: 'position, added_at',
    );
    return [
      for (final r in rows)
        DocumentPage(
          id: r['id']! as String,
          documentId: documentId,
          position: r['position']! as int,
          addedAt: _at(r['added_at']),
          mime: r['mime'] as String? ?? 'image/jpeg',
        ),
    ];
  }

  static const maxPages = 12;
  static const maxPageBytes = 8 * 1024 * 1024;

  /// The file type from its first bytes (never from a file name): JPEG, PNG
  /// or PDF. Anything else is refused.
  static String? mimeOf(Uint8List bytes) {
    bool starts(List<int> sig) =>
        bytes.length >= sig.length && List.generate(sig.length, (i) => bytes[i] == sig[i]).every((b) => b);
    if (starts([0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (starts([0x89, 0x50, 0x4E, 0x47])) return 'image/png';
    if (starts([0x25, 0x50, 0x44, 0x46])) return 'application/pdf'; // %PDF
    return null;
  }

  Future<DocumentPage> addPage(String ownerId, String documentId, Uint8List bytes) async {
    _c;
    if (await document(ownerId, documentId) == null) throw const ProfileRecordException('Document not found.');
    if (bytes.isEmpty || bytes.length > maxPageBytes) {
      throw const ProfileRecordException('That file is empty or too large (8 MB at most).');
    }
    final mime = mimeOf(bytes);
    if (mime == null) throw const ProfileRecordException('Use a photo (JPEG or PNG) or a PDF.');
    final existing = await pages(ownerId, documentId);
    if (existing.length >= maxPages) throw const ProfileRecordException('A document can have up to $maxPages pages.');
    final file = await _writeFile(ownerId, bytes);
    final page = DocumentPage(
      id: newId('page'),
      documentId: documentId,
      position: existing.isEmpty ? 0 : existing.last.position + 1,
      addedAt: _clock(),
      mime: mime,
    );
    await _db.insert('profile_document_pages', {
      'id': page.id,
      'document_id': documentId,
      'owner_id': ownerId,
      'file': file,
      'position': page.position,
      'added_at': page.addedAt.millisecondsSinceEpoch,
      'mime': mime,
    });
    await _log(documentId, ownerId, ownerId, DocumentAction.pageAdded);
    notifyListeners();
    return page;
  }

  Future<void> removePage(String ownerId, String pageId) async {
    final rows = await _db.query(
      'profile_document_pages',
      where: 'id = ? AND owner_id = ?',
      whereArgs: [pageId, ownerId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await _deleteFile(ownerId, rows.single['file']! as String);
    await _db.delete('profile_document_pages', where: 'id = ? AND owner_id = ?', whereArgs: [pageId, ownerId]);
    await _log(rows.single['document_id']! as String, ownerId, ownerId, DocumentAction.pageRemoved);
    notifyListeners();
  }

  /// Decrypts a page into memory for [viewerId]: the owner, or someone with an
  /// active share that includes files. Every opening is logged.
  Future<Uint8List> readPage(String viewerId, String pageId) async {
    _c;
    final rows = await _db.query('profile_document_pages', where: 'id = ?', whereArgs: [pageId], limit: 1);
    if (rows.isEmpty) throw const ProfileRecordException('Page not found.');
    final ownerId = rows.single['owner_id']! as String;
    final documentId = rows.single['document_id']! as String;
    if (viewerId != ownerId) {
      final share = await _activeShare(documentId, viewerId);
      if (share == null || !share.includeFiles) {
        throw const ProfileRecordException('You don’t have access to this page.');
      }
    }
    final bytes = await _readFile(ownerId, rows.single['file']! as String);
    await _log(
      documentId,
      ownerId,
      viewerId,
      viewerId == ownerId ? DocumentAction.pageViewed : DocumentAction.viewedByShare,
    );
    return bytes;
  }

  // Sharing -------------------------------------------------------------------

  Future<DocumentShare> shareDocument(
    String ownerId,
    String documentId, {
    required String granteeId,
    required Duration validFor,
    bool includeFiles = false,
  }) async {
    if (granteeId == ownerId) throw const ProfileRecordException('Choose another account to share with.');
    if (granteeId.trim().isEmpty || granteeId == 'offline') {
      throw const ProfileRecordException('Documents can be shared only with accounts on this phone.');
    }
    if (validFor <= Duration.zero || validFor > const Duration(days: 30)) {
      throw const ProfileRecordException('Sharing lasts from a few minutes up to 30 days.');
    }
    if (await document(ownerId, documentId) == null) throw const ProfileRecordException('Document not found.');
    final now = _clock();
    final share = DocumentShare(
      id: newId('share'),
      documentId: documentId,
      ownerId: ownerId,
      granteeId: granteeId,
      includeFiles: includeFiles,
      createdAt: now,
      expiresAt: now.add(validFor),
    );
    await _db.insert('profile_document_shares', {
      'id': share.id,
      'document_id': documentId,
      'owner_id': ownerId,
      'grantee_id': granteeId,
      'include_files': includeFiles ? 1 : 0,
      'created_at': now.millisecondsSinceEpoch,
      'expires_at': share.expiresAt.millisecondsSinceEpoch,
    });
    await _log(documentId, ownerId, ownerId, DocumentAction.shared);
    notifyListeners();
    return share;
  }

  Future<void> revokeShare(String ownerId, String shareId) async {
    final rows = await _db.query(
      'profile_document_shares',
      where: 'id = ? AND owner_id = ?',
      whereArgs: [shareId, ownerId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    await _db.update(
      'profile_document_shares',
      {'revoked_at': _clock().millisecondsSinceEpoch},
      where: 'id = ? AND owner_id = ? AND revoked_at IS NULL',
      whereArgs: [shareId, ownerId],
    );
    await _log(rows.single['document_id']! as String, ownerId, ownerId, DocumentAction.shareRevoked);
    notifyListeners();
  }

  DocumentShare _share(Map<String, Object?> r) => DocumentShare(
    id: r['id']! as String,
    documentId: r['document_id']! as String,
    ownerId: r['owner_id']! as String,
    granteeId: r['grantee_id']! as String,
    includeFiles: r['include_files'] == 1,
    createdAt: _at(r['created_at']),
    expiresAt: _at(r['expires_at']),
    revokedAt: r['revoked_at'] == null ? null : _at(r['revoked_at']),
  );

  Future<List<DocumentShare>> shares(String ownerId, String documentId) async {
    final rows = await _db.query(
      'profile_document_shares',
      where: 'owner_id = ? AND document_id = ?',
      whereArgs: [ownerId, documentId],
      orderBy: 'created_at DESC',
    );
    return rows.map(_share).toList(growable: false);
  }

  Future<DocumentShare?> _activeShare(String documentId, String granteeId) async {
    final rows = await _db.query(
      'profile_document_shares',
      where: 'document_id = ? AND grantee_id = ? AND revoked_at IS NULL AND expires_at > ?',
      whereArgs: [documentId, granteeId, _clock().millisecondsSinceEpoch],
      orderBy: 'expires_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : _share(rows.single);
  }

  /// Documents others shared with [granteeId] that are still active. Opening
  /// the list counts as a view for each document's owner.
  Future<List<(DocumentShare, TravelDocument)>> sharedWith(String granteeId) async {
    _c;
    final rows = await _db.query(
      'profile_document_shares',
      where: 'grantee_id = ? AND revoked_at IS NULL AND expires_at > ?',
      whereArgs: [granteeId, _clock().millisecondsSinceEpoch],
      orderBy: 'expires_at',
    );
    final result = <(DocumentShare, TravelDocument)>[];
    for (final r in rows) {
      final share = _share(r);
      final doc = await document(share.ownerId, share.documentId);
      if (doc == null) continue;
      await _log(doc.id, share.ownerId, granteeId, DocumentAction.viewedByShare);
      result.add((share, doc));
    }
    return result;
  }

  Future<List<DocumentPage>> sharedPages(String granteeId, String documentId) async {
    final share = await _activeShare(documentId, granteeId);
    if (share == null || !share.includeFiles) return const [];
    return pages(share.ownerId, documentId);
  }

  // Access history ------------------------------------------------------------

  Future<void> _log(String documentId, String ownerId, String actorId, DocumentAction action) =>
      _db.insert('profile_document_access', {
        'document_id': documentId,
        'owner_id': ownerId,
        'actor_id': actorId,
        'action': action.name,
        'at': _clock().millisecondsSinceEpoch,
      });

  Future<List<DocumentAccess>> accessHistory(String ownerId, String documentId, {int limit = 50}) async {
    final rows = await _db.query(
      'profile_document_access',
      where: 'owner_id = ? AND document_id = ?',
      whereArgs: [ownerId, documentId],
      orderBy: 'at DESC, id DESC',
      limit: limit,
    );
    return [
      for (final r in rows)
        if (DocumentAction.parse(r['action']) case final action?)
          DocumentAccess(documentId: documentId, actorId: r['actor_id']! as String, action: action, at: _at(r['at'])),
    ];
  }

  // Companion photos ----------------------------------------------------------

  Future<String> keepPhoto(String ownerId, Uint8List bytes) async {
    _c;
    if (bytes.isEmpty || bytes.length > maxPageBytes) {
      throw const ProfileRecordException('That image is empty or too large.');
    }
    return _writeFile(ownerId, bytes);
  }

  Future<Uint8List> readPhoto(String ownerId, String file) => _readFile(ownerId, file);

  /// Removes a photo kept with [keepPhoto] that was never saved on a record.
  Future<void> discardPhoto(String ownerId, String file) => _deleteFile(ownerId, file);

  // Trip assignments ----------------------------------------------------------

  Future<List<OwnedTrip>> ownedTrips(String ownerId) async {
    final access = tripAccess;
    if (access == null) return const [];
    return access.tripsOwnedBy(ownerId);
  }

  Future<List<TripAssignment>> assignments(String ownerId, {String? tripId, String? companionId}) async {
    final where = ['owner_id = ?', if (tripId != null) 'trip_id = ?', if (companionId != null) 'companion_id = ?'];
    final rows = await _db.query(
      'profile_trip_assignments',
      where: where.join(' AND '),
      whereArgs: [ownerId, ?tripId, ?companionId],
      orderBy: 'created_at',
    );
    return [
      for (final r in rows)
        TripAssignment(
          id: r['id']! as String,
          ownerId: ownerId,
          tripId: r['trip_id']! as String,
          companionId: r['companion_id'] as String?,
          travelerId: r['traveler_id'] as String?,
          role: AssignmentRole.parse(r['role']),
          startsOn: r['starts_on'] == null ? null : _at(r['starts_on']),
          endsOn: r['ends_on'] == null ? null : _at(r['ends_on']),
          createdAt: _at(r['created_at']),
        ),
    ];
  }

  /// Adds or updates an assignment. The trip must be one [tripAccess] says
  /// belongs to this account; the person must be this account's.
  Future<TripAssignment> saveAssignment(TripAssignment a) async {
    final access = tripAccess;
    if (access == null) {
      throw const ProfileRecordException(
        'Trip assignment needs trips that belong to your account; Bookings can’t provide that yet.',
      );
    }
    if ((a.companionId == null) == (a.travelerId == null)) {
      throw const ProfileRecordException('Assign either one companion or one traveler.');
    }
    final trip = (await access.tripsOwnedBy(a.ownerId)).where((t) => t.id == a.tripId).firstOrNull;
    if (trip == null) throw const ProfileRecordException('That trip doesn’t belong to your account.');
    if (a.companionId != null && await companion(a.ownerId, a.companionId!) == null) {
      throw const ProfileRecordException('Choose one of your companions.');
    }
    if (a.travelerId != null && await traveler(a.ownerId, a.travelerId!) == null) {
      throw const ProfileRecordException('Choose one of your travelers.');
    }
    final start = a.startsOn ?? trip.startDate;
    final end = a.endsOn ?? trip.endDate;
    final tripStart = DateTime(trip.startDate.year, trip.startDate.month, trip.startDate.day);
    final tripEnd = DateTime(trip.endDate.year, trip.endDate.month, trip.endDate.day, 23, 59);
    if (end.isBefore(start)) throw const ProfileRecordException('The assignment must end after it starts.');
    if (start.isBefore(tripStart) || end.isAfter(tripEnd)) {
      throw const ProfileRecordException('Assignment dates must fall within the trip.');
    }
    final same = await _db.query(
      'profile_trip_assignments',
      columns: ['id'],
      where: a.companionId != null
          ? 'owner_id = ? AND trip_id = ? AND companion_id = ? AND id != ?'
          : 'owner_id = ? AND trip_id = ? AND traveler_id = ? AND id != ?',
      whereArgs: [a.ownerId, a.tripId, a.companionId ?? a.travelerId, a.id],
      limit: 1,
    );
    if (same.isNotEmpty) throw const ProfileRecordException('This person is already on that trip.');
    if (a.role == AssignmentRole.organizer || a.role == AssignmentRole.primaryTraveler) {
      final taken = await _db.query(
        'profile_trip_assignments',
        columns: ['id'],
        where: 'owner_id = ? AND trip_id = ? AND role = ? AND id != ?',
        whereArgs: [a.ownerId, a.tripId, a.role.name, a.id],
        limit: 1,
      );
      if (taken.isNotEmpty) throw ProfileRecordException('This trip already has a ${a.role.label.toLowerCase()}.');
    }
    final existing = await _db.query(
      'profile_trip_assignments',
      columns: ['owner_id'],
      where: 'id = ?',
      whereArgs: [a.id],
      limit: 1,
    );
    if (existing.isNotEmpty && existing.single['owner_id'] != a.ownerId) {
      throw const ProfileRecordException('This assignment belongs to another account.');
    }
    final values = {
      'id': a.id,
      'owner_id': a.ownerId,
      'trip_id': a.tripId,
      'companion_id': a.companionId,
      'traveler_id': a.travelerId,
      'role': a.role.name,
      'starts_on': a.startsOn?.millisecondsSinceEpoch,
      'ends_on': a.endsOn?.millisecondsSinceEpoch,
      'created_at': a.createdAt.millisecondsSinceEpoch,
    };
    if (existing.isEmpty) {
      await _db.insert('profile_trip_assignments', values);
    } else {
      await _db.update(
        'profile_trip_assignments',
        values,
        where: 'id = ? AND owner_id = ?',
        whereArgs: [a.id, a.ownerId],
      );
    }
    notifyListeners();
    return a;
  }

  Future<void> removeAssignment(String ownerId, String id) async {
    await _db.delete('profile_trip_assignments', where: 'id = ? AND owner_id = ?', whereArgs: [id, ownerId]);
    notifyListeners();
  }

  /// Puts every traveler and companion of the account who isn't on the trip
  /// yet onto it, in one transaction (all of them or none). The account's
  /// primary traveler becomes the trip's primary traveler when it has none;
  /// everyone else is a travel companion. Nobody is added twice, and the
  /// trip's organizer and primary traveler are left as they are.
  Future<BulkAssignment> addEveryoneToTrip(String ownerId, String tripId) async {
    await _requireTrip(ownerId, tripId);
    final now = _clock();
    final added = <TripAssignment>[];
    var already = 0;
    await _db.transaction((tx) async {
      final existing = await tx.query(
        'profile_trip_assignments',
        columns: ['traveler_id', 'companion_id', 'role'],
        where: 'owner_id = ? AND trip_id = ?',
        whereArgs: [ownerId, tripId],
      );
      final onTrip = {
        for (final r in existing) ...[
          if (r['traveler_id'] case final String id) 'traveler:$id',
          if (r['companion_id'] case final String id) 'companion:$id',
        ],
      };
      var hasPrimary = existing.any((r) => r['role'] == AssignmentRole.primaryTraveler.name);
      final travelers = await tx.query(
        'profile_travelers',
        columns: ['id', 'is_primary'],
        where: 'owner_id = ?',
        whereArgs: [ownerId],
        orderBy: 'is_primary DESC, created_at, id',
      );
      final companions = await tx.query(
        'profile_companions',
        columns: ['id'],
        where: 'owner_id = ?',
        whereArgs: [ownerId],
        orderBy: 'created_at, id',
      );
      Future<void> add({String? travelerId, String? companionId, required AssignmentRole role}) async {
        final a = TripAssignment(
          id: newId('asg'),
          ownerId: ownerId,
          tripId: tripId,
          travelerId: travelerId,
          companionId: companionId,
          role: role,
          createdAt: now,
        );
        await tx.insert('profile_trip_assignments', {
          'id': a.id,
          'owner_id': ownerId,
          'trip_id': tripId,
          'companion_id': companionId,
          'traveler_id': travelerId,
          'role': role.name,
          'starts_on': null,
          'ends_on': null,
          'created_at': now.millisecondsSinceEpoch,
        });
        added.add(a);
      }

      for (final t in travelers) {
        final id = t['id']! as String;
        if (onTrip.contains('traveler:$id')) {
          already++;
          continue;
        }
        final primary = t['is_primary'] == 1 && !hasPrimary;
        if (primary) hasPrimary = true;
        await add(travelerId: id, role: primary ? AssignmentRole.primaryTraveler : AssignmentRole.companion);
      }
      for (final c in companions) {
        final id = c['id']! as String;
        if (onTrip.contains('companion:$id')) {
          already++;
          continue;
        }
        await add(companionId: id, role: AssignmentRole.companion);
      }
    });
    if (added.isNotEmpty) notifyListeners();
    return BulkAssignment(added: List.unmodifiable(added), alreadyOnTrip: already);
  }

  /// Removes several assignments in one transaction (the undo of
  /// [addEveryoneToTrip]). Only this account's own assignments are touched.
  Future<void> removeAssignments(String ownerId, Iterable<String> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return;
    await _db.transaction((tx) async {
      for (final id in list) {
        await tx.delete('profile_trip_assignments', where: 'id = ? AND owner_id = ?', whereArgs: [id, ownerId]);
      }
    });
    notifyListeners();
  }

  /// The trip if it belongs to [ownerId] (through [tripAccess]), else null.
  Future<OwnedTrip?> ownedTrip(String ownerId, String tripId) async =>
      (await ownedTrips(ownerId)).where((t) => t.id == tripId).firstOrNull;

  Future<OwnedTrip> _requireTrip(String ownerId, String tripId) async {
    if (tripAccess == null) throw const ProfileRecordException('Trips that belong to your account aren’t available.');
    final trip = await ownedTrip(ownerId, tripId);
    if (trip == null) throw const ProfileRecordException('That trip doesn’t belong to your account.');
    return trip;
  }

  Future<void> _requirePerson(String ownerId, String? kind, String? id) async {
    if (kind == null || id == null) return;
    final ok = switch (DocumentHolder.parse(kind)) {
      DocumentHolder.traveler => await traveler(ownerId, id) != null,
      DocumentHolder.companion => await companion(ownerId, id) != null,
    };
    if (!ok) throw const ProfileRecordException('Choose one of your travelers or companions.');
  }

  /// Everyone on a trip (travelers and companions) with their role.
  Future<List<TripParticipant>> participants(String ownerId, String tripId) async {
    final result = <TripParticipant>[];
    for (final a in await assignments(ownerId, tripId: tripId)) {
      if (a.travelerId != null) {
        final t = await traveler(ownerId, a.travelerId!);
        if (t != null) {
          result.add(TripParticipant(assignment: a, name: t.fullName, holder: DocumentHolder.traveler, personId: t.id));
        }
      } else if (a.companionId != null) {
        final c = await companion(ownerId, a.companionId!);
        if (c != null) {
          result.add(
            TripParticipant(assignment: a, name: c.fullName, holder: DocumentHolder.companion, personId: c.id),
          );
        }
      }
    }
    return result;
  }

  /// Every owned trip with who went (or goes), newest first. Real trips only.
  Future<List<(OwnedTrip, List<TripParticipant>)>> travelHistory(String ownerId, {String? personId}) async {
    final history = <(OwnedTrip, List<TripParticipant>)>[];
    for (final trip in await ownedTrips(ownerId)) {
      final people = await participants(ownerId, trip.id);
      if (personId != null && !people.any((p) => p.personId == personId)) continue;
      history.add((trip, people));
    }
    return history;
  }

  // Trip checklists ------------------------------------------------------------

  Future<List<ChecklistItem>> checklist(String ownerId, String tripId) async {
    final rows = await _db.query(
      'profile_trip_checklist',
      where: 'owner_id = ? AND trip_id = ?',
      whereArgs: [ownerId, tripId],
      orderBy: 'done, due_on IS NULL, due_on, created_at',
    );
    return [for (final r in rows) _checklistItem(r)];
  }

  ChecklistItem _checklistItem(Map<String, Object?> r) => ChecklistItem(
    id: r['id']! as String,
    ownerId: r['owner_id']! as String,
    tripId: r['trip_id']! as String,
    personKind: r['person_kind'] == null ? null : DocumentHolder.parse(r['person_kind']),
    personId: r['person_id'] as String?,
    title: r['title']! as String,
    notes: r['notes'] as String? ?? '',
    done: r['done'] == 1,
    dueOn: r['due_on'] == null ? null : _at(r['due_on']),
    requirementId: r['requirement_id'] as String?,
    createdAt: _at(r['created_at']),
  );

  Future<ChecklistItem> saveChecklistItem(ChecklistItem item) async {
    final title = _clean(item.title, 120);
    if (title.isEmpty) throw const ProfileRecordException('Give the checklist item a title.');
    await _requireTrip(item.ownerId, item.tripId);
    await _requirePerson(item.ownerId, item.personKind?.name, item.personId);
    final existing = await _db.query(
      'profile_trip_checklist',
      columns: ['owner_id', 'created_at'],
      where: 'id = ?',
      whereArgs: [item.id],
      limit: 1,
    );
    if (existing.isNotEmpty && existing.single['owner_id'] != item.ownerId) {
      throw const ProfileRecordException('This checklist item belongs to another account.');
    }
    final now = _clock();
    final values = {
      'id': item.id,
      'owner_id': item.ownerId,
      'trip_id': item.tripId,
      'person_kind': item.personKind?.name,
      'person_id': item.personId,
      'title': title,
      'notes': _clean(item.notes, 1000),
      'done': item.done ? 1 : 0,
      'due_on': item.dueOn?.millisecondsSinceEpoch,
      'requirement_id': item.requirementId,
      'created_at': existing.isEmpty ? now.millisecondsSinceEpoch : existing.single['created_at'],
      'updated_at': now.millisecondsSinceEpoch,
    };
    await _db.insert('profile_trip_checklist', values, conflictAlgorithm: ConflictAlgorithm.replace);
    notifyListeners();
    return _checklistItem(values);
  }

  Future<void> setChecklistDone(String ownerId, String id, {required bool done}) async {
    await _db.update(
      'profile_trip_checklist',
      {'done': done ? 1 : 0, 'updated_at': _clock().millisecondsSinceEpoch},
      where: 'id = ? AND owner_id = ?',
      whereArgs: [id, ownerId],
    );
    notifyListeners();
  }

  Future<void> deleteChecklistItem(String ownerId, String id) async {
    await _db.delete('profile_trip_checklist', where: 'id = ? AND owner_id = ?', whereArgs: [id, ownerId]);
    notifyListeners();
  }

  /// Common preparation steps the person can add with one tap. Generic
  /// reminders only: nothing about any country's rules is implied.
  static const suggestedChecklist = [
    'Check passports are valid for the whole trip',
    'Check whether a visa is needed',
    'Travel insurance',
    'Flight or transport tickets',
    'Accommodation confirmation',
    'Medicines for the trip',
  ];

  /// Adds the suggestions that aren't on the trip's checklist yet.
  Future<int> addSuggestedChecklist(String ownerId, String tripId) async {
    final have = {for (final i in await checklist(ownerId, tripId)) i.title.toLowerCase()};
    var added = 0;
    for (final title in suggestedChecklist) {
      if (have.contains(title.toLowerCase())) continue;
      await saveChecklistItem(
        ChecklistItem(id: newId('chk'), ownerId: ownerId, tripId: tripId, title: title, createdAt: _clock()),
      );
      added++;
    }
    return added;
  }

  // Destination requirements -----------------------------------------------------

  Future<List<DestinationRequirement>> requirements(String ownerId, {String? countryIso, String? tripId}) async {
    final where = [
      'owner_id = ?',
      if (countryIso != null) 'country_iso = ?',
      if (tripId != null) '(trip_id = ? OR trip_id IS NULL)',
    ];
    final rows = await _db.query(
      'profile_destination_requirements',
      where: where.join(' AND '),
      whereArgs: [ownerId, ?countryIso, ?tripId],
      orderBy: 'country_iso, created_at',
    );
    return [for (final r in rows) _requirement(r)];
  }

  DestinationRequirement _requirement(Map<String, Object?> r) => DestinationRequirement(
    id: r['id']! as String,
    ownerId: r['owner_id']! as String,
    countryIso: r['country_iso']! as String,
    title: r['title']! as String,
    notes: r['notes'] as String? ?? '',
    tripId: r['trip_id'] as String?,
    personKind: r['person_kind'] == null ? null : DocumentHolder.parse(r['person_kind']),
    personId: r['person_id'] as String?,
    createdAt: _at(r['created_at']),
  );

  Future<DestinationRequirement> saveRequirement(DestinationRequirement req) async {
    final title = _clean(req.title, 120);
    if (title.isEmpty) throw const ProfileRecordException('Describe the requirement.');
    if (Countries.byIso(req.countryIso) == null) throw const ProfileRecordException('Choose the destination country.');
    if (req.tripId != null) await _requireTrip(req.ownerId, req.tripId!);
    await _requirePerson(req.ownerId, req.personKind?.name, req.personId);
    final existing = await _db.query(
      'profile_destination_requirements',
      columns: ['owner_id', 'created_at'],
      where: 'id = ?',
      whereArgs: [req.id],
      limit: 1,
    );
    if (existing.isNotEmpty && existing.single['owner_id'] != req.ownerId) {
      throw const ProfileRecordException('This requirement belongs to another account.');
    }
    final now = _clock();
    final values = {
      'id': req.id,
      'owner_id': req.ownerId,
      'country_iso': req.countryIso.toUpperCase(),
      'title': title,
      'notes': _clean(req.notes, 2000),
      'trip_id': req.tripId,
      'person_kind': req.personKind?.name,
      'person_id': req.personId,
      'created_at': existing.isEmpty ? now.millisecondsSinceEpoch : existing.single['created_at'],
      'updated_at': now.millisecondsSinceEpoch,
    };
    await _db.insert('profile_destination_requirements', values, conflictAlgorithm: ConflictAlgorithm.replace);
    notifyListeners();
    return _requirement(values);
  }

  Future<void> deleteRequirement(String ownerId, String id) async {
    await _db.transaction((tx) async {
      await tx.update(
        'profile_trip_checklist',
        {'requirement_id': null},
        where: 'owner_id = ? AND requirement_id = ?',
        whereArgs: [ownerId, id],
      );
      await tx.delete('profile_destination_requirements', where: 'id = ? AND owner_id = ?', whereArgs: [id, ownerId]);
    });
    notifyListeners();
  }

  /// Puts a requirement on a trip's checklist (once).
  Future<ChecklistItem> requirementToChecklist(String ownerId, String requirementId, String tripId) async {
    final rows = await _db.query(
      'profile_destination_requirements',
      where: 'id = ? AND owner_id = ?',
      whereArgs: [requirementId, ownerId],
      limit: 1,
    );
    if (rows.isEmpty) throw const ProfileRecordException('Requirement not found.');
    final req = _requirement(rows.single);
    final already = (await checklist(ownerId, tripId)).where((i) => i.requirementId == requirementId).firstOrNull;
    if (already != null) return already;
    return saveChecklistItem(
      ChecklistItem(
        id: newId('chk'),
        ownerId: ownerId,
        tripId: tripId,
        title: req.title,
        notes: req.notes,
        personKind: req.personKind,
        personId: req.personId,
        requirementId: req.id,
        createdAt: _clock(),
      ),
    );
  }

  /// Requirements for a trip's destination not yet ticked off on its checklist.
  Future<List<DestinationRequirement>> outstandingRequirements(
    String ownerId,
    String tripId,
    String? countryIso,
  ) async {
    if (countryIso == null) return const [];
    final reqs = await requirements(ownerId, countryIso: countryIso, tripId: tripId);
    final done = {
      for (final i in await checklist(ownerId, tripId))
        if (i.done && i.requirementId != null) i.requirementId,
    };
    return [
      for (final r in reqs)
        if (!done.contains(r.id)) r,
    ];
  }

  // Expiry alerts -----------------------------------------------------------------

  /// After an outside import (a restored backup): refresh screens and alerts.
  Future<void> changed(String ownerId) async {
    notifyListeners();
    await rescheduleExpiryAlerts(ownerId);
  }

  bool _askedPermission = false;

  /// How long before expiry the alerts ring.
  static const alertMonths = [6, 3, 1];

  /// [months] calendar months before [d], at 09:00, clamped to the month's last day.
  static DateTime monthsBefore(DateTime d, int months) {
    final firstOfTarget = DateTime(d.year, d.month - months, 1);
    final lastDay = DateTime(firstOfTarget.year, firstOfTarget.month + 1, 0).day;
    return DateTime(firstOfTarget.year, firstOfTarget.month, d.day > lastDay ? lastDay : d.day, 9);
  }

  /// The last alerts, in days before expiry (0: the day it expires), so a
  /// document added or found within a month still gets alerted.
  static const alertDays = [14, 7, 0];

  /// The alerts for these documents still in the future. [names] maps
  /// "holder:id" to the person's name. Never includes document numbers.
  /// Every alert has a fixed date, so planning again never repeats one.
  /// A document that is archived or marked renewed has none: its expiry is
  /// already dealt with.
  static List<DatedReminder> expiryReminders(List<TravelDocument> docs, Map<String, String> names, DateTime now) => [
    for (final d in docs.where((d) => d.watched))
      if (d.expiresOn case final e?) ...[
        for (final m in alertMonths)
          if (monthsBefore(e, m).isAfter(now))
            DatedReminder(
              id: '${d.id}@${m}m',
              title: '${d.type.label} expires in $m ${m == 1 ? 'month' : 'months'}',
              body: _expiryBody(d, names, e),
              at: monthsBefore(e, m),
            ),
        for (final days in alertDays)
          if (daysBefore(e, days).isAfter(now))
            DatedReminder(
              id: '${d.id}@${days}d',
              title: switch (days) {
                0 => '${d.type.label} expires today',
                7 => '${d.type.label} expires in 1 week',
                14 => '${d.type.label} expires in 2 weeks',
                _ => '${d.type.label} expires in $days days',
              },
              body: _expiryBody(d, names, e),
              at: daysBefore(e, days),
            ),
      ],
  ];

  /// [days] days before [d], at 09:00.
  static DateTime daysBefore(DateTime d, int days) => DateTime(d.year, d.month, d.day - days, 9);

  static String _expiryBody(TravelDocument d, Map<String, String> names, DateTime e) =>
      '${names['${d.holder.name}:${d.holderId}'] ?? 'Someone on your account'} · expires ${_ymd(e)}. Check whether to renew it.';

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String reminderGroup(String ownerId) => 'profile.documents.$ownerId';

  /// Replaces this account's expiry alerts with the current documents' dates.
  Future<void> rescheduleExpiryAlerts(String ownerId) async {
    final r = reminders;
    if (r == null || _cipher == null) return;
    try {
      final docs = await documents(ownerId);
      final names = {
        for (final t in await travelers(ownerId)) 'traveler:${t.id}': t.fullName,
        for (final c in await companions(ownerId)) 'companion:${c.id}': c.fullName,
      };
      final planned = expiryReminders(docs, names, _clock());
      await r.plan(reminderGroup(ownerId), planned);
      final byId = {for (final d in docs) d.id: d};
      final renewals = renewalReminders(
        [
          for (final t in await renewalTasks(ownerId))
            if (byId[t.documentId] case final d?) (t, d),
        ],
        names,
        _clock(),
      );
      await r.plan(renewalReminderGroup(ownerId), renewals);
      // Ask for notification permission once, when there is something to alert about.
      if ((planned.isNotEmpty || renewals.isNotEmpty) && !_askedPermission && !await r.allowed()) {
        _askedPermission = true;
        await r.ask();
      }
    } catch (e) {
      debugPrint('NOMAD profile: expiry alerts could not be scheduled.');
    }
  }

  /// Asks for notification permission (Android 13+) when there's something to alert about.
  Future<bool> askReminderPermission() async => await reminders?.ask() ?? false;

  /// Removes this account's expiry alerts (they name the people on it).
  Future<void> clearExpiryAlerts(String ownerId) async {
    try {
      await reminders?.plan(reminderGroup(ownerId), const []);
      await reminders?.plan(renewalReminderGroup(ownerId), const []);
    } catch (e) {
      debugPrint('NOMAD profile: expiry alerts could not be cleared.');
    }
  }

  ValueListenable<NomadSession?>? _followed;
  String? _signedIn;

  /// Keeps expiry alerts to the signed-in account: signing out clears that
  /// account's alerts (the next person on the phone doesn't see them),
  /// signing in plans the new account's.
  void followSession(ValueListenable<NomadSession?> session) {
    if (identical(_followed, session)) return;
    _followed?.removeListener(_onSession);
    _followed = session;
    session.addListener(_onSession);
    _onSession();
  }

  void _onSession() {
    final now = _followed?.value?.userId;
    if (now == _signedIn) return;
    final before = _signedIn;
    _signedIn = now;
    if (before != null) unawaited(clearExpiryAlerts(before));
    if (now != null) unawaited(rescheduleExpiryAlerts(now));
  }

  // Account deletion ----------------------------------------------------------

  /// Removes every record and file this account owns, and every share made to it.
  Future<void> eraseUserData(String ownerId) async {
    await _db.transaction((tx) async {
      for (final table in const [
        'profile_document_pages',
        'profile_document_versions',
        'profile_document_shares',
        'profile_document_access',
        'profile_renewal_tasks',
        'profile_documents',
        'profile_trip_assignments',
        'profile_trip_checklist',
        'profile_destination_requirements',
        'profile_companions',
        'profile_travelers',
      ]) {
        await tx.delete(table, where: 'owner_id = ?', whereArgs: [ownerId]);
      }
      await tx.delete('profile_document_shares', where: 'grantee_id = ?', whereArgs: [ownerId]);
    });
    try {
      final dir = Directory(_ownerDir(ownerId));
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('NOMAD profile: could not remove an account’s file folder.');
    }
    // No alerts for an erased account.
    await reminders?.plan(reminderGroup(ownerId), const []);
    await reminders?.plan(renewalReminderGroup(ownerId), const []);
    notifyListeners();
  }

  // Files ---------------------------------------------------------------------

  /// One folder per account, named by a hash so no id becomes a path segment.
  String _ownerDir(String ownerId) => p.join(_files, _c.lookup('dir|$ownerId').substring(0, 32));

  Future<String> _writeFile(String ownerId, Uint8List clear) async {
    final dir = Directory(_ownerDir(ownerId));
    if (!dir.existsSync()) await dir.create(recursive: true);
    final name = '${List.generate(24, (_) => _random.nextInt(16).toRadixString(16)).join()}.bin';
    await File(p.join(dir.path, name)).writeAsBytes(_c.sealBytes(clear), flush: true);
    return name;
  }

  static final _fileName = RegExp(r'^[0-9a-f]{24}\.bin$');

  Future<Uint8List> _readFile(String ownerId, String name) async {
    if (!_fileName.hasMatch(name)) throw const ProfileRecordException('File not found.');
    final file = File(p.join(_ownerDir(ownerId), name));
    if (!file.existsSync()) throw const ProfileRecordException('This file is no longer on the phone.');
    return _c.openBytes(await file.readAsBytes());
  }

  Future<void> _deleteFile(String ownerId, String name) async {
    if (!_fileName.hasMatch(name)) return;
    try {
      final file = File(p.join(_ownerDir(ownerId), name));
      if (file.existsSync()) await file.delete();
    } catch (_) {
      // Already gone; nothing else to clean.
    }
  }
}
