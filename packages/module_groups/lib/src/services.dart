import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:nomad_ui/nomad_ui.dart' show NomadMapTiles, currentDevicePosition;

import 'models.dart';

/// Groups & Guides' own map setup. Every module keeps its own map provider;
/// this one is not shared with Care / Uncle Iroh, whose OpenStreetMap maps are
/// left exactly as they are.
///
/// OpenFreeMap (the chosen provider) publishes **vector** tiles and a MapLibre
/// style ([openFreeMapStyle]); `flutter_map` alone renders raster tiles only.
/// Rendering OpenFreeMap needs a vector-tile layer package (for example
/// `vector_map_tiles`), which can't be added until `flutter pub get` runs on
/// this machine again. Until then the map keeps its existing raster source,
/// and the switch is a change to this class only.
class GroupsMapConfig {
  /// Shown only when nothing on the map has a real position. A viewport,
  /// never a marker or a claimed location.
  static const fallbackCenter = LatLng(36.8065, 10.1815);

  static const openFreeMapStyle = 'https://tiles.openfreemap.org/styles/liberty';

  static const rasterTiles = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  static const internetNotice =
      'The map needs an internet connection. Without one it stays blank; the list still works.';

  static Widget tiles() => NomadMapTiles.tiles();

  static Widget attribution() => NomadMapTiles.attribution();
}

class Attraction {
  const Attraction({
    required this.id,
    required this.name,
    required this.description,
    required this.address,
    required this.category,
    required this.latitude,
    required this.longitude,
    this.rating,
    this.source = 'OpenStreetMap',
    this.distanceMeters,
  });

  /// From where the search was made; null when unknown.
  final double? distanceMeters;

  String get distanceLabel {
    final d = distanceMeters;
    if (d == null) return '';
    return d < 1000 ? '${d.round()} m' : '${(d / 1000).toStringAsFixed(d < 10000 ? 1 : 0)} km';
  }

  final String id;
  final String name;
  final String description;
  final String address;
  final String category;
  final double latitude;
  final double longitude;
  final double? rating;
  final String source;

  LatLng get point => LatLng(latitude, longitude);

  SavedAttraction saved(String userId) => SavedAttraction(
    id: 'attraction-$id',
    userId: userId,
    name: name,
    description: description,
    address: address,
    category: category,
    latitude: latitude,
    longitude: longitude,
    rating: rating,
    source: source,
    createdAt: DateTime.now(),
  );
}

/// Why nearby places couldn't be shown. Nothing is ever made up instead.
enum NearbyProblem {
  offline('Nearby places need an internet connection.'),
  timeout('The place servers (OpenStreetMap, Wikipedia) are busy and took too long. Try again in a moment.'),
  provider('The place servers (OpenStreetMap, Wikipedia) are unavailable right now. Try again later.');

  const NearbyProblem(this.message);
  final String message;
}

class NearbyException implements Exception {
  const NearbyException(this.problem);
  final NearbyProblem problem;
  String get message => problem.message;
  @override
  String toString() => problem.message;
}

