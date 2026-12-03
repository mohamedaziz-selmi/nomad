import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 8, 12);

  TripPlan trip(String id, String owner, DateTime start) => TripPlan(
    id: id,
    title: 'QA $id',
    departureCity: 'Tunis',
    destination: 'Lisbon, Portugal',
    startDate: start,
    endDate: start.add(const Duration(days: 5)),
    numberOfTravelers: 2,
    budget: 1000,
    status: TripPlanStatus.planned,
    ownerId: owner,
  );

  test('the summary reads naturally', () {
    TripAssignment a(int i) =>
        TripAssignment(id: 'a$i', ownerId: 'o', tripId: 't', role: AssignmentRole.companion, createdAt: now);
    String summary(int added, int already) =>
        BulkAssignment(added: [for (var i = 0; i < added; i++) a(i)], alreadyOnTrip: already).summary;
    expect(summary(4, 1), 'Added 4 people, 1 was already on the trip.');
    expect(summary(1, 2), 'Added 1 person, 2 were already on the trip.');
    expect(summary(3, 0), 'Added 3 people.');
    expect(summary(0, 5), 'Everyone is already on this trip.');
    expect(summary(0, 0), 'There is no one to add yet.');
  });

  group('store', () {
    late Database db;
    late Directory files;
    late TravelersStore store;
    late TravelDataStore bookings;

    Future<void> traveler(String id, String name, {String owner = 'alice', bool primary = false}) => store.saveTraveler(
      Traveler(id: id, ownerId: owner, fullName: name, primary: primary, createdAt: now, updatedAt: now),
    );
    Future<void> companion(String id, String name, {String owner = 'alice'}) => store.saveCompanion(
      Companion(
        id: id,
        ownerId: owner,
        fullName: name,
        relationship: CompanionRelationship.friend,
        createdAt: now,
        updatedAt: now,
      ),
    );

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      files = await Directory.systemTemp.createTemp('nomad_bulk_test');
      bookings = TravelDataStore()
        ..saveTrip(trip('next', 'alice', DateTime(2027, 2, 1)))
        ..saveTrip(trip('bobs', 'bob', DateTime(2027, 3, 1)));
      store = await TravelersStore.open(
        db,
        cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 5)),
        fileDirectory: files.path,
        clock: () => now,
        tripAccess: TravelDataTripAccess(bookings),
      );
      await traveler('trv_me', 'QA Alice', primary: true);
      await traveler('trv_kid', 'QA Kid');
      await traveler('trv_gran', 'QA Gran');
      await companion('cmp_sam', 'QA Sam');
      await companion('cmp_lea', 'QA Lea');
      await traveler('trv_bob', 'QA Bob', owner: 'bob');
    });
    tearDown(() async {
      await db.close();
      if (files.existsSync()) await files.delete(recursive: true);
    });

    Future<Map<String, AssignmentRole>> roles() async => {
      for (final p in await store.participants('alice', 'next')) p.personId: p.assignment.role,
    };

    test('adds every traveler and companion; the primary traveler leads', () async {
      var notified = 0;
      store.addListener(() => notified++);
      final result = await store.addEveryoneToTrip('alice', 'next');
      expect(result.added, hasLength(5));
      expect(result.alreadyOnTrip, 0);
      expect(result.summary, 'Added 5 people.');
      expect(notified, 1, reason: 'one change, one refresh');
      expect(await roles(), {
        'trv_me': AssignmentRole.primaryTraveler,
        'trv_kid': AssignmentRole.companion,
        'trv_gran': AssignmentRole.companion,
        'cmp_sam': AssignmentRole.companion,
        'cmp_lea': AssignmentRole.companion,
      });
      expect(await store.participants('bob', 'bobs'), isEmpty, reason: 'only this account, only this trip');
      expect((await store.participants('alice', 'next')).any((p) => p.personId == 'trv_bob'), isFalse);
    });

    test('no duplicates; the existing organizer and primary traveler are respected', () async {
      await store.saveAssignment(
        TripAssignment(
          id: 'a1',
          ownerId: 'alice',
          tripId: 'next',
          travelerId: 'trv_kid',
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
          role: AssignmentRole.organizer,
          createdAt: now,
        ),
      );
      final result = await store.addEveryoneToTrip('alice', 'next');
      expect(result.added, hasLength(3));
      expect(result.alreadyOnTrip, 2);
      expect(result.summary, 'Added 3 people, 2 were already on the trip.');
      final after = await roles();
      expect(after['trv_kid'], AssignmentRole.primaryTraveler, reason: 'the trip already had one');
      expect(after['trv_me'], AssignmentRole.companion, reason: 'so the account’s primary is a companion here');
      expect(after['cmp_sam'], AssignmentRole.organizer);
      expect(after.values.where((r) => r == AssignmentRole.primaryTraveler), hasLength(1));
      expect(after.values.where((r) => r == AssignmentRole.organizer), hasLength(1));
      expect(await store.assignments('alice', tripId: 'next'), hasLength(5));

      final again = await store.addEveryoneToTrip('alice', 'next');
      expect(again.added, isEmpty);
      expect(again.summary, 'Everyone is already on this trip.');
      expect(await store.assignments('alice', tripId: 'next'), hasLength(5));
    });

    test('undo removes exactly what was added', () async {
      await store.saveAssignment(
        TripAssignment(
          id: 'a1',
          ownerId: 'alice',
          tripId: 'next',
          travelerId: 'trv_gran',
          role: AssignmentRole.guardian,
          createdAt: now,
        ),
      );
      final result = await store.addEveryoneToTrip('alice', 'next');
      expect(result.summary, 'Added 4 people, 1 was already on the trip.');
      await store.removeAssignments('bob', result.added.map((a) => a.id));
      expect(await store.assignments('alice', tripId: 'next'), hasLength(5), reason: 'another account can’t undo it');
      await store.removeAssignments('alice', result.added.map((a) => a.id));
      expect((await store.assignments('alice', tripId: 'next')).map((a) => a.id), ['a1']);
    });

    test('only on a trip that belongs to the account', () async {
      await expectLater(store.addEveryoneToTrip('alice', 'bobs'), throwsA(isA<ProfileRecordException>()));
      await expectLater(store.addEveryoneToTrip('alice', 'nope'), throwsA(isA<ProfileRecordException>()));
      expect(await db.query('profile_trip_assignments'), isEmpty);
    });

    test('all or nothing: a failure part-way adds no one', () async {
      // The second insert fails (trigger), so the first must be rolled back.
      await db.execute('''CREATE TRIGGER qa_fail BEFORE INSERT ON profile_trip_assignments
        WHEN NEW.traveler_id = 'trv_kid' BEGIN SELECT RAISE(ABORT, 'qa'); END''');
      await expectLater(store.addEveryoneToTrip('alice', 'next'), throwsA(anything));
      expect(await db.query('profile_trip_assignments'), isEmpty);
      await db.execute('DROP TRIGGER qa_fail');
    });
  });

  testWidgets('"Add everyone" on the trip screen, with a summary and Undo', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 3000 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const owner = LocalAccounts.offlineId;
    final accounts = LocalAccounts.inMemory(MemoryKeyValueStore());
    await accounts.continueOffline();
    late Database db;
    late Directory files;
    late TravelersStore store;
    final today = DateTime.now();
    await tester.runAsync(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      files = await Directory.systemTemp.createTemp('nomad_bulk_widget');
      final bookings = TravelDataStore()..saveTrip(trip('next', owner, today.add(const Duration(days: 30))));
      store = await TravelersStore.open(
        db,
        cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 7)),
        fileDirectory: files.path,
        tripAccess: TravelDataTripAccess(bookings),
      );
      for (final (id, name) in [('trv_me', 'QA Alice'), ('trv_kid', 'QA Kid')]) {
        await store.saveTraveler(Traveler(id: id, ownerId: owner, fullName: name, createdAt: today, updatedAt: today));
      }
      await store.saveCompanion(
        Companion(
          id: 'cmp_sam',
          ownerId: owner,
          fullName: 'QA Sam',
          relationship: CompanionRelationship.friend,
          createdAt: today,
          updatedAt: today,
        ),
      );
      await store.saveAssignment(
        TripAssignment(
          id: 'a1',
          ownerId: owner,
          tripId: 'next',
          companionId: 'cmp_sam',
          role: AssignmentRole.companion,
          createdAt: today,
        ),
      );
    });
    Future<void> settle() async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pump(const Duration(milliseconds: 400));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: TripDetailScreen(store: store, accounts: accounts, ownerId: owner, tripId: 'next'),
      ),
    );
    await settle();
    expect(find.text('TRAVELERS (1)'), findsOneWidget);
    final button = find.widgetWithText(NomadButton, 'Add everyone');
    expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    await tester.tap(button);
    await settle();
    expect(find.text('Added 2 people, 1 was already on the trip.'), findsOneWidget);
    expect(find.text('TRAVELERS (3)'), findsOneWidget);
    expect(find.text('Primary traveler · tap for their documents'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await settle();
    expect(find.text('TRAVELERS (1)'), findsOneWidget);
    expect(find.text('Removed the 2 people just added.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      await db.close();
      await files.delete(recursive: true);
    });
  });
}
