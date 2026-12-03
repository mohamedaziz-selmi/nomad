import 'dart:math';

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'card_translation.dart';
import 'care_cipher.dart';
import 'care_models.dart';
import 'conversations.dart';
import 'appointments.dart';
import 'incidents.dart';

/// Care's records in the shared SQLite database. Every row carries the
/// `user_id` of the account it belongs to (the session's `userId`), so each
/// person on the phone sees only their own medical details.
///
/// Everything is held in memory as well: the emergency screen reads it
/// synchronously, in its first frame (handoff §9.1: no waiting on disk).
/// Writes go to SQLite first, then memory.
class CareStore extends ChangeNotifier {
  CareStore._(this._db, CareCipher? cipher)
    : _cipher = cipher,
      conversations = ConversationStore(_db, seal: cipher?.seal, open: cipher?.open);

  /// No database: widget tests and previews.
  CareStore.inMemory() : _db = null, _cipher = null, conversations = ConversationStore(null);

  /// [cipher] encrypts the records at rest ([CareCipher.fromDevice]); rows
  /// written before it are read as they are, then encrypted once.
  static Future<CareStore> open(Database db, {CareCipher? cipher}) async {
    await createTables(db);
    await ConversationStore.createTables(db);
    final store = CareStore._(db, cipher);
    await store._loadAll();
    await store.conversations.load();
    await store._sealOnce();
    return store;
  }

  final CareCipher? _cipher;

  /// Text into the database: encrypted when the phone has a key.
  String? _in(String? v) => v == null ? null : (_cipher?.seal(v) ?? v);
  String? _out(Object? v) => v == null ? null : (_cipher?.open(v as String) ?? v as String);
  Object? _inNum(double? v) => v == null ? null : (_cipher == null ? v : _cipher.seal('$v'));
  double? _outNum(Object? v) => switch (v) {
    final num n => n.toDouble(),
    final String t => double.tryParse(_out(t)!),
    _ => null,
  };

  /// Encrypted photos start with "ENC1".
  static const _mark = [0x45, 0x4E, 0x43, 0x31];
  static bool _marked(List<int> b) => b.length > 4 && b[0] == 0x45 && b[1] == 0x4E && b[2] == 0x43 && b[3] == 0x31;
  Uint8List _inBytes(Uint8List b) => _cipher == null ? b : Uint8List.fromList([..._mark, ..._cipher.sealBytes(b)]);
  Uint8List _outBytes(Uint8List b) => _cipher != null && _marked(b) ? _cipher.openBytes(b.sublist(4)) : b;

  /// Records written before encryption existed: encrypted once, in place.
  Future<void> _sealOnce() async {
    final db = _db, cipher = _cipher;
    if (db == null || cipher == null) return;
    final done = await db.query('care_meta', where: 'key = ?', whereArgs: ['sealed']);
    if (done.isNotEmpty) return;
    await db.transaction((tx) async {
      Future<void> put(String table, Map<String, Object?> row) =>
          tx.insert(table, row, conflictAlgorithm: ConflictAlgorithm.replace);
      for (final MapEntry(:key, :value) in _basics.entries) {
        await put(basicsTable, _basicsRow(key, value));
      }
      for (final i in _items.values) {
        await put(itemsTable, _itemRow(i));
      }
      for (final m in _medications.values) {
        await put(medicationsTable, _medicationRow(m));
      }
      for (final c in _contacts.values) {
        await put(contactsTable, _contactRow(c));
      }
      for (final p in _plans.values) {
        await put(plansTable, _planRow(p));
        await tx.delete(stepsTable, where: 'plan_id = ?', whereArgs: [p.id]);
        for (final (n, text) in p.steps.indexed) {
          await put(stepsTable, {'plan_id': p.id, 'position': n, 'text': _in(text)});
        }
      }
      for (final i in _incidents.values) {
        await put(incidentsTable, _incidentRow(i));
      }
      for (final a in _appointments.values) {
        await put(appointmentsTable, _appointmentRow(a));
      }
      for (final t in _translations.values) {
        await put(translationsTable, _translationRow(t));
      }
      for (final r in await tx.query(incidentPhotosTable, columns: ['id', 'bytes'])) {
        final bytes = r['bytes']! as Uint8List;
        if (_marked(bytes)) continue;
        await tx.update(incidentPhotosTable, {'bytes': _inBytes(bytes)}, where: 'id = ?', whereArgs: [r['id']]);
      }
      await conversations.sealAll(tx);
      await put('care_meta', {'key': 'sealed', 'value': '1'});
    });
  }

