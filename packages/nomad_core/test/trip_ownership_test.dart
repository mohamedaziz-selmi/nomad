import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

TripPlan _trip(String id, {String title = 'QA trip', DateTime? start, TripPlanStatus status = TripPlanStatus.planned, String? owner}) => TripPlan(
  id: id,
  title: title,
  departureCity: 'Tunis',
  destination: 'Lisbon, Portugal',
  startDate: start ?? DateTime(2026, 12, 1),
  endDate: (start ?? DateTime(2026, 12, 1)).add(const Duration(days: 6)),
  numberOfTravelers: 2,
  budget: 900,
  status: status,
  ownerId: owner,
);

void main() {
  sqfliteFfiInit();

  test('older trips keep no owner; new trips belong to the signed-in account; edits keep the owner', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    // A trip saved before ownership existed (no current account).
    var store = await TravelDataStore.open(db);
    store.saveTrip(_trip('legacy'));
    await store.flush();

    store = await TravelDataStore.open(db);
    String? signedIn = 'alice';
    store.currentOwner = () => signedIn;
    expect(store.tripPlans.single.ownerId, isNull, reason: 'never attributed to anyone');
    store.saveTrip(_trip('a1', title: 'Alice in Lisbon'));
    expect(store.tripPlans.firstWhere((t) => t.id == 'a1').ownerId, 'alice');

    // Bob signs in: sees his own and the unowned one, never Alice's.
    signedIn = 'bob';
    store.saveTrip(_trip('b1', title: 'Bob in Porto'));
    expect(store.tripPlans.map((t) => t.id).toSet(), {'legacy', 'b1'});
    // Bob editing a trip doesn't take it over (an edit keeps the owner).
    store.saveTrip(_trip('a1', title: 'renamed'));
    expect(store.tripsOwnedBy('alice').single.title, 'renamed');
    await store.flush();

    // Ownership survives a restart.
    final reloaded = await TravelDataStore.open(db);
    expect(reloaded.tripsOwnedBy('alice').map((t) => t.id), ['a1']);
    expect(reloaded.tripsOwnedBy('bob').map((t) => t.id), ['b1']);
    await db.close();
  });

  test('TripAccess returns only owned trips, with their phase', () async {
    final store = TravelDataStore();
    store.saveTrip(_trip('past', start: DateTime(2025, 3, 1), owner: 'alice'));
    store.saveTrip(_trip('next', start: DateTime(2027, 3, 1), owner: 'alice'));
    store.saveTrip(_trip('off', start: DateTime(2027, 5, 1), owner: 'alice', status: TripPlanStatus.cancelled));
    store.saveTrip(_trip('legacy'));
    store.saveTrip(_trip('theirs', owner: 'bob'));
    final trips = await TravelDataTripAccess(store).tripsOwnedBy('alice');
    expect(trips.map((t) => t.id).toSet(), {'past', 'next', 'off'});
    final now = DateTime(2026, 11, 8);
    final byId = {for (final t in trips) t.id: t.phaseOn(now)};
    expect(byId['past'], OwnedTripPhase.completed);
    expect(byId['next'], OwnedTripPhase.upcoming);
    expect(byId['off'], OwnedTripPhase.cancelled);
    expect(_trip('now', start: DateTime(2026, 11, 6)).withOwner('a').ownerId, 'a');
  });
}
