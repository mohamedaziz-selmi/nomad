import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';

void main() {
  late Directory dir;
  late TravelDataStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nomad_photos_test');
    store = TravelDataStore(photoDirectory: dir.path);
  });

  tearDown(() {
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  TripPlan trip(String photoPath) => TripPlan(
    id: 'trip-1',
    title: 'Lisbon weekend',
    departureCity: 'Porto',
    destination: 'Lisbon',
    startDate: DateTime(2026, 5, 1),
    endDate: DateTime(2026, 5, 3),
    numberOfTravelers: 2,
    budget: 500,
    photoPath: photoPath,
  );

  AirbnbReservation stay(String photoPath) => AirbnbReservation(
    id: 'stay-1',
    propertyName: 'Alfama loft',
    location: 'Lisbon',
    checkIn: DateTime(2026, 5, 1),
    checkOut: DateTime(2026, 5, 3),
    numberOfGuests: 2,
    numberOfRooms: 1,
    pricePerNight: 90,
    bookingReference: 'AB12',
    photoPath: photoPath,
  );

  test('a kept photo is written next to the store and survives copyWith', () {
    final path = store.keepPhoto([1, 2, 3]);
    expect(File(path).readAsBytesSync(), [1, 2, 3]);

    store.saveTrip(trip(path));
    store.saveAirbnb(stay(path));
    expect(store.tripPlans.single.copyWith(paymentStatus: PaymentStatus.paid).photoPath, path);
    expect(store.airbnbReservations.single.copyWith(status: ReservationStatus.cancelled).photoPath, path);
  });

  test('a replaced or deleted photo is removed once nothing uses it', () {
    final first = store.keepPhoto([1]);
    store.saveTrip(trip(first));
    final second = store.keepPhoto([2]);
    store.saveTrip(trip(second));
    expect(File(first).existsSync(), isFalse);

    final stayPhoto = store.keepPhoto([3]);
    store.saveAirbnb(stay(stayPhoto));
    store.deleteAirbnb('stay-1');
    expect(File(stayPhoto).existsSync(), isFalse);

    store.deleteTrip('trip-1');
    expect(File(second).existsSync(), isFalse);
  });

  test('a photo outside the photo folder is never deleted', () {
    final outside = File('${Directory.systemTemp.path}/nomad_not_ours.jpg')..writeAsBytesSync([9]);
    addTearDown(() => outside.existsSync() ? outside.deleteSync() : null);
    store.discardPhoto(outside.path);
    expect(outside.existsSync(), isTrue);
  });
}