/// On-demand Overpass lookup of real OpenStreetMap places. Nothing is
/// fabricated: an unavailable endpoint gives an error and the UI offers retry
/// and the list.
///
/// Measured on 2026-11-08: the public servers answer this kind of query in
/// 35–45 s under load, so each gets [perEndpointTimeout] (the old 10 s made
/// every search fail). On 2026-11-09 overpass-api.de started refusing apps
/// (406/502 at once) and the mirror timed out, so Wikipedia's geosearch (real
/// places with an article and coordinates) is tried before the mirror.
class NearbyAttractionsService {
  NearbyAttractionsService({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  static const endpoints = ['https://overpass-api.de/api/interpreter', 'https://overpass.kumi.systems/api/interpreter'];
  static const perEndpointTimeout = Duration(seconds: 60);

  /// The main server gets less, since Wikipedia is ready by then.
  static const primaryTimeout = Duration(seconds: 25);
  static const wikipediaEndpoint = 'https://en.wikipedia.org/w/api.php';
  static const _headers = {'User-Agent': 'NOMAD travel app (app.nomad.nomad_app)'};

  /// Display categories, from OSM tags.
  static const categories = [
    'Attraction',
    'Museum',
    'Monument & history',
    'Gallery & culture',
    'Viewpoint',
    'Park & garden',
    'Beach',
    'Entertainment',
    'Landmark',
  ];

  static final Map<String, (DateTime, List<Attraction>)> _cache = {};
  static const _cacheFor = Duration(minutes: 15);

  static String _cacheKey(LatLng c, double r) =>
      '${c.latitude.toStringAsFixed(3)},${c.longitude.toStringAsFixed(3)},${r.round()}';

  static String query(LatLng c, double radiusMeters) {
    final a = '(around:${radiusMeters.round()},${c.latitude},${c.longitude})';
    return '[out:json][timeout:50];('
        'nwr["tourism"~"^(attraction|museum|gallery|viewpoint|artwork|zoo|theme_park|aquarium)\$"]["name"]$a;'
        'nwr["historic"~"^(monument|memorial|castle|fort|archaeological_site|ruins|city_gate|palace)\$"]["name"]$a;'
        'nwr["leisure"~"^(park|garden|nature_reserve)\$"]["name"]$a;'
        'nwr["natural"="beach"]["name"]$a;'
        'nwr["amenity"~"^(theatre|cinema|arts_centre)\$"]["name"]$a;'
        ');out center tags 150;';
  }

  Future<List<Attraction>> around(LatLng center, {double radiusMeters = 5000}) async {
    final key = _cacheKey(center, radiusMeters);
    final cached = _cache[key];
    if (cached != null && DateTime.now().difference(cached.$1) < _cacheFor) return cached.$2;
    List<Attraction> keep(List<Attraction> found) {
      _cache[key] = (DateTime.now(), found);
      return found;
    }

    // Wikipedia answers in about a second: ask it alongside OpenStreetMap, so a
    // slow or refusing OpenStreetMap server doesn't keep people waiting.
    final wikipedia = _wikipedia(
      center,
      radiusMeters,
    ).then<List<Attraction>?>((found) => found, onError: (Object _) => null);
    NearbyException? last;
    try {
      return keep(await _overpass(endpoints.first, center, radiusMeters, primaryTimeout));
    } on NearbyException catch (e) {
      if (e.problem == NearbyProblem.offline) rethrow; // Same everywhere: don't wait on another server.
      last = e;
    }
    final wiki = await wikipedia;
    if (wiki != null && wiki.isNotEmpty) return keep(wiki);
    for (final endpoint in endpoints.skip(1)) {
      try {
        return keep(await _overpass(endpoint, center, radiusMeters, perEndpointTimeout));
      } on NearbyException catch (e) {
        if (e.problem == NearbyProblem.offline) rethrow;
        last = e;
      }
    }
    // Wikipedia answered but knows nothing here: that is a real "nothing nearby".
    if (wiki != null) return keep(wiki);
    throw last ?? const NearbyException(NearbyProblem.provider);
  }

  Future<List<Attraction>> _overpass(String endpoint, LatLng center, double radiusMeters, Duration timeout) async {
    try {
      final response = await _client
          .post(Uri.parse(endpoint), body: {'data': query(center, radiusMeters)}, headers: _headers)
          .timeout(timeout);
      if (response.statusCode != 200) throw const NearbyException(NearbyProblem.provider);
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['elements'] is! List) throw const NearbyException(NearbyProblem.provider);
      return parse(decoded['elements'] as List<Object?>, center);
    } on TimeoutException {
      throw const NearbyException(NearbyProblem.timeout);
    } on http.ClientException {
      throw const NearbyException(NearbyProblem.offline);
    } on FormatException {
      throw const NearbyException(NearbyProblem.provider);
    }
  }

  Future<List<Attraction>> _wikipedia(LatLng c, double radiusMeters) async {
    final uri = Uri.parse(wikipediaEndpoint).replace(
      queryParameters: {
        'action': 'query',
        'list': 'geosearch',
        'gscoord': '${c.latitude}|${c.longitude}',
        'gsradius': '${radiusMeters.clamp(10, 10000).round()}',
        'gslimit': '100',
        'format': 'json',
      },
    );
    final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw const NearbyException(NearbyProblem.provider);
    final decoded = jsonDecode(response.body);
    final query = decoded is Map ? decoded['query'] : null;
    final rows = query is Map ? query['geosearch'] : null;
    if (rows is! List) throw const NearbyException(NearbyProblem.provider);
    return parseWikipedia(rows.cast<Object?>(), c);
  }

  /// Wikipedia geosearch rows: places with an article and real coordinates.
  static List<Attraction> parseWikipedia(List<Object?> rows, LatLng center) {
    final result = <Attraction>[];
    for (final raw in rows) {
      if (raw is! Map) continue;
      final title = (raw['title'] as String?)?.trim();
      final lat = (raw['lat'] as num?)?.toDouble();
      final lon = (raw['lon'] as num?)?.toDouble();
      if (title == null || title.isEmpty || lat == null || lon == null) continue;
      result.add(
        Attraction(
          id: 'wikipedia-${raw['pageid']}',
          name: title,
          description: 'Has a Wikipedia article.',
          address: 'Address not listed',
          category: 'Landmark',
          latitude: lat,
          longitude: lon,
          source: 'Wikipedia',
          distanceMeters:
              (raw['dist'] as num?)?.toDouble() ?? const Distance().as(LengthUnit.Meter, center, LatLng(lat, lon)),
        ),
      );
    }
    result.sort((a, b) => (a.distanceMeters ?? 0).compareTo(b.distanceMeters ?? 0));
    return result;
  }

  /// Named places with real coordinates only, nearest first, de-duplicated.
  static List<Attraction> parse(List<Object?> elements, LatLng center) {
    final seen = <String>{};
    final result = <Attraction>[];
    for (final raw in elements) {
      if (raw is! Map) continue;
      final tags = (raw['tags'] as Map?)?.cast<String, Object?>() ?? const <String, Object?>{};
      final centerTag = raw['center'] as Map?;
      final lat = (raw['lat'] as num?)?.toDouble() ?? (centerTag?['lat'] as num?)?.toDouble();
      final lon = (raw['lon'] as num?)?.toDouble() ?? (centerTag?['lon'] as num?)?.toDouble();
      final name = (tags['name'] as String?)?.trim();
      if (name == null || name.isEmpty || lat == null || lon == null) continue;
      if (!seen.add('${name.toLowerCase()}|${lat.toStringAsFixed(4)}|${lon.toStringAsFixed(4)}')) continue;
      final category = categoryOf(tags);
      final address = [tags['addr:street'], tags['addr:city']].whereType<String>().join(', ');
      result.add(
        Attraction(
          id: '${raw['type']}-${raw['id']}',
          name: name,
          description: (tags['description'] as String?) ?? 'Listed on OpenStreetMap as ${category.toLowerCase()}.',
          address: address.isEmpty ? 'Address not listed' : address,
          category: category,
          latitude: lat,
          longitude: lon,
          distanceMeters: const Distance().as(LengthUnit.Meter, center, LatLng(lat, lon)),
        ),
      );
    }
    result.sort((a, b) => (a.distanceMeters ?? 0).compareTo(b.distanceMeters ?? 0));
    return result.take(100).toList(growable: false);
  }

  static String categoryOf(Map<String, Object?> tags) {
    final tourism = tags['tourism'], historic = tags['historic'], leisure = tags['leisure'];
    if (tourism == 'museum') return 'Museum';
    if (historic != null) return 'Monument & history';
    if (tourism == 'gallery' || tourism == 'artwork' || tags['amenity'] == 'arts_centre') return 'Gallery & culture';
    if (tourism == 'viewpoint') return 'Viewpoint';
    if (leisure == 'park' || leisure == 'garden' || leisure == 'nature_reserve') return 'Park & garden';
    if (tags['natural'] == 'beach') return 'Beach';
    if (tags['amenity'] == 'theatre' ||
        tags['amenity'] == 'cinema' ||
        tourism == 'theme_park' ||
        tourism == 'zoo' ||
        tourism == 'aquarium') {
      return 'Entertainment';
    }
    return 'Attraction';
  }
}

/// The phone's position (shared helper from nomad_ui).
Future<(LatLng?, String?)> groupsCurrentPosition() => currentDevicePosition();

class GuidePreferences {
  const GuidePreferences({
    this.destination = '',
    this.languages = const [],
    this.interests = const [],
    this.travelStyles = const [],
    this.accessibilityNeeds = const [],
    this.freeText = '',
  });

