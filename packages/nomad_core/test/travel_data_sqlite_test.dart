import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('booking and planning records survive closing and reopening SQLite', () async {
    final directory = await Directory.systemTemp.createTemp('nomad-travel-');
    final path = '${directory.path}${Platform.pathSeparator}travel.db';
    var database = await databaseFactoryFfi.openDatabase(path);
    var store = await TravelDataStore.open(database);
    addTearDown(() async {
      store.dispose();
      if (database.isOpen) await database.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    const pack = TravelPack(
      id: 'pack-custom',
      name: 'Rome weekend',
      description: 'A short Rome trip.',
      destination: 'Rome',
      durationDays: 3,
      basePrice: 300,
      travelStyle: 'Culture',
      imageUrl: 'https://example.com/rome.jpg',
      status: TravelPackStatus.published,
    );
    final trip = TripPlan(
      id: 'trip-persistent',
      title: 'Rome holiday',
      departureCity: 'Tunis',
      destination: 'Rome',
      startDate: DateTime(2026, 11, 1),
      endDate: DateTime(2026, 11, 4),
      numberOfTravelers: 2,
      budget: 1200,
      status: TripPlanStatus.planned,
      travelPackId: 'pack-custom',
    );
    store.savePack(pack);
    store.saveTrip(trip);
    store.saveItineraryItem(
      trip.id,
      const ItineraryItem(
        id: 'item-persistent',
        title: 'Visit the Colosseum',
        itemType: ItineraryItemType.activity,
        location: 'Rome',
        description: 'Book tickets ahead.',
        estimatedCost: 45,
        sortOrder: 1,
        notes: 'Morning',
      ),
    );
    store.saveTransport(
      TransportReservation(
        id: 'transport-persistent',
        passengerName: 'Amina',
        departure: 'Tunis',
        arrival: 'Rome',
        departureDate: DateTime(2026, 11, 1, 8),
        arrivalDate: DateTime(2026, 11, 1, 10),
        transportType: 'Flight',
        bookingReference: 'FL-123',
        totalPrice: 250,
        tripPlanId: trip.id,
      ),
    );
    store.saveAirbnb(
      AirbnbReservation(
        id: 'stay-persistent',
        propertyName: 'Rome apartment',
        location: 'Rome',
        checkIn: DateTime(2026, 11, 1),
        checkOut: DateTime(2026, 11, 4),
        numberOfGuests: 2,
        numberOfRooms: 1,
        pricePerNight: 100,
        bookingReference: 'AB-123',
        tripPlanId: trip.id,
      ),
    );
    await store.flush();
    store.dispose();
    await database.close();

    database = await databaseFactoryFfi.openDatabase(path);
    store = await TravelDataStore.open(database);

    final restoredPack = store.travelPacks.singleWhere((value) => value.id == pack.id);
    expect(restoredPack.name, pack.name);
    expect(restoredPack.imageUrl, pack.imageUrl);
    expect(restoredPack.status, pack.status);
    expect(store.transportReservations.single.id, 'transport-persistent');
    expect(store.airbnbReservations.single.totalPrice, 300);
    final restoredTrip = store.tripPlans.single;
    expect(restoredTrip.status, TripPlanStatus.planned);
    expect(restoredTrip.travelPackId, pack.id);
    expect(restoredTrip.items.single.title, 'Visit the Colosseum');
    expect(restoredTrip.items.single.notes, 'Morning');
  });

  test('deletions clear dependent records and sample packs are seeded only once', () async {
    final directory = await Directory.systemTemp.createTemp('nomad-travel-seed-');
    final path = '${directory.path}${Platform.pathSeparator}travel.db';
    var database = await databaseFactoryFfi.openDatabase(path);
    var store = await TravelDataStore.open(database);
    addTearDown(() async {
      store.dispose();
      if (database.isOpen) await database.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    expect(store.travelPacks, hasLength(2));
    final trip = TripPlan(
      id: 'trip-delete',
      title: 'Porto trip',
      departureCity: 'Lisbon',
      destination: 'Porto',
      startDate: DateTime(2026, 11, 1),
      endDate: DateTime(2026, 11, 3),
      numberOfTravelers: 1,
      budget: 500,
      travelPackId: 'pack-porto',
    );
    store.saveTrip(trip);
    store.saveItineraryItem(
      trip.id,
      const ItineraryItem(id: 'item-delete', title: 'Museum', itemType: ItineraryItemType.activity, location: 'Porto'),
    );
    store.saveTransport(
      TransportReservation(
        id: 'transport-delete',
        passengerName: 'Amina',
        departure: 'Lisbon',
        arrival: 'Porto',
        departureDate: DateTime(2026, 11, 1),
        arrivalDate: DateTime(2026, 11, 1, 2),
        transportType: 'Train',
        bookingReference: 'TR-1',
        totalPrice: 50,
        tripPlanId: trip.id,
      ),
    );
    store.saveAirbnb(
      AirbnbReservation(
        id: 'stay-delete',
        propertyName: 'Porto flat',
        location: 'Porto',
        checkIn: DateTime(2026, 11, 1),
        checkOut: DateTime(2026, 11, 3),
        numberOfGuests: 1,
        numberOfRooms: 1,
        pricePerNight: 80,
        bookingReference: 'AB-1',
        tripPlanId: trip.id,
      ),
    );
    store.deletePack('pack-porto');
    await store.flush();
    expect(store.tripPlans.single.travelPackId, isNull);

    store.deleteTrip(trip.id);
    await store.flush();
    expect(store.transportReservations.single.tripPlanId, isNull);
    expect(store.airbnbReservations.single.tripPlanId, isNull);
    store.deleteTransport('transport-delete');
    store.deleteAirbnb('stay-delete');
    store.deletePack('pack-lisbon');
    await store.flush();
    store.dispose();
    await database.close();

    database = await databaseFactoryFfi.openDatabase(path);
    store = await TravelDataStore.open(database);
    expect(store.tripPlans, isEmpty);
    expect(store.transportReservations, isEmpty);
    expect(store.airbnbReservations, isEmpty);
    expect(store.travelPacks, isEmpty);
  });
}
