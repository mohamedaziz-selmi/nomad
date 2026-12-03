import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_shell/nomad_shell.dart';

void main() {
  group('emergency number', () {
    EmergencyNumber resolve({String? network, String? sim}) =>
        EmergencyNumber.resolve(PhoneCountry(network: network, sim: sim));

    test('network country wins and is labelled as such', () {
      final n = resolve(network: 'PT', sim: 'TN') as KnownNumber;
      expect(n.entry.number, '112');
      expect(n.entry.country, 'Portugal');
      expect(n.source, NumberSource.network);
    });

    test('a network country missing from the table stays unknown (never falls back to the SIM)', () {
      expect(resolve(network: 'KE', sim: 'FR'), isA<UnknownNumber>());
    });

    test('Tunisia: one number per service, from the network', () {
      final n = resolve(network: 'TN', sim: 'FR') as SplitNumbers;
      expect((n.services.ambulance, n.services.police, n.services.fire), ('190', '197', '198'));
      expect(n.source, NumberSource.network);
      expect(EmergencyNumber.lookup('portugal'), isA<KnownNumber>());
      expect(EmergencyNumber.lookup('Tunisia'), isA<SplitNumbers>());
    });

    test('SIM country is used only without a network, and says so', () {
      final n = resolve(sim: 'GB') as KnownNumber;
      expect(n.entry.number, '999');
      expect(n.source, NumberSource.sim);
    });

    test('no country → unknown, never a universal number', () {
      expect(resolve(), isA<UnknownNumber>());
    });
  });

  group('location state', () {
    final now = DateTime(2026, 10, 10, 14, 12);
    LocationFix fix(Duration age, {double? acc}) =>
        LocationFix(latitude: 38.71052, longitude: -9.14378, timestamp: now.subtract(age), accuracyMeters: acc);
    EmergencyLocation derive(LocationAccess a, LocationFix? f) => EmergencyLocation.derive(access: a, fix: f, now: now);

    test('a fix newer than 2 min is Current', () {
      expect(derive(LocationAccess.granted, fix(const Duration(seconds: 9))), isA<CurrentLocation>());
    });

    test('2 min or older is Last known, never shown as current', () {
      expect(derive(LocationAccess.granted, fix(const Duration(minutes: 2))), isA<LastKnownLocation>());
      expect(derive(LocationAccess.granted, fix(const Duration(minutes: 38))), isA<LastKnownLocation>());
    });

    test('a fresh fix with location now off is Last known', () {
      final l = derive(LocationAccess.serviceOff, fix(const Duration(seconds: 5)));
      expect(l, isA<LastKnownLocation>());
      expect((l as LastKnownLocation).access, LocationAccess.serviceOff);
    });

    test('no fix → Unavailable with the reason', () {
      expect((derive(LocationAccess.serviceOff, null) as LocationUnavailable).reason, UnavailableReason.locationOff);
      expect((derive(LocationAccess.denied, null) as LocationUnavailable).reason, UnavailableReason.permissionNotGiven);
      expect(
        (derive(LocationAccess.deniedForever, null) as LocationUnavailable).reason,
        UnavailableReason.permissionBlocked,
      );
      expect((derive(LocationAccess.granted, null) as LocationUnavailable).reason, UnavailableReason.noFixYet);
    });
  });
}
