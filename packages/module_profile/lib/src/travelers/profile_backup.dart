import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'traveler_models.dart';
import 'travelers_store.dart';

class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What a backup holds (shown before restoring).
@immutable
class BackupSummary {
  const BackupSummary({
    required this.createdAt,
    required this.travelers,
    required this.companions,
    required this.documents,
    required this.pages,
    required this.checklistItems,
    required this.requirements,
    this.renewals = 0,
    this.skippedDuplicates = 0,
  });

  /// Renewal tasks (0 in backups made before they existed).
  final int renewals;
  final DateTime createdAt;
  final int travelers;
  final int companions;
  final int documents;
  final int pages;
  final int checklistItems;
  final int requirements;

  /// On restore: records already on this phone, left as they are.
  final int skippedDuplicates;
}

/// Password-protected backup of an account's travelers, companions,
/// documents (with their pages), trip links, checklists and requirements.
///
/// File format (versioned JSON envelope, portable between phones):
/// ```
/// {"format":"nomad-profile-backup","version":1,
///  "kdf":{"name":"PBKDF2-HMAC-SHA256","iterations":…,"salt":"<b64>"},
///  "cipher":"AES-256-GCM","nonce":"<b64>","data":"<b64 ciphertext+tag>"}
/// ```
/// The password is never stored. A wrong password or a damaged file fails the
/// GCM tag check and nothing is imported.
class ProfileBackup {
  ProfileBackup(this.store, this.db, {this.iterations = 150000});

  final TravelersStore store;
  final Database db;

  /// PBKDF2 rounds for new backups (restores use the count in the file).
  final int iterations;

  static const format = 'nomad-profile-backup';
  static const version = 1;
  static const minPasswordLength = 10;
  static final _aes = AesGcm.with256bits();

  static Future<SecretKey> _key(String password, List<int> salt, int iterations) =>
      Pbkdf2.hmacSha256(iterations: iterations, bits: 256).deriveKeyFromPassword(password: password, nonce: salt);

