import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// What to look for around the person.
enum PlaceKind {
  pharmacy('pharmacy', 'pharmacies', 2500),
  hospital('hospital', 'hospitals', 8000),
  doctor('doctor', 'doctors and clinics', 3000);

  const PlaceKind(this.one, this.many, this.radius);
  final String one, many;

  /// How far to look, in metres.
  final int radius;

  static PlaceKind parse(Object? v) => values.where((k) => k.name == v || k.one == v).firstOrNull ?? pharmacy;
}

enum OpenState { open, closed, unknown }

/// Open or closed at a moment, from OpenStreetMap's `opening_hours`.
typedef OpenAt = ({OpenState state, String? until, String? opens});

/// The common forms of OpenStreetMap's `opening_hours` ("24/7",
/// "Mo-Fr 09:00-19:00; Sa 09:00-13:00", "Mo-Su 08:00-24:00",
/// "Mo-Fr 09:00-13:00,14:30-19:00; Su off"). Anything else (months, public
/// holidays only, sunrise…) reads as unknown rather than a guess.
@immutable
class OpeningHours {
  const OpeningHours._(this._rules, {this.always = false});

  final bool always;

  /// Day (1 = Monday) → its open intervals in minutes since midnight (an end
  /// past 1440 runs into the next day). Later rules replace earlier ones.
  final Map<int, List<(int, int)>> _rules;

  static const _days = {'mo': 1, 'tu': 2, 'we': 3, 'th': 4, 'fr': 5, 'sa': 6, 'su': 7};

  static OpeningHours? parse(String? raw) {
    final text = raw?.trim().toLowerCase();
    if (text == null || text.isEmpty) return null;
    if (text == '24/7') return const OpeningHours._({}, always: true);
    final rules = <int, List<(int, int)>>{};
    for (final rule in text.split(';').map((r) => r.trim()).where((r) => r.isNotEmpty)) {
      const day = '(?:mo|tu|we|th|fr|sa|su)';
      final m = RegExp(
        '^((?:(?:$day|ph)(?:'
        r'\s*-\s*'
        '$day)?'
        r'\s*,?\s*)*)\s*(.*)$',
      ).firstMatch(rule);
      if (m == null) return null;
      final daysPart = m[1]!.trim(), timesPart = m[2]!.trim();
      final days = <int>{};
      if (daysPart.isEmpty) {
        days.addAll(_days.values);
      } else {
        for (final item in daysPart.split(',').map((d) => d.trim()).where((d) => d.isNotEmpty)) {
          final range = item.split(RegExp(r'\s*-\s*'));
          final a = _days[range.first], b = _days[range.last];
          // "PH" (public holidays) and the like: not something to guess about.
          if (a == null || b == null) {
            if (range.first == 'ph' && range.length == 1) continue;
            return null;
          }
          for (var d = a; ; d = d % 7 + 1) {
            days.add(d);
            if (d == b) break;
          }
        }
        if (days.isEmpty) continue;
      }
      List<(int, int)> intervals;
      if (timesPart == 'off' || timesPart == 'closed') {
        intervals = const [];
      } else {
        intervals = [];
        for (final span in timesPart.split(',').map((s) => s.trim())) {
          final t = RegExp(r'^(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})$').firstMatch(span);
          if (t == null) return null;
          final start = int.parse(t[1]!) * 60 + int.parse(t[2]!);
          var end = int.parse(t[3]!) * 60 + int.parse(t[4]!);
          if (end <= start) end += 1440;
          intervals.add((start, end));
        }
      }
      for (final d in days) {
        rules[d] = intervals;
      }
    }
    return rules.isEmpty ? null : OpeningHours._(rules);
  }

  static String _hm(int minutes) {
    final m = minutes % 1440;
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  OpenAt at(DateTime t) {
    if (always) return (state: OpenState.open, until: null, opens: null);
    final minute = t.hour * 60 + t.minute;
    final today = rules(t.weekday), yesterday = rules(t.weekday == 1 ? 7 : t.weekday - 1);
    // Still open from last night ("Fr 18:00-02:00", now Saturday 01:00).
    for (final (_, e) in yesterday ?? const <(int, int)>[]) {
      if (e > 1440 && minute < e - 1440) return (state: OpenState.open, until: _hm(e), opens: null);
    }
    if (today == null) return (state: OpenState.unknown, until: null, opens: null);
    for (final (s, e) in today) {
      if (minute >= s && minute < e) return (state: OpenState.open, until: e - s >= 1440 ? null : _hm(e), opens: null);
    }
    final later = [
      for (final (s, _) in today)
        if (s > minute) s,
    ]..sort();
    return (state: OpenState.closed, until: null, opens: later.isEmpty ? null : _hm(later.first));
  }

  /// The intervals for [day], or null when no rule says.
  @visibleForTesting
  List<(int, int)>? rules(int day) => _rules[day];
}

/// A pharmacy, a hospital… near the person, from OpenStreetMap.
@immutable
class Place {
  const Place({
    required this.name,
    required this.kind,
    required this.latitude,
    required this.longitude,
    required this.metres,
    this.hours,
    this.phone,
    this.address,
    this.emergency = false,
  });

