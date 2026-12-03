import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:module_events/module_events.dart';

void main() {
  const place = '[{"lat": "38.83", "lon": "-9.35", "display_name": "Sintra"}]';
  final elements = jsonEncode({
    'elements': [
      {
        'type': 'node',
        'id': 1,
        'lat': 38.79,
        'lon': -9.39,
        'tags': {'name': 'Pena Palace', 'tourism': 'attraction'},
      },
      {
        'type': 'way',
        'id': 2,
        'center': {'lat': 38.8, 'lon': -9.38},
        'tags': {'name': 'Monserrate Park', 'leisure': 'park'},
      },
      {
        'type': 'node',
        'id': 3,
        'tags': {'name': 'No position'},
      },
      {
        'type': 'node',
        'id': 4,
        'lat': 1,
        'lon': 1,
        'tags': {'tourism': 'museum'},
      },
    ],
  });

  test('geocodes the place, then falls back to the mirror when OpenStreetMap and Wikipedia fail', () async {
    final hosts = <String>[];
    final client = MockClient((request) async {
      hosts.add(request.url.host);
      if (request.url.host == 'nominatim.openstreetmap.org') return http.Response(place, 200);
      if (request.url.host == 'overpass-api.de') return http.Response('busy', 504);
      return http.Response(elements, 200);
    });
    final found = await ActivityDiscoveryService(client: client).search(query: 'Sintra');
    expect(hosts.first, 'nominatim.openstreetmap.org');
    expect(hosts.toSet(), {
      'nominatim.openstreetmap.org',
      'overpass-api.de',
      'en.wikipedia.org',
      'overpass.kumi.systems',
    });
    expect(hosts.last, 'overpass.kumi.systems', reason: 'the mirror only after both failed');
    // Only named places with real coordinates; nothing invented.
    expect(found.map((a) => a.name), ['Pena Palace', 'Monserrate Park']);
    expect(found.last.latitude, 38.8);
  });

  test('when OpenStreetMap refuses apps, real Wikipedia places are shown', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'overpass-api.de') return http.Response('refused', 406);
      return http.Response(
        '{"query":{"geosearch":[{"pageid":7,"title":"Pena Palace","lat":38.787,"lon":-9.390,"dist":120}]}}',
        200,
      );
    });
    final found = await ActivityDiscoveryService(client: client).around(38.8, -9.3);
    expect(found.single.name, 'Pena Palace');
    expect(found.single.website, contains('wikipedia.org'));
  });

  test('offline is reported at once, without trying other servers', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      throw http.ClientException('no network');
    });
    await expectLater(
      ActivityDiscoveryService(client: client).around(38.8, -9.3),
      throwsA(isA<DiscoveryException>().having((e) => e.problem, 'problem', DiscoveryProblem.offline)),
    );
    expect(calls, lessThanOrEqualTo(2), reason: 'OpenStreetMap and Wikipedia once each, no mirror wait');
  });

  test('an unknown place is reported as not found', () async {
    final client = MockClient((request) async => http.Response('[]', 200));
    await expectLater(
      ActivityDiscoveryService(client: client).search(query: 'Nowhere-at-all'),
      throwsA(isA<DiscoveryException>().having((e) => e.problem, 'problem', DiscoveryProblem.placeNotFound)),
    );
  });
}
