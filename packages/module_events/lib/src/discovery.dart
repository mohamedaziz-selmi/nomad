import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class DiscoveredActivity {
  const DiscoveredActivity({
    required this.id,
    required this.name,
    required this.category,
    required this.latitude,
    required this.longitude,
    this.description = '',
    this.website,
    this.source = 'OpenStreetMap',
  });
  final String id, name, category, description, source;
  final double latitude, longitude;
  final String? website;
}

List<DiscoveredActivity> filterDiscoveredActivities(Iterable<DiscoveredActivity> activities, String? category) {
  final normalized = category?.trim().toLowerCase();
  if (normalized == null || normalized.isEmpty) return activities.toList();
  return activities.where((item) => item.category.toLowerCase() == normalized).toList();
}

/// Why discovery returned nothing. Online-only features say so plainly.
enum DiscoveryProblem {
  offline('Activity search needs an internet connection.'),
  timeout('The activity provider took too long. Try again in a moment.'),
  placeNotFound('That place wasn’t found. Try a city name, like “Lisbon”.'),
  provider('The activity provider is temporarily unavailable.');

  const DiscoveryProblem(this.message);
  final String message;
}

class DiscoveryException implements Exception {
  const DiscoveryException(this.problem);
  final DiscoveryProblem problem;
  @override
  String toString() => problem.message;
}

/// A place found by name (Nominatim, OpenStreetMap's free geocoder).
class FoundPlace {
  const FoundPlace({required this.name, required this.latitude, required this.longitude});
  final String name;
  final double latitude, longitude;
}

