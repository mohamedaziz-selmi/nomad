import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<(Database, Directory)> _openTemp() async {
  final directory = await Directory.systemTemp.createTemp('nomad-travel-migration-');
  final database = await databaseFactoryFfi.openDatabase('${directory.path}${Platform.pathSeparator}travel.db');
  addTearDown(() async {
    if (database.isOpen) await database.close();
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  return (database, directory);
}

void main() {
  setUpAll(sqfliteFfiInit);

  test('a database from before currencies and payments upgrades in place', () async {
    final (database, _) = await _openTemp();
    // The original transport table and one row saved by the earlier build.
    await database.execute('''
      CREATE TABLE bookings_transport_reservations (
        id TEXT PRIMARY KEY, passenger_name TEXT NOT NULL, departure TEXT NOT NULL,
        arrival TEXT NOT NULL, departure_date INTEGER NOT NULL, arrival_date INTEGER NOT NULL,
        transport_type TEXT NOT NULL, transport_id TEXT NOT NULL, company_name TEXT NOT NULL,
        seat_number TEXT NOT NULL, booking_reference TEXT NOT NULL, total_price REAL NOT NULL,
        reservation_date INTEGER, confirmation_code TEXT NOT NULL, status TEXT NOT NULL,
        trip_plan_id TEXT
      )
    ''');
    await database.insert('bookings_transport_reservations', {
      'id': 'old',
      'passenger_name': 'Amina',
      'departure': 'Tunis',
      'arrival': 'Rome',
      'departure_date': DateTime(2026, 1, 1).microsecondsSinceEpoch,
      'arrival_date': DateTime(2026, 1, 1, 2).microsecondsSinceEpoch,
      'transport_type': 'Flight',
      'transport_id': '',
      'company_name': '',
      'seat_number': '',
      'booking_reference': 'OLD-1',
      'total_price': 90.0,
      'confirmation_code': '',
      'status': 'confirmed',
    });

    final store = await TravelDataStore.open(database);
    addTearDown(store.dispose);
    final old = store.transportReservations.single;
    expect(old.bookingReference, 'OLD-1');
    expect(old.currency, defaultCurrencyCode);
    expect(old.paymentStatus, PaymentStatus.unpaid);
    expect(old.emailStatus, EmailDeliveryStatus.notSent);
    expect(old.departureLatitude, isNull);

    // Opening again must not try to add the columns twice.
    final again = await TravelDataStore.open(database);
    addTearDown(again.dispose);
    expect(again.transportReservations.single.id, 'old');
  });

  test('new booking fields survive saving, reopening and detaching a trip', () async {
    final (database, _) = await _openTemp();
    var store = await TravelDataStore.open(database);
    store
      ..saveTrip(
        TripPlan(
          id: 'trip',
          title: 'Rome',
          departureCity: 'Tunis',
          destination: 'Rome',
          startDate: DateTime(2026, 11, 1),
          endDate: DateTime(2026, 11, 4),
          numberOfTravelers: 2,
          budget: 1200,
          currency: 'EUR',
          createdAt: DateTime(2026, 10, 1),
        ),
      )
      ..saveTransport(
        TransportReservation(
          id: 'flight',
          passengerName: 'Amina',
          departure: 'Tunis',
          arrival: 'Rome',
          departureDate: DateTime(2026, 11, 1, 8),
          arrivalDate: DateTime(2026, 11, 1, 10),
          transportType: 'Flight',
          bookingReference: 'FL-1',
          totalPrice: 150,
          tripPlanId: 'trip',
          currency: 'EUR',
          paymentStatus: PaymentStatus.paid,
          paymentReference: 'pi_123',
          emailStatus: EmailDeliveryStatus.sent,
          departureLatitude: 36.85,
          departureLongitude: 10.23,
          arrivalLatitude: 41.8,
          arrivalLongitude: 12.25,
        ),
      )
      ..saveAirbnb(
        AirbnbReservation(
          id: 'stay',
          propertyName: 'Trastevere flat',
          location: 'Rome',
          checkIn: DateTime(2026, 11, 1),
          checkOut: DateTime(2026, 11, 4),
          numberOfGuests: 2,
          numberOfRooms: 1,
          pricePerNight: 90,
          bookingReference: 'AB-1',
          tripPlanId: 'trip',
          paymentStatus: PaymentStatus.pending,
          latitude: 41.88,
          longitude: 12.47,
        ),
      )
      ..savePack(
        TravelPack(
          id: 'pack',
          name: 'Rome',
          description: 'Rome',
          destination: 'Rome',
          durationDays: 3,
          basePrice: 300,
          travelStyle: 'City',
          status: TravelPackStatus.published,
          currency: 'EUR',
          validFrom: DateTime(2026, 1, 1),
          validUntil: DateTime(2026, 12, 31),
          includesTransport: true,
          createdAt: DateTime(2025, 12, 1),
        ),
      )
      ..deleteTrip('trip');
    await store.flush();
    store.dispose();

    store = await TravelDataStore.open(database);
    addTearDown(store.dispose);
    final flight = store.transportReservations.single;
    expect(flight.tripPlanId, isNull);
    expect(flight.currency, 'EUR');
    expect(flight.paymentStatus, PaymentStatus.paid);
    expect(flight.paymentReference, 'pi_123');
    expect(flight.emailStatus, EmailDeliveryStatus.sent);
    expect((flight.departureLatitude, flight.arrivalLongitude), (36.85, 12.25));
    final stay = store.airbnbReservations.single;
    expect(stay.tripPlanId, isNull);
    expect(stay.paymentStatus, PaymentStatus.pending);
    expect((stay.latitude, stay.longitude), (41.88, 12.47));
    final pack = store.travelPacks.singleWhere((value) => value.id == 'pack');
    expect(pack.currency, 'EUR');
    expect(pack.validUntil, DateTime(2026, 12, 31));
    expect((pack.includesTransport, pack.includesAccommodation), (true, false));
    expect(pack.createdAt, DateTime(2025, 12, 1));
    expect(pack.isAvailableOn(DateTime(2026, 6, 1)), isTrue);
    expect(pack.isAvailableOn(DateTime(2027, 1, 1)), isFalse);
  });

  test('refresh reloads from disk and reports a failed read', () async {
    final (database, _) = await _openTemp();
    final store = await TravelDataStore.open(database);
    addTearDown(store.dispose);
    expect(store.loadState, TravelDataLoadState.ready);

    await database.insert('bookings_trip_plans', {
      'id': 'from-elsewhere',
      'title': 'Added outside the store',
      'departure_city': 'Tunis',
      'destination': 'Rome',
      'start_date': DateTime(2026, 1, 1).microsecondsSinceEpoch,
      'end_date': DateTime(2026, 1, 2).microsecondsSinceEpoch,
      'number_of_travelers': 1,
      'budget': 100.0,
      'status': 'draft',
    });
    final states = <TravelDataLoadState>[];
    store.addListener(() => states.add(store.loadState));
    await store.refresh();
    expect(states, [TravelDataLoadState.loading, TravelDataLoadState.ready]);
    expect(store.tripPlans.single.title, 'Added outside the store');

    await database.execute('DROP TABLE bookings_trip_plans');
    await store.refresh();
    expect(store.loadState, TravelDataLoadState.error);
    expect(store.loadError, isNotNull);
    expect(store.tripPlans, hasLength(1), reason: 'the last good data stays visible');
  });

  test('verified payment links survive reopening', () async {
    final (database, _) = await _openTemp();
    var store = await TravelDataStore.open(database);
    store
      ..saveTrip(
        TripPlan(
          id: 'trip',
          title: 'Lisbon',
          departureCity: 'Tunis',
          destination: 'Lisbon',
          startDate: DateTime(2027, 4, 1),
          endDate: DateTime(2027, 4, 4),
          numberOfTravelers: 3,
          budget: 1260,
          travelPackId: 'pack-lisbon',
          paymentStatus: PaymentStatus.partiallyRefunded,
          paymentReference: 'pi_trip',
          paymentId: 'pay_trip',
        ),
      )
      ..saveAirbnb(
        AirbnbReservation(
          id: 'stay',
          propertyName: 'Casa',
          location: 'Lisbon',
          checkIn: DateTime(2027, 4, 1),
          checkOut: DateTime(2027, 4, 4),
          numberOfGuests: 2,
          numberOfRooms: 1,
          pricePerNight: 80,
          bookingReference: 'NMD-1',
          offerId: 'stay-1',
          paymentId: 'pay_stay',
          paymentStatus: PaymentStatus.processing,
        ),
      )
      ..saveTransport(
        TransportReservation(
          id: 'flight',
          passengerName: 'Amina',
          departure: 'Tunis',
          arrival: 'Rome',
          departureDate: DateTime(2027, 3, 15, 9),
          arrivalDate: DateTime(2027, 3, 15, 10),
          transportType: 'Flight',
          transportId: 'tr-1',
          bookingReference: 'NMD-2',
          totalPrice: 95,
          paymentId: 'pay_flight',
          paymentStatus: PaymentStatus.cancelled,
        ),
      );
    await store.flush();
    store.dispose();

    store = await TravelDataStore.open(database);
    addTearDown(store.dispose);
    final trip = store.tripPlans.single;
    expect(
      (trip.paymentStatus, trip.paymentReference, trip.paymentId),
      (PaymentStatus.partiallyRefunded, 'pi_trip', 'pay_trip'),
    );
    final stay = store.airbnbReservations.single;
    expect((stay.offerId, stay.paymentId, stay.paymentStatus), ('stay-1', 'pay_stay', PaymentStatus.processing));
    final flight = store.transportReservations.single;
    expect((flight.hasOffer, flight.paymentId, flight.paymentStatus), (true, 'pay_flight', PaymentStatus.cancelled));
  });

  test('trip and pack places survive reopening; built-in packs get theirs once', () async {
    final (database, _) = await _openTemp();
    var store = await TravelDataStore.open(database);
    // An older install: the Lisbon pack was saved before packs had a place.
    await database.update('bookings_travel_packs', {'latitude': null, 'longitude': null}, where: "id = 'pack-lisbon'");
    store
      ..saveTrip(
        TripPlan(
          id: 'trip',
          title: 'Rome',
          departureCity: 'Tunis',
          destination: 'Rome',
          startDate: DateTime(2027, 3, 1),
          endDate: DateTime(2027, 3, 4),
          numberOfTravelers: 1,
          budget: 500,
          destinationLatitude: 41.9028,
          destinationLongitude: 12.4964,
        ),
      )
      ..savePack(
        const TravelPack(
          id: 'pack-sousse',
          name: 'Sousse',
          description: 'Beach',
          destination: 'Sousse',
          durationDays: 7,
          basePrice: 900,
          travelStyle: 'Beach',
          latitude: 35.8256,
          longitude: 10.6084,
        ),
      );
    await store.flush();
    store.dispose();

    store = await TravelDataStore.open(database);
    addTearDown(store.dispose);
    final trip = store.tripPlans.single;
    expect((trip.destinationLatitude, trip.destinationLongitude), (41.9028, 12.4964));
    expect(trip.copyWith(paymentStatus: PaymentStatus.paid).destinationLatitude, 41.9028);
    final packs = {for (final p in store.travelPacks) p.id: p};
    expect((packs['pack-sousse']!.latitude, packs['pack-sousse']!.longitude), (35.8256, 10.6084));
    expect((packs['pack-lisbon']!.latitude, packs['pack-lisbon']!.longitude), (38.7223, -9.1393));
  });

  test('currency and coordinate validation', () {
    expect(isValidCurrencyCode('EUR'), isTrue);
    expect(isValidCurrencyCode('eur'), isFalse);
    expect(isValidCurrencyCode('EURO'), isFalse);
    expect(isValidLatitude(null), isTrue);
    expect(isValidLatitude(91), isFalse);
    expect(isValidLongitude(-180), isTrue);
    expect(isValidLongitude(180.5), isFalse);
  });
}