  final String destination;
  final List<String> languages;
  final List<String> interests;
  final List<String> travelStyles;
  final List<String> accessibilityNeeds;
  final String freeText;
}

class GuideMatch {
  const GuideMatch(this.guide, this.score);
  final Guide guide;

  /// A deterministic value from 0 to 1. It is not a rating or probability.
  final double score;
}

/// Offline content-based ranking. Only records with verified provenance are
/// eligible; no availability, qualification, rating or identity is inferred.
/// The free-text component uses TF-IDF/cosine similarity over the supplied
/// catalogue, while structured fields use weighted overlap.
class GuideRecommendationService {
  List<Guide> recommend(
    List<Guide> guides, {
    String destination = '',
    String language = '',
    String interest = '',
    String freeText = '',
  }) => rank(
    guides,
    GuidePreferences(
      destination: destination,
      languages: language.trim().isEmpty ? const [] : [language],
      interests: interest.trim().isEmpty ? const [] : [interest],
      freeText: freeText,
    ),
  ).map((match) => match.guide).toList(growable: false);

  List<GuideMatch> rank(List<Guide> source, GuidePreferences preferences) {
    final guides = source
        .where(
          (guide) =>
              guide.verified &&
              guide.active &&
              guide.verificationStatus == GuideVerificationStatus.verified &&
              guide.dataSource.trim().isNotEmpty,
        )
        .toList();
    if (guides.isEmpty) return const [];
    final queryTokens = _tokens(
      [
        preferences.freeText,
        preferences.destination,
        ...preferences.languages,
        ...preferences.interests,
        ...preferences.travelStyles,
        ...preferences.accessibilityNeeds,
      ].join(' '),
    );
    final documents = [for (final guide in guides) _tokens(_document(guide))];
    final scored = <GuideMatch>[];
    for (var i = 0; i < guides.length; i++) {
      final guide = guides[i];
      final destinationScore = _overlap(preferences.destination, [guide.destination]);
      final languageScore = _overlapMany(preferences.languages, guide.languages);
      final interestScore = _overlapMany(preferences.interests, [...guide.specialties, ..._tokens(guide.bio)]);
      final styleScore = _overlapMany(preferences.travelStyles, guide.travelStyles);
      final accessibilityScore = _accessibilityScore(preferences.accessibilityNeeds, guide.accessibilityInformation);
      final textScore = _cosine(queryTokens, documents[i], documents);
      final evidenceScore = guide.qualifications.isNotEmpty && guide.experienceYears != null ? 1.0 : 0.0;
      final score =
          (destinationScore * .30) +
          (languageScore * .18) +
          (interestScore * .20) +
          (styleScore * .10) +
          (accessibilityScore * .10) +
          (textScore * .07) +
          (evidenceScore * .05);
      scored.add(GuideMatch(guide, score.clamp(0, 1).toDouble()));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored;
  }

  String _document(Guide guide) => [
    guide.destination,
    guide.languages.join(' '),
    guide.specialties.join(' '),
    guide.travelStyles.join(' '),
    guide.qualifications.join(' '),
    guide.accessibilityInformation,
    guide.bio,
  ].join(' ');

  Set<String> _tokens(String value) =>
      value.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((token) => token.length > 1).toSet();

  double _overlap(String query, List<String> values) => query.trim().isEmpty ? 0 : _overlapMany([query], values);

  double _overlapMany(List<String> queries, List<String> values) {
    final wanted = _tokens(queries.join(' '));
    if (wanted.isEmpty) return 0;
    final available = _tokens(values.join(' '));
    return wanted.intersection(available).length / wanted.length;
  }

  double _accessibilityScore(List<String> needs, String information) {
    if (needs.isEmpty) return 0;
    return _overlapMany(needs, [information]);
  }

  double _cosine(Set<String> query, Set<String> document, List<Set<String>> corpus) {
    if (query.isEmpty || document.isEmpty) return 0;
    final vocabulary = {...query, ...document};
    double dot = 0, queryNorm = 0, documentNorm = 0;
    for (final term in vocabulary) {
      final idf = log((corpus.length + 1) / (1 + corpus.where((item) => item.contains(term)).length)) + 1;
      final q = query.contains(term) ? idf : 0;
      final d = document.contains(term) ? idf : 0;
      dot += q * d;
      queryNorm += q * q;
      documentNorm += d * d;
    }
    return queryNorm == 0 || documentNorm == 0 ? 0 : dot / (sqrt(queryNorm) * sqrt(documentNorm));
  }
}

/// Why a translation could not be shown. The original text is always kept.
enum TranslationProblem {
  offline('Translation needs an internet connection.'),
  timeout('The translation service took too long. Try again later.'),
  notConfigured('Translation is not set up for this app.'),
  unsupportedLanguage('This language pair is not supported yet.'),
  serviceDown('The translation service is temporarily unavailable.');