  static List<int> _random(int n) {
    final r = Random.secure();
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  /// The account's data as a plain map (decrypted with this phone's key).
  Future<Map<String, Object?>> _collect(String ownerId) async {
    final travelers = await store.travelers(ownerId);
    final companions = await store.companions(ownerId);
    final documents = await store.documents(ownerId);
    final docs = <Map<String, Object?>>[];
    for (final d in documents) {
      docs.add({
        'id': d.id,
        'holder': d.holder.name,
        'holderId': d.holderId,
        'type': d.type.name,
        'createdAt': d.createdAt.millisecondsSinceEpoch,
        'updatedAt': d.updatedAt.millisecondsSinceEpoch,
        'secret': d.secretJson(),
        'pages': [
          for (final p in await store.pages(ownerId, d.id))
            {'mime': p.mime, 'position': p.position, 'data': base64.encode(await store.readPage(ownerId, p.id))},
        ],
      });
    }
    return {
      'travelers': [
        for (final t in travelers)
          {
            'id': t.id,
            'primary': t.primary,
            'guardianId': t.guardianId,
            'createdAt': t.createdAt.millisecondsSinceEpoch,
            'updatedAt': t.updatedAt.millisecondsSinceEpoch,
            'secret': t.secretJson(),
          },
      ],
      'companions': [
        for (final c in companions)
          {
            'id': c.id,
            'createdAt': c.createdAt.millisecondsSinceEpoch,
            'updatedAt': c.updatedAt.millisecondsSinceEpoch,
            'secret': c.secretJson()..remove('photo'),
            if (c.photoFile != null) 'photo': base64.encode(await store.readPhoto(ownerId, c.photoFile!)),
          },
      ],
      'documents': docs,
      'renewals': [
        for (final t in await store.renewalTasks(ownerId))
          {
            'id': t.id,
            'documentId': t.documentId,
            'createdAt': t.createdAt.millisecondsSinceEpoch,
            'updatedAt': t.updatedAt.millisecondsSinceEpoch,
            'secret': t.secretJson(),
          },
      ],
      'assignments': [
        for (final r in await db.query('profile_trip_assignments', where: 'owner_id = ?', whereArgs: [ownerId]))
          {...r}..remove('owner_id'),
      ],
      'checklist': [
        for (final r in await db.query('profile_trip_checklist', where: 'owner_id = ?', whereArgs: [ownerId]))
          {...r}..remove('owner_id'),
      ],
      'requirements': [
        for (final r in await db.query('profile_destination_requirements', where: 'owner_id = ?', whereArgs: [ownerId]))
          {...r}..remove('owner_id'),
      ],
    };
  }

  /// An encrypted backup file for [ownerId], protected by [password].
  Future<Uint8List> export(String ownerId, String password, {DateTime? now}) async {
    if (!store.secure) throw const BackupException('Secure storage isn’t available on this device.');
    if (password.length < minPasswordLength) {
      throw const BackupException('Use a backup password of at least $minPasswordLength characters.');
    }
    final payload = {
      'format': format,
      'version': version,
      'createdAt': (now ?? DateTime.now()).millisecondsSinceEpoch,
      ...await _collect(ownerId),
    };
    final salt = _random(16);
    final nonce = _aes.newNonce();
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(payload)),
      secretKey: await _key(password, salt, iterations),
      nonce: nonce,
    );
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': format,
          'version': version,
          'kdf': {'name': 'PBKDF2-HMAC-SHA256', 'iterations': iterations, 'salt': base64.encode(salt)},
          'cipher': 'AES-256-GCM',
          'nonce': base64.encode(nonce),
          'data': base64.encode([...box.cipherText, ...box.mac.bytes]),
        }),
      ),
    );
  }

  /// Opens a backup file. Throws [BackupException] for a wrong password, a
  /// damaged file, or a file that isn't a NOMAD backup.
  static Future<Map<String, Object?>> open(Uint8List file, String password) async {
    Map<String, Object?> envelope;
    try {
      envelope = (jsonDecode(utf8.decode(file)) as Map).cast<String, Object?>();
    } catch (_) {
      throw const BackupException('This file isn’t a NOMAD backup, or it is damaged.');
    }
    if (envelope['format'] != format) throw const BackupException('This file isn’t a NOMAD backup.');
    final v = envelope['version'];
    if (v is! int || v > version) {
      throw const BackupException('This backup was made by a newer version of NOMAD. Update the app first.');
    }
    try {
      final kdf = (envelope['kdf']! as Map).cast<String, Object?>();
      if (kdf['name'] != 'PBKDF2-HMAC-SHA256' || envelope['cipher'] != 'AES-256-GCM') {
        throw const BackupException('This backup uses an encryption NOMAD doesn’t know.');
      }
      final salt = base64.decode(kdf['salt']! as String);
      final rounds = kdf['iterations']! as int;
      if (rounds < 10000 || rounds > 5000000) throw const BackupException('This backup file is damaged.');
      final nonce = base64.decode(envelope['nonce']! as String);
      final data = base64.decode(envelope['data']! as String);
      if (data.length < 16) throw const BackupException('This backup file is damaged.');
      final box = SecretBox(data.sublist(0, data.length - 16), nonce: nonce, mac: Mac(data.sublist(data.length - 16)));
      final clear = await _aes.decrypt(box, secretKey: await _key(password, salt, rounds));
      final payload = (jsonDecode(utf8.decode(clear)) as Map).cast<String, Object?>();
      if (payload['format'] != format) throw const BackupException('This backup file is damaged.');
      return payload;
    } on SecretBoxAuthenticationError {
      throw const BackupException('Wrong password, or the backup file is damaged.');
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException('This backup file is damaged.');
    }
  }

  static List<Map<String, Object?>> _list(Map<String, Object?> payload, String key) => [
    for (final e in (payload[key] as List? ?? const [])) (e as Map).cast<String, Object?>(),
  ];

  /// What's inside, without importing anything.
  static BackupSummary summarize(Map<String, Object?> payload) {
    final docs = _list(payload, 'documents');
    return BackupSummary(
      createdAt: DateTime.fromMillisecondsSinceEpoch(payload['createdAt'] as int? ?? 0),
      travelers: _list(payload, 'travelers').length,
      companions: _list(payload, 'companions').length,
      documents: docs.length,
      pages: docs.fold(0, (n, d) => n + ((d['pages'] as List?)?.length ?? 0)),
      checklistItems: _list(payload, 'checklist').length,
      requirements: _list(payload, 'requirements').length,
      renewals: _list(payload, 'renewals').length,
    );
  }

  /// Imports an opened backup into [ownerId]. Records already on this phone
  /// (same id, or a duplicate companion or document) are left alone, so
  /// restoring twice doesn't duplicate anything and nothing is overwritten.
  Future<BackupSummary> restore(String ownerId, Map<String, Object?> payload) async {
    final now = DateTime.now();
    if (!store.secure) throw const BackupException('Secure storage isn’t available on this device.');
    var skipped = 0, travelers = 0, companions = 0, documents = 0, pages = 0, checklist = 0, requirements = 0;
    var renewals = 0;
    DateTime at(Object? v) => DateTime.fromMillisecondsSinceEpoch(v as int? ?? 0);
    // Ids are unique across the phone: one already used by another account gets
    // a fresh id here, and every reference to it follows (guardian, holder, trips).
    final ids = <String, String>{};
    String mapped(String id) => ids[id] ?? id;
    Future<(String, bool)> place(String table, String id, String prefix) async {
      final rows = await db.query(table, columns: ['owner_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return (id, false);
      if (rows.single['owner_id'] == ownerId) return (id, true); // already here: a duplicate
      final fresh = TravelersStore.newId(prefix);
      ids[id] = fresh;
      return (fresh, false);
    }

    Map<String, Object?> secret(Map<String, Object?> r) => (r['secret']! as Map).cast<String, Object?>();

    // Travelers first without guardians (a guardian may come later in the list).
    final guardians = <String, String>{};
    for (final r in _list(payload, 'travelers')) {
      final original = r['id']! as String;
      final (id, duplicate) = await place('profile_travelers', original, 'trv');
      if (duplicate) {
        skipped++;
        continue;
      }
      // Restored before under another id: the same person (name and birth date).
      final incoming = Traveler.fromParts(
        id: id,
        ownerId: ownerId,
        primary: false,
        guardianId: null,
        createdAt: now,
        updatedAt: now,
        secret: secret(r),
      );
      final same = (await store.travelers(ownerId))
          .where((t) => t.fullName == incoming.fullName && t.dateOfBirth == incoming.dateOfBirth)
          .firstOrNull;
      if (same != null) {
        ids[original] = same.id;
        skipped++;
        continue;
      }
      final t = Traveler.fromParts(
        id: id,
        ownerId: ownerId,
        primary: r['primary'] == true,
        guardianId: null,
        createdAt: at(r['createdAt']),
        updatedAt: at(r['updatedAt']),
        secret: secret(r),
      );
      await store.saveTraveler(t);
      if (r['guardianId'] case final String g) guardians[id] = g;
      travelers++;
    }
    for (final MapEntry(key: id, value: original) in guardians.entries) {
      final g = mapped(original);
      final t = await store.traveler(ownerId, id);
      if (t != null && await store.traveler(ownerId, g) != null) {
        await store.saveTraveler(
          Traveler.fromParts(
            id: t.id,
            ownerId: ownerId,
            primary: t.primary,
            guardianId: g,
            createdAt: t.createdAt,
            updatedAt: t.updatedAt,
            secret: t.secretJson(),
          ),
        );
      }
    }

    for (final r in _list(payload, 'companions')) {
      final (id, duplicate) = await place('profile_companions', r['id']! as String, 'cmp');
      if (duplicate) {
        skipped++;
        continue;
      }
      String? photo;
      if (r['photo'] case final String b64) photo = await store.keepPhoto(ownerId, base64.decode(b64));
      try {
        await store.saveCompanion(
          Companion.fromParts(
            id: id,
            ownerId: ownerId,
            createdAt: at(r['createdAt']),
            updatedAt: at(r['updatedAt']),
            secret: {...secret(r), 'photo': photo},
          ),
        );
        companions++;
      } on ProfileRecordException {
        if (photo != null) await store.discardPhoto(ownerId, photo);
        // Same person already in the directory: link to them.
        final incoming = Companion.fromParts(
          id: id,
          ownerId: ownerId,
          createdAt: now,
          updatedAt: now,
          secret: secret(r),
        );
        final same = (await store.companions(ownerId))
            .where(
              (c) =>
                  c.fullName.toLowerCase() == incoming.fullName.trim().toLowerCase() &&
                  c.phone == incoming.phone.trim(),
            )
            .firstOrNull;
        if (same != null) ids[r['id']! as String] = same.id;
        skipped++;
      }
    }

    // Every document's id first: a document may point at the one it replaces,
    // wherever that one is in the list.
    final documentRows = _list(payload, 'documents');
    final placed = [for (final r in documentRows) await place('profile_documents', r['id']! as String, 'doc')];
    for (final (i, r) in documentRows.indexed) {
      final (id, duplicate) = placed[i];
      if (duplicate) {
        skipped++;
        continue;
      }
      if (secret(r)['replaces'] case final String old) (r['secret']! as Map)['replaces'] = mapped(old);
      final d = TravelDocument.fromParts(
        id: id,
        ownerId: ownerId,
        travelerId: mapped(r['holderId']! as String),
        holder: DocumentHolder.parse(r['holder']),
        type: DocumentType.parse(r['type']),
        createdAt: at(r['createdAt']),
        updatedAt: at(r['updatedAt']),
        secret: secret(r),
      );
      try {
        await store.saveDocument(d);
      } on ProfileRecordException {
        skipped++; // Duplicate number, or its person wasn't restored.
        continue;
      }
      documents++;
      final ps = [for (final p in (r['pages'] as List? ?? const [])) (p as Map).cast<String, Object?>()]
        ..sort((a, b) => (a['position'] as int? ?? 0).compareTo(b['position'] as int? ?? 0));
      for (final p in ps) {
        await store.addPage(ownerId, id, base64.decode(p['data']! as String));
        pages++;
      }
    }

    // Renewal tasks follow their document (and its replacement) to the new ids.
    // A document that already has one keeps it.
    for (final r in _list(payload, 'renewals')) {
      final documentId = mapped(r['documentId']! as String);
      if (await store.document(ownerId, documentId) == null) continue;
      final (id, duplicate) = await place('profile_renewal_tasks', r['id']! as String, 'rnw');
      if (duplicate || await store.renewalTask(ownerId, documentId) != null) {
        skipped++;
        continue;
      }
      final s = secret(r);
      try {
        await store.saveRenewalTask(
          RenewalTask.fromParts(
            id: id,
            ownerId: ownerId,
            documentId: documentId,
            createdAt: at(r['createdAt']),
            updatedAt: at(r['updatedAt']),
            secret: {...s, if (s['replacement'] case final String n) 'replacement': mapped(n)},
          ),
        );
        renewals++;
      } on ProfileRecordException {
        skipped++;
      }
    }

    Future<int> rows(String table, String key, String prefix) async {
      var n = 0;
      for (final r in _list(payload, key)) {
        final (id, duplicate) = await place(table, r['id']! as String, prefix);
        if (duplicate) {
          skipped++;
          continue;
        }
        final row = {...r, 'id': id, 'owner_id': ownerId};
        for (final ref in const ['traveler_id', 'companion_id', 'person_id', 'requirement_id']) {
          if (row[ref] case final String v) row[ref] = mapped(v);
        }
        // Already restored under another id: same trip, person and title.
        final sameAs = switch (table) {
          'profile_trip_assignments' => ['trip_id', 'traveler_id', 'companion_id'],
          'profile_trip_checklist' => ['trip_id', 'title', 'person_id'],
          _ => ['country_iso', 'title', 'trip_id'],
        };
        final where = [for (final c in sameAs) row[c] == null ? '$c IS NULL' : '$c = ?'];
        final existing = await db.query(
          table,
          columns: ['id'],
          where: ['owner_id = ?', ...where].join(' AND '),
          whereArgs: [
            ownerId,
            for (final c in sameAs)
              if (row[c] != null) row[c],
          ],
          limit: 1,
        );
        if (existing.isNotEmpty) {
          ids[r['id']! as String] = existing.single['id']! as String;
          skipped++;
          continue;
        }
        await db.insert(table, row);
        n++;
      }
      return n;
    }

    await rows('profile_trip_assignments', 'assignments', 'asg');
    // Requirements before the checklist, so checklist links follow their new ids.
    requirements = await rows('profile_destination_requirements', 'requirements', 'req');
    checklist = await rows('profile_trip_checklist', 'checklist', 'chk');
    await store.changed(ownerId);
    return BackupSummary(
      createdAt: at(payload['createdAt']),
      travelers: travelers,
      companions: companions,
      documents: documents,
      pages: pages,
      checklistItems: checklist,
      requirements: requirements,
      renewals: renewals,
      skippedDuplicates: skipped,
    );
  }
}
