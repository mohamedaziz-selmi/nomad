import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';

void main() {
  test('the prototype starts with published packs and empty personal records', () {
    final store = TravelDataStore();

    expect(store.travelPacks.where((pack) => pack.status == TravelPackStatus.published), hasLength(2));
    expect(store.transportReservations, isEmpty);
    expect(store.airbnbReservations, isEmpty);
    expect(store.tripPlans, isEmpty);

    store.dispose();
  });

  test('trip plans and itinerary items can be created, updated and removed', () {
    final store = TravelDataStore();
    final trip = TripPlan(
      id: 'trip-1',
      title: 'Lisbon weekend',
      departureCity: 'Tunis',
      destination: 'Lisbon',
      startDate: DateTime(2026, 11, 1),
      endDate: DateTime(2026, 11, 4),
      numberOfTravelers: 2,
      budget: 800,
    );
    store.saveTrip(trip);
    store.saveItineraryItem(
      trip.id,
      const ItineraryItem(
        id: 'item-1',
        title: 'Old town walk',
        itemType: ItineraryItemType.activity,
        location: 'Alfama',
        estimatedCost: 30,
        sortOrder: 0,
      ),
    );

    expect(store.tripPlans.single.items.single.title, 'Old town walk');
    expect(store.estimatedTotalFor(store.tripPlans.single), 30);

    store.saveItineraryItem(
      trip.id,
      const ItineraryItem(
        id: 'item-1',
        title: 'Updated walk',
        itemType: ItineraryItemType.activity,
        location: 'Alfama',
        estimatedCost: 40,
      ),
    );
    expect(store.tripPlans.single.items, hasLength(1));
    expect(store.tripPlans.single.items.single.title, 'Updated walk');

    store.deleteItineraryItem(trip.id, 'item-1');
    expect(store.tripPlans.single.items, isEmpty);
    store.deleteTrip(trip.id);
    expect(store.tripPlans, isEmpty);

    store.dispose();
  });

  test('reservations link to trips and contribute to estimates until cancelled', () {
    final store = TravelDataStore();
    final trip = TripPlan(
      id: 'trip-1',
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
    store.saveTransport(
      TransportReservation(
        id: 'transport-1',
        passengerName: 'Amina',
        departure: 'Lisbon',
        arrival: 'Porto',
        departureDate: DateTime(2026, 11, 1, 9),
        arrivalDate: DateTime(2026, 11, 1, 12),
        transportType: 'Train',
        bookingReference: 'TR-123',
        totalPrice: 50,
        tripPlanId: trip.id,
      ),
    );
    store.saveAirbnb(
      AirbnbReservation(
        id: 'stay-1',
        propertyName: 'Riverside flat',
        location: 'Porto',
        checkIn: DateTime(2026, 11, 1),
        checkOut: DateTime(2026, 11, 3),
        numberOfGuests: 1,
        numberOfRooms: 1,
        pricePerNight: 80,
        bookingReference: 'AB-123',
        tripPlanId: trip.id,
      ),
    );
    store.saveItineraryItem(
      trip.id,
      const ItineraryItem(
        id: 'item-1',
        title: 'Museum',
        itemType: ItineraryItemType.activity,
        location: 'Porto',
        estimatedCost: 20,
      ),
    );

    expect(store.airbnbReservations.single.totalPrice, 160);
    expect(store.estimatedTotalFor(store.tripPlans.single), 230);

    store.deletePack('pack-porto');
    expect(store.tripPlans.single.travelPackId, isNull);

    store.deleteTrip(trip.id);
    expect(store.tripPlans, isEmpty);
    expect(store.transportReservations.single.tripPlanId, isNull);
    expect(store.airbnbReservations.single.tripPlanId, isNull);

    store.dispose();
  });

  test('reservation and pack records can be updated and deleted', () {
    final store = TravelDataStore();
    const pack = TravelPack(
      id: 'pack-test',
      name: 'Test',
      description: 'Test pack',
      destination: 'Test city',
      durationDays: 2,
      basePrice: 100,
      travelStyle: 'City',
    );
    store.savePack(pack);
    store.savePack(
      const TravelPack(
        id: 'pack-test',
        name: 'Updated',
        description: 'Updated pack',
        destination: 'Test city',
        durationDays: 3,
        basePrice: 150,
        travelStyle: 'Culture',
        status: TravelPackStatus.published,
      ),
    );
    expect(store.travelPacks.where((value) => value.id == 'pack-test').single.name, 'Updated');
    store.deletePack('pack-test');
    expect(store.travelPacks.any((value) => value.id == 'pack-test'), isFalse);

    final transport = TransportReservation(
      id: 'transport-test',
      passengerName: 'Amina',
      departure: 'Tunis',
      arrival: 'Rome',
      departureDate: DateTime(2026, 11, 1, 8),
      arrivalDate: DateTime(2026, 11, 1, 10),
      transportType: 'Flight',
      bookingReference: 'FL-1',
      totalPrice: 90,
    );
    store.saveTransport(transport);
    store.deleteTransport(transport.id);
    expect(store.transportReservations, isEmpty);

    final stay = AirbnbReservation(
      id: 'stay-test',
      propertyName: 'Test flat',
      location: 'Rome',
      checkIn: DateTime(2026, 11, 1),
      checkOut: DateTime(2026, 11, 2),
      numberOfGuests: 1,
      numberOfRooms: 1,
      pricePerNight: 75,
      bookingReference: 'AB-1',
    );
    store.saveAirbnb(stay);
    store.deleteAirbnb(stay.id);
    expect(store.airbnbReservations, isEmpty);

    store.dispose();
  });
}
