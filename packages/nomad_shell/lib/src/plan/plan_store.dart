import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';

enum PlanKind {
  visit('Visit'),
  food('Food'),
  transport('Transport'),
  stay('Stay'),
  event('Event');

  const PlanKind(this.label);
  final String label;
}

/// A stop the traveller added by hand (before or alongside module data).
@immutable
class PlanStop {
  const PlanStop({
    required this.id,
    required this.title,
    this.place,
    this.day,
    this.start,
    this.end,
    this.kind = PlanKind.visit,
    this.note,
  });

  final String id;
  final String title;

  /// City, for the journey title. A plan, never a location.
  final String? place;

  /// Null = no date yet (shown beside the line).
  final DateTime? day;

  /// Null = all day.
  final TimeOfDay? start;
  final TimeOfDay? end;
  final PlanKind kind;
  final String? note;

  static const moduleId = 'plan';

  /// Ends before it starts → it ends the next day (overnight).
  bool get overnight => start != null && end != null && _minutes(end!) <= _minutes(start!);

  static int _minutes(TimeOfDay t) => t.hour * 60 + t.minute;

  TimelineEntry toEntry() {
    final d = day;
    DateTime? s, e;
    var allDay = false;
    if (d != null) {
      final base = DateTime(d.year, d.month, d.day);
      if (start == null) {
        allDay = true;
        s = base;
        e = base.add(const Duration(days: 1));
      } else {
        s = base.add(Duration(minutes: _minutes(start!)));
        if (end != null) e = base.add(Duration(minutes: _minutes(end!) + (overnight ? 24 * 60 : 0)));
      }
    }
    return TimelineEntry(
      id: '$moduleId:$id',
      moduleId: moduleId,
      title: title,
      subtitle: note,
      start: s,
      end: e,
      allDay: allDay,
      domainLabel: 'My plan · ${kind.label}',
      deepLink: '$moduleId:$id',
      place: place,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'place': place,
    'day': day?.toIso8601String(),
    'start': start == null ? null : _minutes(start!),
    'end': end == null ? null : _minutes(end!),
    'kind': kind.name,
    'note': note,
  };

  static PlanStop fromJson(Map<String, Object?> j) {
    TimeOfDay? t(Object? m) => m is int ? TimeOfDay(hour: m ~/ 60, minute: m % 60) : null;
    return PlanStop(
      id: j['id']! as String,
      title: j['title']! as String,
      place: j['place'] as String?,
      day: j['day'] == null ? null : DateTime.parse(j['day']! as String),
      start: t(j['start']),
      end: t(j['end']),
      kind: PlanKind.values.where((k) => k.name == j['kind']).firstOrNull ?? PlanKind.visit,
      note: j['note'] as String?,
    );
  }
}

/// Stops the traveller adds on the Journey ("Plan a journey" / "Add a stop").
/// Stored on the phone; feeds the line like any module's TimelineSource.
///
/// Each person has their own plan: [switchOwner] follows the session. Without
/// accounts (no owner) there's one plan for the device.
class PlanStore extends ChangeNotifier implements TimelineSource {
  PlanStore(this._kv) {
    _load();
  }

  static const _key = 'core.plan.stops';
  final KeyValueStore _kv;
  final Map<String, PlanStop> _stops = {};
  String? _owner;
  bool _signedOut = false;

  /// Storage key for [userId]'s plan.
  static String keyFor(String userId) => '$_key@$userId';

  String get _ownKey => _owner == null ? _key : keyFor(_owner!);

  /// Shows [userId]'s stops (null: signed out, nothing shown or saved). The
  /// device plan from before accounts goes to the first person who signs in.
  void switchOwner(String? userId) {
    if (userId == _owner && _signedOut == (userId == null)) return;
    _owner = userId;
    _signedOut = userId == null;
    final legacy = _kv.read(_key);
    if (userId != null && legacy != null && _kv.read(keyFor(userId)) == null) {
      persist(_kv.write(keyFor(userId), legacy));
      persist(_kv.write(_key, null));
    }
    _load();
    _changes.add(_entries());
    notifyListeners();
  }

  /// The account was deleted.
  static Future<void> erase(KeyValueStore kv, String userId) => kv.write(keyFor(userId), null);

  void _load() {
    _stops.clear();
    final raw = _signedOut ? null : _kv.read(_ownKey);
    if (raw == null) return;
    try {
      for (final j in (jsonDecode(raw) as List<dynamic>).cast<Map<String, Object?>>()) {
        final s = PlanStop.fromJson(j);
        _stops[s.id] = s;
      }
    } catch (e) {
      debugPrint('PlanStore: unreadable data ignored ($e)');
    }
  }

  final _changes = StreamController<List<TimelineEntry>>.broadcast();
  int _seq = 0;

  List<PlanStop> get stops => List.unmodifiable(_stops.values);
  PlanStop? byId(String id) => _stops[id];

  /// From a deep link (`plan:<id>`), if it's one of ours.
  PlanStop? byLink(String link) => link.startsWith('${PlanStop.moduleId}:') ? _stops[link.substring(5)] : null;

  String newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_seq++).toRadixString(36)}';

  void save(PlanStop stop) {
    _stops[stop.id] = stop;
    _persist();
  }

  void delete(String id) {
    if (_stops.remove(id) != null) _persist();
  }

  List<TimelineEntry> _entries() => [for (final s in _stops.values) s.toEntry()];

  void _persist() {
    if (!_signedOut) persist(_kv.write(_ownKey, jsonEncode([for (final s in _stops.values) s.toJson()])));
    _changes.add(_entries());
    notifyListeners();
  }

  /// All of them every time: a hand-made plan is small, and undated stops have no window.
  @override
  Stream<List<TimelineEntry>> entriesBetween(DateTime from, DateTime to) => Stream.multi((c) {
    c.add(_entries());
    final sub = _changes.stream.listen(c.add);
    c.onCancel = sub.cancel;
  });

  @override
  void dispose() {
    unawaited(_changes.close());
    super.dispose();
  }
}
