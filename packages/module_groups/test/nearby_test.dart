import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:module_groups/module_groups.dart';
import 'package:nomad_ui/nomad_ui.dart';

// Tunis, Place de la Kasbah area. The elements below mimic the Overpass JSON
// shape; they only exercise parsing and never reach the app.
const tunis = LatLng(36.8065, 10.1815);

Map<String, Object?> node(int id, double lat, double lon, Map<String, String> tags) => {
  'type': 'node',
  'id': id,
  'lat': lat,
  'lon': lon,
  'tags': tags,
};

void main() {
  test('parse keeps named places with coordinates, nearest first, de-duplicated', () {
    final list = NearbyAttractionsService.parse([
      node(1, 36.80, 10.18, {'name': 'Far museum', 'tourism': 'museum'}),
      node(2, 36.8066, 10.1816, {'name': 'Near gate', 'historic': 'city_gate'}),
      node(3, 36.8066, 10.1816, {'name': 'Near gate', 'historic': 'city_gate'}),
      node(4, 36.81, 10.18, {'tourism': 'attraction'}),
      {
        'type': 'way',
        'id': 5,
        'center': {'lat': 36.82, 'lon': 10.19},
        'tags': {'name': 'Park', 'leisure': 'park'},
      },
      {
        'type': 'node',
        'id': 6,
        'tags': {'name': 'No position'},
      },
    ], tunis);
    expect(list.map((a) => a.name), ['Near gate', 'Far museum', 'Park']);
    expect(list.first.category, 'Monument & history');
    expect(list.first.distanceMeters, lessThan(50));
    expect(list.last.category, 'Park & garden');
  });

  test('categoryOf maps OSM tags', () {
    expect(NearbyAttractionsService.categoryOf({'natural': 'beach'}), 'Beach');
    expect(NearbyAttractionsService.categoryOf({'tourism': 'viewpoint'}), 'Viewpoint');
    expect(NearbyAttractionsService.categoryOf({'amenity': 'cinema'}), 'Entertainment');
    expect(NearbyAttractionsService.categoryOf({'tourism': 'attraction'}), 'Attraction');
  });

  test('when OpenStreetMap refuses, real Wikipedia places are shown', () async {
    final hosts = <String>[];
    final client = MockClient((r) async {
      hosts.add(r.url.host);
      if (r.url.host == 'overpass-api.de') return http.Response('refused', 406);
      expect(r.url.queryParameters['list'], 'geosearch');
      return http.Response(
        jsonEncode({
          'query': {
            'geosearch': [
              {'pageid': 2, 'title': 'Hammouda Pacha Mosque', 'lat': 36.7983, 'lon': 10.1708, 'dist': 109.2},
              {'pageid': 1, 'title': 'El Fell Mosque', 'lat': 36.7992, 'lon': 10.1719, 'dist': 36.2},
              {'pageid': 3, 'title': 'No coordinates'},
            ],
          },
        }),
        200,
      );
    });
    final found = await NearbyAttractionsService(client: client).around(const LatLng(36.7991, 10.1716));
    expect(hosts.toSet(), {'overpass-api.de', 'en.wikipedia.org'});
    expect(found.map((a) => a.name), ['El Fell Mosque', 'Hammouda Pacha Mosque']);
    expect(found.first.source, 'Wikipedia');
    expect(found.first.category, 'Landmark');
  });

  test('falls back to the mirror when OpenStreetMap and Wikipedia fail', () async {
    final hosts = <String>[];
    final client = MockClient((r) async {
      hosts.add(r.url.host);
      if (r.url.host != 'overpass.kumi.systems') return http.Response('busy', 504);
      return http.Response(
        jsonEncode({
          'elements': [
            node(9, 36.807, 10.182, {'name': 'Fallback museum', 'tourism': 'museum'}),
          ],
        }),
        200,
      );
    });
    final found = await NearbyAttractionsService(client: client).around(const LatLng(36.70, 10.40));
    expect(hosts.toSet(), {'overpass-api.de', 'en.wikipedia.org', 'overpass.kumi.systems'});
    expect(hosts.last, 'overpass.kumi.systems', reason: 'the mirror only after both failed');
    expect(found.single.name, 'Fallback museum');
  });

  test('all servers failing is an error, never invented places', () async {
    final client = MockClient((_) async => http.Response('down', 503));
    expect(
      NearbyAttractionsService(client: client).around(const LatLng(35.0, 9.0)),
      throwsA(isA<NearbyException>().having((e) => e.problem, 'problem', NearbyProblem.provider)),
    );
  });

  test('place search returns real geocoder results only', () async {
    final client = MockClient((r) async {
      expect(r.url.host, 'nominatim.openstreetmap.org');
      expect(r.url.queryParameters['accept-language'], 'en', reason: 'English names when OpenStreetMap has them');
      return http.Response(
        jsonEncode([
          {
            'lat': '36.7992',
            'lon': '10.1706',
            'display_name': 'Place de la Kasbah, Tunis, Tunis Governorate, 1008, Tunisia',
          },
          {'lat': 'x', 'lon': '10', 'display_name': 'broken'},
        ]),
        200,
      );
    });
    final r = await PlaceSearch(client: client).search('kasbah tunis');
    expect(r.single.label, 'Place de la Kasbah, Tunis, Tunis Governorate', reason: 'short: no postcode or country');
    expect(r.single.address, 'Place de la Kasbah, Tunis, Tunis Governorate, 1008, Tunisia');
    expect(r.single.point.latitude, closeTo(36.7992, 1e-6));
    expect(await PlaceSearch(client: client).search('  '), isEmpty);
  });
}
