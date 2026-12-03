import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:module_care/src/data/nearby.dart';

void main() {
  // Sunday 1 November 2026.
  DateTime at(int weekday, int h, [int m = 0]) => DateTime(2026, 10, 25 + weekday, h, m);

  group('opening hours', () {
    OpenAt read(String hours, DateTime t) => OpeningHours.parse(hours)!.at(t);

    test('weekdays, Saturday morning, Sunday off', () {
      const h = 'Mo-Fr 09:00-19:00; Sa 09:00-13:00; Su off';
      expect(read(h, at(1, 10)), (state: OpenState.open, until: '19:00', opens: null));
      expect(read(h, at(6, 14)).state, OpenState.closed);
      expect(read(h, at(7, 11)), (state: OpenState.closed, until: null, opens: null));
      expect(read(h, at(3, 8)), (state: OpenState.closed, until: null, opens: '09:00'));
    });

    test('a lunch break, all week, 24/7 and past midnight', () {
      expect(read('Mo-Su 09:00-13:00,14:30-19:30', at(2, 13, 30)).opens, '14:30');
      expect(read('24/7', at(4, 3)).state, OpenState.open);
      expect(read('Mo-Su 00:00-24:00', at(5, 23)), (state: OpenState.open, until: null, opens: null));
      expect(read('Fr 18:00-02:00', at(6, 1)), (state: OpenState.open, until: '02:00', opens: null));
    });

    test('as written in Lisbon (OpenStreetMap, November 2026)', () {
      expect(read('08:30-20:30', at(7, 9)).until, '20:30', reason: 'no days: every day');
      const h = 'Mo-Fr 08:00-20:00; Sa-Su,PH 10:00-19:00';
      expect(read(h, at(7, 9)), (state: OpenState.closed, until: null, opens: '10:00'));
      expect(read(h, at(2, 19)).until, '20:00');
    });

    test('a busy server: the next one answers', () async {
      var calls = 0;
      final client = MockClient((r) async {
        calls++;
        return calls == 1
            ? http.Response('busy', 502)
            : http.Response(jsonEncode({'elements': <Object>[]}), 200, headers: {'content-type': 'application/json'});
      });
      final places = await NearbyFinder(client: client).find(latitude: 38.7, longitude: -9.1, kind: PlaceKind.hospital);
      expect(places, isEmpty);
      expect(calls, 2, reason: 'the second server answered');
    });

    test('unknown rather than a guess', () {
      expect(OpeningHours.parse('Jan-Mar Mo-Fr 09:00-17:00'), isNull);
      expect(OpeningHours.parse('sunrise-sunset'), isNull);
      expect(OpeningHours.parse(null), isNull);
      expect(
        OpeningHours.parse('Mo-Fr 09:00-17:00')!.at(at(7, 10)).state,
        OpenState.unknown,
        reason: 'Sunday not said',
      );
    });
  });

  test('OpenStreetMap: nearest first, a rounded position, no key', () async {
    late http.Request sent;
    final client = MockClient((r) async {
      sent = r;
      return http.Response(
        jsonEncode({
          'elements': [
            {
              'type': 'node',
              'lat': 38.7150,
              'lon': -9.1400,
              'tags': {'name': 'Farmácia Far', 'opening_hours': '24/7'},
            },
            {
              'type': 'way',
              'center': {'lat': 38.7124, 'lon': -9.1393},
              'tags': {
                'name': 'Farmácia Estácio',
                'opening_hours': 'Mo-Fr 09:00-19:00',
                'phone': '+351 21 000 0000',
                'addr:street': 'Rua Augusta',
                'addr:housenumber': '10',
              },
            },
            {'type': 'node', 'lat': 38.7, 'lon': -9.1, 'tags': <String, String>{}},
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final places = await NearbyFinder(client: client)
        .find(latitude: 38.712345, longitude: -9.139321, kind: PlaceKind.pharmacy);
    expect(places.map((p) => p.name), ['Farmácia Estácio', 'Farmácia Far'], reason: 'nameless places left out');
    expect(places.first.address, 'Rua Augusta 10');
    expect(places.first.distance, '10 m');
    expect(Uri.decodeQueryComponent(sent.body), contains('around:2500,38.712,-9.139'), reason: 'rounded to ~100 m');
    expect(sent.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
  });
}
