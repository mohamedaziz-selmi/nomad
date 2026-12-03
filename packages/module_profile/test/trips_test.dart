import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 8, 12);
  late Database db;
  late Directory files;
  late TravelersStore store;
  late TravelDataStore bookings;

  TripPlan trip(String id, String owner, DateTime start, {TripPlanStatus status = TripPlanStatus.planned}) => TripPlan(
    id: id,
    title: 'QA $id',
    departureCity: 'Tunis',
    destination: 'Lisbon, Portugal',
    startDate: start,
    endDate: start.add(const Duration(days: 5)),
    numberOfTravelers: 2,
    budget: 1000,
    status: status,
    ownerId: owner,
  );

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    files = await Directory.systemTemp.createTemp('nomad_trips_test');
    bookings = TravelDataStore();
    bookings.saveTrip(trip('next', 'alice', DateTime(2027, 2, 1)));
    bookings.saveTrip(trip('past', 'alice', DateTime(2025, 6, 1)));
    bookings.saveTrip(trip('bobs', 'bob', DateTime(2027, 3, 1)));
    store = await TravelersStore.open(
      db,
      cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 5)),
      fileDirectory: files.path,
      clock: () => now,
      tripAccess: TravelDataTripAccess(bookings),
    );
    await store.saveTraveler(
      Traveler(id: 'trv_me', ownerId: 'alice', fullName: 'QA Alice', createdAt: now, updatedAt: now),
    );
    await store.saveCompanion(
      Companion(
        id: 'cmp_sam',
        ownerId: 'alice',
        fullName: 'QA Sam',
        relationship: CompanionRelationship.friend,
        createdAt: now,
        updatedAt: now,
      ),
    );
  });
  tearDown(() async {
    await db.close();
    if (files.existsSync()) await files.delete(recursive: true);
  });

  test('a trip saved in Bookings refreshes the trip screens', () async {
    var calls = 0;
    void listener() => calls++;
    store.tripScreenChanges.addListener(listener);
    bookings.saveTrip(trip('new', 'alice', DateTime(2027, 5, 1)));
    expect(calls, 1);
    expect((await store.ownedTrips('alice')).map((t) => t.id), contains('new'));
    store.tripScreenChanges.removeListener(listener);
    bookings.saveTrip(trip('later', 'alice', DateTime(2027, 6, 1)));
    expect(calls, 1);
  });

  test('travel history uses real owned trips, with who is on each', () async {
    await store.saveAssignment(
      TripAssignment(
        id: 'a1',
        ownerId: 'alice',
        tripId: 'next',
        travelerId: 'trv_me',
        role: AssignmentRole.primaryTraveler,
        createdAt: now,
      ),
    );
    await store.saveAssignment(
      TripAssignment(
        id: 'a2',
        ownerId: 'alice',
        tripId: 'next',
        companionId: 'cmp_sam',
        role: AssignmentRole.companion,
        createdAt: now,
      ),
    );
    await store.saveAssignment(
      TripAssignment(
        id: 'a3',
        ownerId: 'alice',
        tripId: 'past',
        companionId: 'cmp_sam',
        role: AssignmentRole.companion,
        createdAt: now,
      ),
    );
    final history = await store.travelHistory('alice');
    expect(history.map((h) => h.$1.id).toSet(), {'next', 'past'}, reason: "Bob's trip is never listed");
    final next = history.firstWhere((h) => h.$1.id == 'next');
    expect(next.$2.map((p) => p.name).toSet(), {'QA Alice', 'QA Sam'});
    expect(next.$1.phaseOn(now), OwnedTripPhase.upcoming);
    expect(history.firstWhere((h) => h.$1.id == 'past').$1.phaseOn(now), OwnedTripPhase.completed);
    // A companion's own history: both trips.
    expect((await store.travelHistory('alice', personId: 'cmp_sam')).length, 2);
    // Removing someone from a trip keeps their profile.
    await store.removeAssignment('alice', 'a2');
    expect(await store.companion('alice', 'cmp_sam'), isNotNull);
    expect((await store.participants('alice', 'next')).map((p) => p.name), ['QA Alice']);
    // Someone else's trip is refused.
    await expectLater(
      store.saveAssignment(
        TripAssignment(
          id: 'x',
          ownerId: 'alice',
          tripId: 'bobs',
          travelerId: 'trv_me',
          role: AssignmentRole.companion,
          createdAt: now,
        ),
      ),
      throwsA(isA<ProfileRecordException>()),
    );
  });

  test('trip checklist: add, scope to a person, complete, suggested items once, delete', () async {
    final item = await store.saveChecklistItem(
      ChecklistItem(
        id: 'c1',
        ownerId: 'alice',
        tripId: 'next',
        title: 'Book airport transfer',
        personKind: DocumentHolder.companion,
        personId: 'cmp_sam',
        createdAt: now,
      ),
    );
    expect(item.personId, 'cmp_sam');
    await store.setChecklistDone('alice', 'c1', done: true);
    expect((await store.checklist('alice', 'next')).single.done, isTrue);
    expect(await store.addSuggestedChecklist('alice', 'next'), TravelersStore.suggestedChecklist.length);
    expect(await store.addSuggestedChecklist('alice', 'next'), 0, reason: 'no duplicates');
    await expectLater(
      store.saveChecklistItem(ChecklistItem(id: 'c2', ownerId: 'alice', tripId: 'bobs', title: 'x', createdAt: now)),
      throwsA(isA<ProfileRecordException>()),
    );
    await store.deleteChecklistItem('alice', 'c1');
    expect((await store.checklist('alice', 'next')).any((i) => i.id == 'c1'), isFalse);
    expect(await store.checklist('bob', 'next'), isEmpty);
  });

  test('removing a person keeps their checklist items and requirements, for no one in particular', () async {
    await store.saveChecklistItem(
      ChecklistItem(
        id: 'c1',
        ownerId: 'alice',
        tripId: 'next',
        title: 'Book airport transfer',
        personKind: DocumentHolder.companion,
        personId: 'cmp_sam',
        createdAt: now,
      ),
    );
    await store.saveRequirement(
      DestinationRequirement(
        id: 'r1',
        ownerId: 'alice',
        countryIso: 'PT',
        title: 'Check visa rules',
        personKind: DocumentHolder.companion,
        personId: 'cmp_sam',
        createdAt: now,
      ),
    );
    await store.deleteCompanion('alice', 'cmp_sam');
    final item = (await store.checklist('alice', 'next')).single;
    expect(item.title, 'Book airport transfer');
    expect(item.personId, isNull);
    final req = (await store.requirements('alice')).single;
    expect(req.personId, isNull);
    // And they can be edited again (the old link used to block saving).
    await store.saveChecklistItem(
      ChecklistItem(id: 'c1', ownerId: 'alice', tripId: 'next', title: 'Book the transfer', createdAt: now),
    );
    expect((await store.checklist('alice', 'next')).single.title, 'Book the transfer');
  });

  test('destination requirements become checklist items once and stop being outstanding when done', () async {
    final req = await store.saveRequirement(
      DestinationRequirement(
        id: 'r1',
        ownerId: 'alice',
        countryIso: 'PT',
        title: 'Passport valid 3 months after departure',
        createdAt: now,
      ),
    );
    await expectLater(
      store.saveRequirement(
        DestinationRequirement(id: 'r2', ownerId: 'alice', countryIso: 'ZZ', title: 'x', createdAt: now),
      ),
      throwsA(isA<ProfileRecordException>()),
    );
    expect((await store.outstandingRequirements('alice', 'next', 'PT')).single.id, req.id);
    final item = await store.requirementToChecklist('alice', 'r1', 'next');
    final again = await store.requirementToChecklist('alice', 'r1', 'next');
    expect(again.id, item.id, reason: 'only once');
    await store.setChecklistDone('alice', item.id, done: true);
    expect(await store.outstandingRequirements('alice', 'next', 'PT'), isEmpty);
    expect(await store.requirements('bob'), isEmpty);
  });

  test('erasing the account removes checklists and requirements too', () async {
    await store.saveChecklistItem(
      ChecklistItem(id: 'c1', ownerId: 'alice', tripId: 'next', title: 'x', createdAt: now),
    );
    await store.saveRequirement(
      DestinationRequirement(id: 'r1', ownerId: 'alice', countryIso: 'PT', title: 'y', createdAt: now),
    );
    await store.eraseUserData('alice');
    expect(await db.query('profile_trip_checklist'), isEmpty);
    expect(await db.query('profile_destination_requirements'), isEmpty);
  });
}