  final String name;
  final PlaceKind kind;
  final double latitude, longitude;
  final int metres;

  /// As written in OpenStreetMap ("Mo-Fr 09:00-19:00").
  final String? hours;
  final String? phone, address;

  /// A hospital with an emergency department.
  final bool emergency;

  OpenAt openAt(DateTime t) => OpeningHours.parse(hours)?.at(t) ?? (state: OpenState.unknown, until: null, opens: null);

  /// "350 m", "1.4 km".
  String get distance => metres < 1000 ? '${(metres / 10).round() * 10} m' : '${(metres / 1000).toStringAsFixed(1)} km';
}

/// Asks OpenStreetMap (the Overpass API: free, no key, no account) for
/// places of a kind around a point. The point is rounded to about 100 m
/// before it leaves the phone; only asked when the person asks.
class NearbyFinder {
  NearbyFinder({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Public Overpass servers, tried in turn: the main one is often busy (502).
  static final _endpoints = [
    (Uri.parse('https://overpass-api.de/api/interpreter'), const Duration(seconds: 10)),
    (Uri.parse('https://maps.mail.ru/osm/tools/overpass/api/interpreter'), const Duration(seconds: 25)),
    (Uri.parse('https://overpass.kumi.systems/api/interpreter'), const Duration(seconds: 15)),
  ];

  Future<http.Response> _ask(String query) async {
    Object? last;
    for (final (url, wait) in _endpoints) {
      try {
        final res = await _client
            .post(
              url,
              headers: {'User-Agent': 'NOMAD travel companion (student project)', 'Accept': 'application/json'},
              body: {'data': query},
            )
            .timeout(wait);
        if (res.statusCode == 200) return res;
        last = http.ClientException('OpenStreetMap answered ${res.statusCode}', url);
      } on Object catch (e) {
        last = e;
      }
    }
    throw last ?? http.ClientException('OpenStreetMap could not be reached');
  }

  static int _metres(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371000.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
    final a =
        math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
    return (2 * r * math.asin(math.sqrt(a))).round();
  }

  Future<List<Place>> find({required double latitude, required double longitude, required PlaceKind kind}) async {
    final lat = (latitude * 1000).round() / 1000, lon = (longitude * 1000).round() / 1000;
    final around = '(around:${kind.radius},$lat,$lon)';
    final filters = switch (kind) {
      PlaceKind.pharmacy => ['nwr["amenity"="pharmacy"]$around;'],
      PlaceKind.hospital => ['nwr["amenity"="hospital"]$around;', 'nwr["healthcare"="hospital"]$around;'],
      PlaceKind.doctor => ['nwr["amenity"~"^(clinic|doctors)\$"]$around;'],
    };
    final query = '[out:json][timeout:15];(${filters.join()});out center tags 40;';
    final res = await _ask(query);
    final elements = (jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, Object?>)['elements'] as List? ?? const [];
    final seen = <String>{};
    final places = <Place>[];
    for (final e in elements.whereType<Map<String, Object?>>()) {
      final tags = (e['tags'] as Map?)?.cast<String, Object?>() ?? const {};
      final center = (e['center'] as Map?)?.cast<String, Object?>();
      final pLat = ((e['lat'] ?? center?['lat']) as num?)?.toDouble();
      final pLon = ((e['lon'] ?? center?['lon']) as num?)?.toDouble();
      final name = (tags['name'] ?? tags['name:en']) as String?;
      if (pLat == null || pLon == null || name == null || !seen.add(name.toLowerCase())) continue;
      final street = [tags['addr:street'], tags['addr:housenumber']].whereType<String>().join(' ');
      places.add(
        Place(
          name: name,
          kind: kind,
          latitude: pLat,
          longitude: pLon,
          metres: _metres(latitude, longitude, pLat, pLon),
          hours: tags['opening_hours'] as String?,
          phone: (tags['phone'] ?? tags['contact:phone']) as String?,
          address: [if (street.isNotEmpty) street, tags['addr:city']].whereType<String>().join(', ').nullIfEmpty,
          emergency: tags['emergency'] == 'yes',
        ),
      );
    }
    return places..sort((a, b) => a.metres.compareTo(b.metres));
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}