  const TranslationProblem(this.message);
  final String message;
}

class TranslationUnavailable implements Exception {
  const TranslationUnavailable(this.problem);
  final TranslationProblem problem;
  @override
  String toString() => problem.message;
}

/// Online only: talks to the NOMAD server, which forwards to the private T5
/// service. Nothing in Groups depends on it to open or work.
class GroupTranslationService {
  GroupTranslationService({
    required this.endpoint,
    required this.sessionToken,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final Duration timeout;
  final Uri endpoint;
  final String sessionToken;
  final http.Client _client;
  final Map<String, String> _cache = <String, String>{};

  /// Returns a separate translated projection. The caller keeps the original
  /// message unchanged. An unavailable or unsupported service is surfaced as
  /// an error so the UI can offer retry instead of showing fake success.
  Future<String> translate(String text, String language, {String? source}) async {
    final original = text.trim();
    if (original.isEmpty) return '';
    if (original.length > 3000) throw const FormatException('Text is too long to translate.');
    final key = '${source ?? ''}|$language|$original';
    final cached = _cache[key];
    if (cached != null) return cached;
    final http.Response response;
    try {
      response = await _client
          .post(
            endpoint,
            headers: {'content-type': 'application/json', 'authorization': 'Bearer $sessionToken'},
            body: jsonEncode({
              'texts': [original],
              'target': language,
              if (source != null) 'source': source,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const TranslationUnavailable(TranslationProblem.timeout);
    } on http.ClientException {
      throw const TranslationUnavailable(TranslationProblem.offline);
    }
    if (response.statusCode == 422) throw const TranslationUnavailable(TranslationProblem.unsupportedLanguage);
    if (response.statusCode == 401 ||
        response.statusCode == 403 ||
        response.statusCode == 404 ||
        response.statusCode == 501) {
      throw const TranslationUnavailable(TranslationProblem.notConfigured);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const TranslationUnavailable(TranslationProblem.serviceDown);
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map || decoded['translations'] is! List || (decoded['translations'] as List).isEmpty) {
      throw const FormatException('Translation service returned an invalid response.');
    }
    final translated = (decoded['translations'] as List).first;
    if (translated is! String) throw const FormatException('Translation service returned an invalid response.');
    _cache[key] = translated;
    return translated;
  }
}