  /// Iroh's memory of past conversations (Care holds it: they often touch
  /// medical details, and are kept and erased with them).
  final ConversationStore conversations;

  static const basicsTable = 'care_medical_basics';
  static const itemsTable = 'care_health_items';
  static const medicationsTable = 'care_medications';
  static const contactsTable = 'care_contacts';
  static const plansTable = 'care_plans';
  static const stepsTable = 'care_plan_steps';
  static const dosesTable = 'care_medication_doses';
  static const translationsTable = 'care_card_translations';
  static const incidentsTable = 'care_incidents';
  static const appointmentsTable = 'care_appointments';
  static const incidentPhotosTable = 'care_incident_photos';

  static Future<void> createTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $basicsTable (
        user_id TEXT PRIMARY KEY,
        blood_type TEXT CHECK (blood_type IN ('A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-')),
        notes TEXT,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $itemsTable (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN ('allergy', 'condition')),
        name TEXT NOT NULL,
        severity TEXT CHECK (severity IN ('mild', 'moderate', 'severe')),
        note TEXT,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $medicationsTable (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        name TEXT NOT NULL,
        dose TEXT,
        schedule TEXT,
        reason TEXT,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $contactsTable (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        name TEXT NOT NULL,
        relation TEXT,
        phone TEXT NOT NULL,
        is_primary INTEGER NOT NULL DEFAULT 0 CHECK (is_primary IN (0, 1)),
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $plansTable (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        title TEXT NOT NULL,
        situation TEXT,
        reviewed_at INTEGER,
        for_emergency INTEGER NOT NULL DEFAULT 0 CHECK (for_emergency IN (0, 1)),
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $stepsTable (
        plan_id TEXT NOT NULL REFERENCES $plansTable(id) ON DELETE CASCADE,
        position INTEGER NOT NULL,
        text TEXT NOT NULL,
        PRIMARY KEY (plan_id, position)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $dosesTable (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        medication_id TEXT NOT NULL REFERENCES $medicationsTable(id) ON DELETE CASCADE,
        taken_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS ${dosesTable}_med ON $dosesTable(medication_id, taken_at)');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $translationsTable (
        user_id TEXT NOT NULL,
        lang TEXT NOT NULL,
        entries TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (user_id, lang)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $incidentsTable (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        title TEXT NOT NULL,
        happened_at INTEGER NOT NULL,
        symptoms TEXT,
        notes TEXT,
        severity TEXT NOT NULL CHECK (severity IN ('mild', 'moderate', 'severe')),
        treatment TEXT,
        status TEXT NOT NULL CHECK (status IN ('ongoing', 'treated', 'resolved')),
        latitude REAL,
        longitude REAL,
        place TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $incidentPhotosTable (
        id TEXT PRIMARY KEY,
        incident_id TEXT NOT NULL REFERENCES $incidentsTable(id) ON DELETE CASCADE,
        user_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        bytes BLOB NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS ${incidentPhotosTable}_incident ON $incidentPhotosTable(incident_id)');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $appointmentsTable (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        title TEXT NOT NULL,
        at INTEGER NOT NULL,
        doctor TEXT,
        place TEXT,
        notes TEXT,
        remind INTEGER NOT NULL DEFAULT 1 CHECK (remind IN (0, 1)),
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE TABLE IF NOT EXISTS care_meta (key TEXT PRIMARY KEY, value TEXT)');
    // Columns added after the first release: phones that already have the tables get them too.
    await _addColumn(db, medicationsTable, 'ingredient', 'TEXT');
    await _addColumn(db, medicationsTable, 'times', 'TEXT');
    await _addColumn(db, medicationsTable, 'start_date', 'INTEGER');
    await _addColumn(db, medicationsTable, 'end_date', 'INTEGER');
    await _addColumn(db, medicationsTable, 'as_needed', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumn(db, medicationsTable, 'remind', 'INTEGER NOT NULL DEFAULT 0');
    await _addColumn(db, medicationsTable, 'home_zone', 'TEXT');
    for (final t in [itemsTable, medicationsTable, contactsTable, plansTable, incidentsTable, appointmentsTable]) {
      await db.execute('CREATE INDEX IF NOT EXISTS ${t}_user ON $t(user_id)');
    }
  }

  /// `ALTER TABLE … ADD COLUMN`, once (SQLite has no "IF NOT EXISTS" for columns).
  static Future<void> _addColumn(DatabaseExecutor db, String table, String column, String type) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    if (columns.any((c) => c['name'] == column)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
  }

  final Database? _db;
  final Map<String, MedicalBasics> _basics = {};
  final Map<String, HealthItem> _items = {};
  final Map<String, Medication> _medications = {};
  final Map<String, CareContact> _contacts = {};
  final Map<String, CarePlan> _plans = {};

  final Map<String, Incident> _incidents = {};
  final Map<String, Appointment> _appointments = {};

  /// Incident id → its photos' ids, in order. The pictures themselves stay on
  /// disk until shown ([photo]); in tests they live in [_photoBytes] only.
  final Map<String, List<String>> _photoIds = {};
  final Map<String, Uint8List> _photoBytes = {};

  /// "userId/lang" → the card in that language.
  final Map<String, CardTranslation> _translations = {};

  Medication? medicationById(String id) => _medications[id];
  CareContact? contactById(String id) => _contacts[id];

  // The card in other languages -------------------------------------------------

  /// Newest first.
  List<CardTranslation> translationsFor(String userId) =>
      _translations.values.where((t) => t.userId == userId).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  CardTranslation? translation(String userId, String lang) => _translations['$userId/$lang'];

  Map<String, Object?> _translationRow(CardTranslation t) => {
    'user_id': t.userId,
    'lang': t.lang,
    'entries': _in(jsonEncode(t.values)),
    'updated_at': t.updatedAt.millisecondsSinceEpoch,
  };

  Future<void> saveTranslation(CardTranslation t) async {
    await _db?.insert(translationsTable, _translationRow(t), conflictAlgorithm: ConflictAlgorithm.replace);
    _translations['${t.userId}/${t.lang}'] = t;
    notifyListeners();
  }

  Future<void> deleteTranslation(String userId, String lang) async {
    await _db?.delete(translationsTable, where: 'user_id = ? AND lang = ?', whereArgs: [userId, lang]);
    _translations.remove('$userId/$lang');
    notifyListeners();
  }

  /// Medication id → when each dose was taken, oldest first.
  final Map<String, List<DateTime>> _doses = {};

  static final _random = Random.secure();

  String newId() => List.generate(16, (_) => _random.nextInt(16).toRadixString(16)).join();

  /// One person's records, oldest first.
  CareRecord recordFor(String userId) {
    List<T> mine<T>(Iterable<T> all, String Function(T) owner, DateTime Function(T) at) =>
        all.where((x) => owner(x) == userId).toList()..sort((a, b) => at(a).compareTo(at(b)));
    return CareRecord(
      basics: _basics[userId] ?? const MedicalBasics(),
      items: mine(_items.values, (x) => x.userId, (x) => x.createdAt),
      medications: mine(_medications.values, (x) => x.userId, (x) => x.createdAt),
      contacts: mine(_contacts.values, (x) => x.userId, (x) => x.createdAt),
      plans: mine(_plans.values, (x) => x.userId, (x) => x.updatedAt),
    );
  }

  // Medical card ---------------------------------------------------------------

  Future<void> saveBasics(String userId, {String? bloodType, String? notes}) async {
    final b = MedicalBasics(bloodType: bloodType, notes: _blank(notes), updatedAt: DateTime.now());
    await _db?.insert(basicsTable, _basicsRow(userId, b), conflictAlgorithm: ConflictAlgorithm.replace);
    _basics[userId] = b;
    notifyListeners();
  }

  Map<String, Object?> _basicsRow(String userId, MedicalBasics b) => {
    'user_id': userId,
    // Checked by the database (A+, O-…): a code, kept as it is.
    'blood_type': b.bloodType,
    'notes': _in(b.notes),
    'updated_at': (b.updatedAt ?? DateTime.now()).millisecondsSinceEpoch,
  };

  Map<String, Object?> _itemRow(HealthItem item) => {
    'id': item.id,
    'user_id': item.userId,
    'kind': item.kind.name,
    'name': _in(item.name),
    'severity': item.severity?.name,
    'note': _in(item.note),
    'created_at': item.createdAt.millisecondsSinceEpoch,
  };

  Future<void> saveItem(HealthItem item) async {
    await _db?.insert(itemsTable, _itemRow(item), conflictAlgorithm: ConflictAlgorithm.replace);
    _items[item.id] = item;
    notifyListeners();
  }

  Future<void> deleteItem(String id) async {
    await _db?.delete(itemsTable, where: 'id = ?', whereArgs: [id]);
    _items.remove(id);
    notifyListeners();
  }

  // Medicines ------------------------------------------------------------------

  Map<String, Object?> _medicationRow(Medication m) => {
    'id': m.id,
    'user_id': m.userId,
    'name': _in(m.name),
    'dose': _in(m.dose),
    'schedule': _in(m.schedule),
    'reason': _in(m.reason),
    'ingredient': _in(m.ingredient),
    'times': m.times.isEmpty ? null : m.times.join(','),
    'start_date': m.startDate?.millisecondsSinceEpoch,
    'end_date': m.endDate?.millisecondsSinceEpoch,
    'as_needed': m.asNeeded ? 1 : 0,
    'remind': m.remind ? 1 : 0,
    'home_zone': m.homeZone,
    'created_at': m.createdAt.millisecondsSinceEpoch,
  };

  Future<void> saveMedication(Medication m) async {
    await _db?.insert(medicationsTable, {..._medicationRow(m)}, conflictAlgorithm: ConflictAlgorithm.replace);
    _medications[m.id] = m;
    notifyListeners();
  }

  Future<void> deleteMedication(String id) async {
    await _db?.transaction((tx) async {
      await tx.delete(dosesTable, where: 'medication_id = ?', whereArgs: [id]);
      await tx.delete(medicationsTable, where: 'id = ?', whereArgs: [id]);
    });
    _medications.remove(id);
    _doses.remove(id);
    notifyListeners();
  }

  /// "I've taken it" (Iroh's medicine check-in).
  Future<void> logDose(Medication m, {DateTime? at}) async {
    final t = at ?? DateTime.now();
    await _db?.insert(dosesTable, {
      'id': newId(),
      'user_id': m.userId,
      'medication_id': m.id,
      'taken_at': t.millisecondsSinceEpoch,
    });
    (_doses[m.id] ??= []).add(t);
    notifyListeners();
  }

  DateTime? lastTaken(String medicationId) => _doses[medicationId]?.lastOrNull;

  /// How many doses of this medicine were logged on [day].
  int takenOn(String medicationId, DateTime day) => (_doses[medicationId] ?? const <DateTime>[])
      .where((t) => t.year == day.year && t.month == day.month && t.day == day.day)
      .length;

  // Contacts -------------------------------------------------------------------

  /// One primary contact per person: the first one is primary; making another
  /// primary moves it.
  Future<void> saveContact(CareContact contact) async {
    final others = _contacts.values.where((c) => c.userId == contact.userId && c.id != contact.id).toList();
    final c = others.isEmpty ? contact.copyWith(primary: true) : contact;
    final demoted = [
      if (c.primary)
        for (final o in others)
          if (o.primary) o.copyWith(primary: false),
    ];
    await _db?.transaction((tx) async {
      for (final x in [c, ...demoted]) {
        await tx.insert(contactsTable, _contactRow(x), conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    for (final x in [c, ...demoted]) {
      _contacts[x.id] = x;
    }
    // Someone must stay primary if this one stopped being it.
    if (!c.primary && !others.any((o) => o.primary)) await saveContact(others.first.copyWith(primary: true));
    notifyListeners();
  }

  Future<void> deleteContact(String id) async {
    final gone = _contacts[id];
    await _db?.delete(contactsTable, where: 'id = ?', whereArgs: [id]);
    _contacts.remove(id);
    if (gone != null && gone.primary) {
      final next = _contacts.values.where((c) => c.userId == gone.userId).toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      if (next.isNotEmpty) await saveContact(next.first.copyWith(primary: true));
    }
    notifyListeners();
  }

  Map<String, Object?> _contactRow(CareContact c) => {
    'id': c.id,
    'user_id': c.userId,
    'name': _in(c.name),
    'relation': _in(c.relation),
    'phone': _in(c.phone),
    'is_primary': c.primary ? 1 : 0,
    'created_at': c.createdAt.millisecondsSinceEpoch,
  };

  // Plans ----------------------------------------------------------------------

  /// One plan per person is offered in an emergency: the first plan is, and
  /// choosing another moves it.
  Future<void> savePlan(CarePlan plan) async {
    final others = _plans.values.where((p) => p.userId == plan.userId && p.id != plan.id).toList();
    final p = others.isEmpty ? plan.copyWith(forEmergency: true) : plan;
    final unpinned = [
      if (p.forEmergency)
        for (final o in others)
          if (o.forEmergency) o.copyWith(forEmergency: false),
    ];
    await _db?.transaction((tx) async {
      for (final x in [p, ...unpinned]) {
        await tx.insert(plansTable, _planRow(x), conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await tx.delete(stepsTable, where: 'plan_id = ?', whereArgs: [p.id]);
      for (final (i, text) in p.steps.indexed) {
        await tx.insert(stepsTable, {'plan_id': p.id, 'position': i, 'text': _in(text)});
      }
    });
    for (final x in [p, ...unpinned]) {
      _plans[x.id] = x;
    }
    notifyListeners();
  }

  Map<String, Object?> _planRow(CarePlan x) => {
    'id': x.id,
    'user_id': x.userId,
    'title': _in(x.title),
    'situation': _in(x.situation),
    'reviewed_at': x.reviewedAt?.millisecondsSinceEpoch,
    'for_emergency': x.forEmergency ? 1 : 0,
    'updated_at': x.updatedAt.millisecondsSinceEpoch,
  };

  /// Confirms the steps are right; until then the plan never shows in an emergency.
  Future<void> markReviewed(String id, {DateTime? at}) async {
    final p = _plans[id];
    if (p == null) return;
    await savePlan(p.copyWith(reviewedAt: () => at ?? DateTime.now()));
  }

  Future<void> deletePlan(String id) async {
    final gone = _plans[id];
    await _db?.transaction((tx) async {
      await tx.delete(stepsTable, where: 'plan_id = ?', whereArgs: [id]);
      await tx.delete(plansTable, where: 'id = ?', whereArgs: [id]);
    });
    _plans.remove(id);
    if (gone != null && gone.forEmergency) {
      final next = _plans.values.where((p) => p.userId == gone.userId).firstOrNull;
      if (next != null) await savePlan(next.copyWith(forEmergency: true));
    }
    notifyListeners();
  }

  // Appointments ---------------------------------------------------------------

  /// One person's medical appointments, the soonest first.
  List<Appointment> appointmentsFor(String userId) =>
      _appointments.values.where((a) => a.userId == userId).toList()..sort((a, b) => a.at.compareTo(b.at));

  Appointment? appointmentById(String id) => _appointments[id];

  Map<String, Object?> _appointmentRow(Appointment a) => {
    'id': a.id,
    'user_id': a.userId,
    'title': _in(a.title),
    'at': a.at.millisecondsSinceEpoch,
    'doctor': _in(_blank(a.doctor)),
    'place': _in(_blank(a.place)),
    'notes': _in(_blank(a.notes)),
    'remind': a.remind ? 1 : 0,
    'created_at': a.createdAt.millisecondsSinceEpoch,
  };

  Future<void> saveAppointment(Appointment a) async {
    await _db?.insert(appointmentsTable, _appointmentRow(a), conflictAlgorithm: ConflictAlgorithm.replace);
    _appointments[a.id] = a;
    notifyListeners();
  }

  Future<void> deleteAppointment(String id) async {
    await _db?.delete(appointmentsTable, where: 'id = ?', whereArgs: [id]);
    _appointments.remove(id);
    notifyListeners();
  }

  // Incidents ------------------------------------------------------------------

  /// One person's incidents, the latest first.
  List<Incident> incidentsFor(String userId) =>
      _incidents.values.where((i) => i.userId == userId).toList()..sort((a, b) => b.happenedAt.compareTo(a.happenedAt));

  Incident? incidentById(String id) => _incidents[id];

  Map<String, Object?> _incidentRow(Incident i) => {
    'id': i.id,
    'user_id': i.userId,
    'title': _in(i.title),
    'happened_at': i.happenedAt.millisecondsSinceEpoch,
    'symptoms': _in(_blank(i.symptoms)),
    'notes': _in(_blank(i.notes)),
    'severity': i.severity.name,
    'treatment': _in(_blank(i.treatment)),
    'status': i.status.name,
    'latitude': _inNum(i.latitude),
    'longitude': _inNum(i.longitude),
    'place': _in(_blank(i.place)),
    'created_at': i.createdAt.millisecondsSinceEpoch,
    'updated_at': i.updatedAt.millisecondsSinceEpoch,
  };

  Future<void> saveIncident(Incident i) async {
    await _db?.insert(incidentsTable, _incidentRow(i), conflictAlgorithm: ConflictAlgorithm.replace);
    _incidents[i.id] = i;
    notifyListeners();
  }

  Future<void> deleteIncident(String id) async {
    await _db?.transaction((tx) async {
      await tx.delete(incidentPhotosTable, where: 'incident_id = ?', whereArgs: [id]);
      await tx.delete(incidentsTable, where: 'id = ?', whereArgs: [id]);
    });
    _incidents.remove(id);
    for (final p in _photoIds.remove(id) ?? const <String>[]) {
      _photoBytes.remove(p);
    }
    notifyListeners();
  }

  /// The incident's photos, in the order they were added.
  List<String> photoIds(String incidentId) => _photoIds[incidentId] ?? const [];

  /// A photo's bytes (JPEG, at most 1600 px: [DevicePhotos] shrinks them).
  Future<Uint8List?> photo(String id) async {
    if (_photoBytes[id] case final b?) return b;
    final rows = await _db?.query(incidentPhotosTable, columns: ['bytes'], where: 'id = ?', whereArgs: [id]);
    final stored = rows == null || rows.isEmpty ? null : rows.single['bytes'] as Uint8List?;
    final bytes = stored == null ? null : _outBytes(stored);
    if (bytes != null && _photoBytes.length < 24) _photoBytes[id] = bytes;
    return bytes;
  }

  Future<void> addPhoto(Incident i, Uint8List bytes) async {
    final id = newId();
    final ids = [...photoIds(i.id), id];
    await _db?.insert(incidentPhotosTable, {
      'id': id,
      'incident_id': i.id,
      'user_id': i.userId,
      'position': ids.length - 1,
      'bytes': _inBytes(bytes),
    });
    _photoIds[i.id] = ids;
    _photoBytes[id] = bytes;
    notifyListeners();
  }

  Future<void> deletePhoto(String incidentId, String photoId) async {
    await _db?.delete(incidentPhotosTable, where: 'id = ?', whereArgs: [photoId]);
    _photoIds[incidentId] = [...photoIds(incidentId)]..remove(photoId);
    _photoBytes.remove(photoId);
    notifyListeners();
  }

  // Accounts -------------------------------------------------------------------

  /// The account was deleted: remove everything stored under it.
  Future<void> eraseUser(String userId) async {
    await conversations.deleteAll(userId);
    final planIds = _plans.values.where((p) => p.userId == userId).map((p) => p.id).toList();
    await _db?.transaction((tx) async {
      for (final id in planIds) {
        await tx.delete(stepsTable, where: 'plan_id = ?', whereArgs: [id]);
      }
      for (final t in [
        incidentPhotosTable,
        incidentsTable,
        appointmentsTable,
        dosesTable,
        basicsTable,
        itemsTable,
        medicationsTable,
        contactsTable,
        plansTable,
        translationsTable,
      ]) {
        await tx.delete(t, where: 'user_id = ?', whereArgs: [userId]);
      }
    });
    _translations.removeWhere((_, v) => v.userId == userId);
    for (final i in _incidents.values.where((i) => i.userId == userId)) {
      for (final p in _photoIds.remove(i.id) ?? const <String>[]) {
        _photoBytes.remove(p);
      }
    }
    _incidents.removeWhere((_, v) => v.userId == userId);
    _appointments.removeWhere((_, v) => v.userId == userId);
    _basics.remove(userId);
    _items.removeWhere((_, v) => v.userId == userId);
    for (final m in _medications.values.where((m) => m.userId == userId)) {
      _doses.remove(m.id);
    }
    _medications.removeWhere((_, v) => v.userId == userId);
    _contacts.removeWhere((_, v) => v.userId == userId);
    _plans.removeWhere((_, v) => v.userId == userId);
    notifyListeners();
  }

  // Loading --------------------------------------------------------------------

  Future<void> _loadAll() async {
    final db = _db!;
    DateTime at(Object? v) => DateTime.fromMillisecondsSinceEpoch(v! as int);
    for (final r in await db.query(basicsTable)) {
      _basics[r['user_id']! as String] = MedicalBasics(
        bloodType: r['blood_type'] as String?,
        notes: _out(r['notes']),
        updatedAt: at(r['updated_at']),
      );
    }
    for (final r in await db.query(itemsTable)) {
      final i = HealthItem(
        id: r['id']! as String,
        userId: r['user_id']! as String,
        kind: r['kind'] == 'allergy' ? HealthItemKind.allergy : HealthItemKind.condition,
        name: _out(r['name'])!,
        severity: Severity.parse(r['severity']),
        note: _out(r['note']),
        createdAt: at(r['created_at']),
      );
      _items[i.id] = i;
    }
    for (final r in await db.query(medicationsTable)) {
      final m = Medication(
        id: r['id']! as String,
        userId: r['user_id']! as String,
        name: _out(r['name'])!,
        dose: _out(r['dose']),
        schedule: _out(r['schedule']),
        reason: _out(r['reason']),
        ingredient: _out(r['ingredient']),
        times: (r['times'] as String?)?.split(',').where((t) => t.isNotEmpty).toList() ?? const [],
        startDate: r['start_date'] == null ? null : at(r['start_date']),
        endDate: r['end_date'] == null ? null : at(r['end_date']),
        asNeeded: r['as_needed'] == 1,
        remind: r['remind'] == 1,
        homeZone: r['home_zone'] as String?,
        createdAt: at(r['created_at']),
      );
      _medications[m.id] = m;
    }
    for (final r in await db.query(contactsTable)) {
      final c = CareContact(
        id: r['id']! as String,
        userId: r['user_id']! as String,
        name: _out(r['name'])!,
        relation: _out(r['relation']),
        phone: _out(r['phone'])!,
        primary: r['is_primary'] == 1,
        createdAt: at(r['created_at']),
      );
      _contacts[c.id] = c;
    }
    for (final r in await db.query(dosesTable, orderBy: 'taken_at')) {
      (_doses[r['medication_id']! as String] ??= []).add(at(r['taken_at']));
    }
    final steps = <String, List<String>>{};
    for (final r in await db.query(stepsTable, orderBy: 'plan_id, position')) {
      (steps[r['plan_id']! as String] ??= []).add(_out(r['text'])!);
    }
    for (final r in await db.query(plansTable)) {
      final id = r['id']! as String;
      final reviewed = r['reviewed_at'];
      final p = CarePlan(
        id: id,
        userId: r['user_id']! as String,
        title: _out(r['title'])!,
        situation: _out(r['situation']),
        steps: List.unmodifiable(steps[id] ?? const <String>[]),
        reviewedAt: reviewed == null ? null : at(reviewed),
        forEmergency: r['for_emergency'] == 1,
        updatedAt: at(r['updated_at']),
      );
      _plans[id] = p;
    }
    for (final r in await db.query(appointmentsTable)) {
      final a = Appointment(
        id: r['id']! as String,
        userId: r['user_id']! as String,
        title: _out(r['title'])!,
        at: at(r['at']),
        doctor: _out(r['doctor']),
        place: _out(r['place']),
        notes: _out(r['notes']),
        remind: r['remind'] == 1,
        createdAt: at(r['created_at']),
      );
      _appointments[a.id] = a;
    }
    for (final r in await db.query(incidentsTable)) {
      final i = Incident(
        id: r['id']! as String,
        userId: r['user_id']! as String,
        title: _out(r['title'])!,
        happenedAt: at(r['happened_at']),
        symptoms: _out(r['symptoms']),
        notes: _out(r['notes']),
        severity: Severity.parse(r['severity']) ?? Severity.mild,
        treatment: _out(r['treatment']),
        status: IncidentStatus.parse(r['status']),
        latitude: _outNum(r['latitude']),
        longitude: _outNum(r['longitude']),
        place: _out(r['place']),
        createdAt: at(r['created_at']),
        updatedAt: at(r['updated_at']),
      );
      _incidents[i.id] = i;
    }
    for (final r in await db.query(incidentPhotosTable, columns: ['id', 'incident_id'], orderBy: 'position')) {
      (_photoIds[r['incident_id']! as String] ??= []).add(r['id']! as String);
    }
    for (final r in await db.query(translationsTable)) {
      final t = CardTranslation(
        userId: r['user_id']! as String,
        lang: r['lang']! as String,
        values: (jsonDecode(_out(r['entries'])!) as Map<String, Object?>).map((k, v) => MapEntry(k, '$v')),
        updatedAt: at(r['updated_at']),
      );
      _translations['${t.userId}/${t.lang}'] = t;
    }
  }

  static String? _blank(String? v) => v == null || v.trim().isEmpty ? null : v.trim();
}