/// Real OpenStreetMap data only: Nominatim to find the place, Overpass for
/// what's around it. Both are free public services and need internet.
class ActivityDiscoveryService {
  ActivityDiscoveryService({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  static const _headers = {'User-Agent': 'NOMAD travel app (app.nomad.nomad_app)'};

  /// Search radius around the place.
  static const radiusMeters = 15000;

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on TimeoutException {
      throw const DiscoveryException(DiscoveryProblem.timeout);
    } on http.ClientException {
      throw const DiscoveryException(DiscoveryProblem.offline);
    } on FormatException {
      throw const DiscoveryException(DiscoveryProblem.provider);
    }
  }

  Future<FoundPlace> geocode(String place) => _guard(() async {
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': place.trim(),
      'format': 'jsonv2',
      'limit': '1',
    });
    final started = DateTime.now();
    final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 15));
    debugPrint(
      'NOMAD discovery: geocoder HTTP ${response.statusCode} in ${DateTime.now().difference(started).inMilliseconds}ms',
    );
    if (response.statusCode != 200) throw const DiscoveryException(DiscoveryProblem.provider);
    final decoded = jsonDecode(response.body);
    if (decoded is! List || decoded.isEmpty || decoded.first is! Map) {
      throw const DiscoveryException(DiscoveryProblem.placeNotFound);
    }
    final first = decoded.first as Map;
    final lat = double.tryParse('${first['lat']}');
    final lon = double.tryParse('${first['lon']}');
    if (lat == null || lon == null) throw const DiscoveryException(DiscoveryProblem.placeNotFound);
    return FoundPlace(name: '${first['display_name'] ?? place}', latitude: lat, longitude: lon);
  });

  /// Activities around a position. With no position, [query] is treated as a
  /// place name and geocoded first; with one, [query] filters names.
  Future<List<DiscoveredActivity>> search({required String query, double? latitude, double? longitude}) async {
    var nameFilter = query.trim();
    if (latitude == null || longitude == null) {
      final place = await geocode(query);
      latitude = place.latitude;
      longitude = place.longitude;
      nameFilter = '';
    }
    return around(latitude, longitude, nameFilter: nameFilter);
  }

  /// Public Overpass servers, tried in order. Measured on 2026-11-08, the main
  /// one answered this query in 38–44 s under load, so each gets a minute. On
  /// 2026-11-09 overpass-api.de began refusing apps and the mirror timed out:
  /// Wikipedia's geosearch (real places with an article) is asked alongside,
  /// and used when the main server hasn't answered within [primaryTimeout].
  static const endpoints = ['https://overpass-api.de/api/interpreter', 'https://overpass.kumi.systems/api/interpreter'];
  static const perEndpointTimeout = Duration(seconds: 60);
  static const primaryTimeout = Duration(seconds: 25);
  static const wikipediaEndpoint = 'https://en.wikipedia.org/w/api.php';

  Future<List<DiscoveredActivity>> around(double latitude, double longitude, {String nameFilter = ''}) async {
    final wikipedia = _wikipedia(
      latitude,
      longitude,
      nameFilter,
    ).then<List<DiscoveredActivity>?>((found) => found, onError: (Object _) => null);
    try {
      return await _overpass(endpoints.first, latitude, longitude, nameFilter, primaryTimeout);
    } on DiscoveryException catch (e) {
      if (e.problem == DiscoveryProblem.offline) rethrow;
    }
    final wiki = await wikipedia;
    if (wiki != null && wiki.isNotEmpty) return wiki;
    DiscoveryException? last;
    for (final endpoint in endpoints.skip(1)) {
      try {
        return await _overpass(endpoint, latitude, longitude, nameFilter, perEndpointTimeout);
      } on DiscoveryException catch (e) {
        if (e.problem == DiscoveryProblem.offline) rethrow;
        last = e;
      }
    }
    if (wiki != null) return wiki; // Wikipedia answered: nothing notable nearby
    throw last ?? const DiscoveryException(DiscoveryProblem.provider);
  }

  Future<List<DiscoveredActivity>> _wikipedia(double latitude, double longitude, String nameFilter) => _guard(() async {
    final uri = Uri.parse(wikipediaEndpoint).replace(
      queryParameters: {
        'action': 'query',
        'list': 'geosearch',
        'gscoord': '$latitude|$longitude',
        'gsradius': '${radiusMeters.clamp(10, 10000)}',
        'gslimit': '100',
        'format': 'json',
      },
    );
    final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw const DiscoveryException(DiscoveryProblem.provider);
    final decoded = jsonDecode(response.body);
    final query = decoded is Map ? decoded['query'] : null;
    final rows = query is Map ? query['geosearch'] : null;
    if (rows is! List) throw const DiscoveryException(DiscoveryProblem.provider);
    final filter = nameFilter.toLowerCase();
    return [
      for (final r in rows)
        if (r is Map && r['title'] is String && r['lat'] is num && r['lon'] is num)
          if (filter.isEmpty || (r['title'] as String).toLowerCase().contains(filter))
            DiscoveredActivity(
              id: 'wikipedia-${r['pageid']}',
              name: r['title'] as String,
              category: 'landmark',
              latitude: (r['lat'] as num).toDouble(),
              longitude: (r['lon'] as num).toDouble(),
              description: 'Has a Wikipedia article.',
              website: 'https://en.wikipedia.org/?curid=${r['pageid']}',
            ),
    ];
  });

  Future<List<DiscoveredActivity>> _overpass(
    String endpoint,
    double latitude,
    double longitude,
    String nameFilter,
    Duration timeout,
  ) async {
    final around = '(around:$radiusMeters,$latitude,$longitude)';
    final q =
        '''[out:json][timeout:50];(nwr["tourism"~"attraction|museum|gallery|zoo|theme_park|viewpoint"]["name"]$around; nwr["leisure"~"park|nature_reserve|beach_resort"]["name"]$around;);out center tags 200;''';
    {
      final started = DateTime.now();
      var status = 0;
      try {
        final result = await _guard(() async {
          final response = await _client
              .post(Uri.parse(endpoint), body: {'data': q}, headers: _headers)
              .timeout(timeout);
          status = response.statusCode;
          if (response.statusCode != 200) throw const DiscoveryException(DiscoveryProblem.provider);
          return _parse(response.body, nameFilter);
        });
        debugPrint(
          'NOMAD discovery: ${Uri.parse(endpoint).host} ok in ${DateTime.now().difference(started).inSeconds}s',
        );
        return result;
      } on DiscoveryException catch (e) {
        // Diagnostics only: host, outcome and time, never the query or position.
        debugPrint(
          'NOMAD discovery: ${Uri.parse(endpoint).host} ${e.problem.name} (HTTP $status) after ${DateTime.now().difference(started).inSeconds}s',
        );
        rethrow;
      }
    }
  }

  List<DiscoveredActivity> _parse(String body, String nameFilter) {
    final decoded = jsonDecode(body);
    if (decoded is! Map || decoded['elements'] is! List) throw const DiscoveryException(DiscoveryProblem.provider);
    final filter = nameFilter.toLowerCase();
    final result = <DiscoveredActivity>[];
    for (final raw in decoded['elements'] as List) {
      if (raw is! Map || raw['tags'] is! Map) continue;
      final tags = Map<String, dynamic>.from(raw['tags'] as Map);
      final name = tags['name'] as String?;
      if (name == null || name.trim().isEmpty || (filter.isNotEmpty && !name.toLowerCase().contains(filter))) continue;
      final center = raw['center'] as Map?;
      final lat = (raw['lat'] ?? center?['lat']) as num?;
      final lon = (raw['lon'] ?? center?['lon']) as num?;
      if (lat == null || lon == null) continue;
      result.add(
        DiscoveredActivity(
          id: '${raw['type']}-${raw['id']}',
          name: name,
          category: tags['tourism'] as String? ?? tags['leisure'] as String? ?? 'activity',
          latitude: lat.toDouble(),
          longitude: lon.toDouble(),
          description: tags['description'] as String? ?? '',
          website: tags['website'] as String?,
        ),
      );
    }
    return result;
  }
}
