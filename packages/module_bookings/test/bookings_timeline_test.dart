import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/bookings_timeline.dart';
import 'package:nomad_core/nomad_core.dart';

void main() {
  final from = DateTime(2026, 11, 1);
  final to = DateTime(2027, 3, 1);

  TripPlan trip({
    String id = 't1',
    TripPlanStatus status = TripPlanStatus.planned,
    List<ItineraryItem> items = const [],
    DateTime? start,
  }) => TripPlan(
    id: id,
    title: 'Lisbon city break',
    departureCity: 'Tunis',
    destination: 'Lisbon, Portugal',
    startDate: start ?? DateTime(2026, 11, 16),
    endDate: (start ?? DateTime(2026, 11, 16)).add(const Duration(days: 3)),
    numberOfTravelers: 1,
    budget: 420,
    status: status,
    items: items,
  );

  TransportReservation flight({String id = 'f1', ReservationStatus status = ReservationStatus.confirmed}) =>
      TransportReservation(
        id: id,
        passengerName: 'QA Synthetic Traveler',
        departure: 'Tunis',
        arrival: 'Lisbon, Portugal',
        departureDate: DateTime(2026, 11, 16, 7, 40),
        arrivalDate: DateTime(2026, 11, 16, 10, 20),
        transportType: 'Flight',
        bookingReference: 'QA0001',
        totalPrice: 120,
        companyName: 'Sample Air',
        seatNumber: '14C',
        status: status,
      );

  test('a trip is one all-day span over its days, placed in its city', () {
    final store = TravelDataStore()..saveTrip(trip());
    final e = BookingsTimeline.entriesFor(store, from, to).single;
    expect(e.id, 'bookings:trip:t1');
    expect(e.allDay, isTrue);
    expect(e.start, DateTime(2026, 11, 16));
    expect(e.end, DateTime(2026, 11, 20), reason: 'ends at midnight after its last day (19 Nov)');
    expect(e.place, 'Lisbon');
    expect(e.subtitle, 'Tunis → Lisbon, Portugal');
    expect(e.status, TimelineStatus.confirmed);
    expect(e.deepLink, '/bookings');
  });

  test('a draft trip is tentative and a cancelled one is cancelled', () {
    final store = TravelDataStore()
      ..saveTrip(trip(id: 'd', status: TripPlanStatus.draft))
      ..saveTrip(trip(id: 'c', status: TripPlanStatus.cancelled));
    final byId = {for (final e in BookingsTimeline.entriesFor(store, from, to)) e.id: e.status};
    expect(byId['bookings:trip:d'], TimelineStatus.tentative);
    expect(byId['bookings:trip:c'], TimelineStatus.cancelled);
  });

  test('transport keeps its times, its kind and its arrival city', () {
    final store = TravelDataStore()
      ..saveTransport(flight())
      ..saveTransport(flight(id: 'p', status: ReservationStatus.pending))
      ..saveTransport(flight(id: 'x', status: ReservationStatus.cancelled));
    final entries = {for (final e in BookingsTimeline.entriesFor(store, from, to)) e.id: e};
    final e = entries['bookings:transport:f1']!;
    expect(e.title, 'Tunis → Lisbon, Portugal');
    expect(e.subtitle, 'Flight · Sample Air · seat 14C');
    expect(e.start, DateTime(2026, 11, 16, 7, 40));
    expect(e.end, DateTime(2026, 11, 16, 10, 20));
    expect(e.allDay, isFalse);
    expect(e.domainLabel, 'Bookings · Flight');
    expect(e.place, 'Lisbon');
    expect(entries['bookings:transport:p']!.status, TimelineStatus.tentative);
    expect(entries['bookings:transport:x']!.status, TimelineStatus.cancelled);
  });

  test('a stay covers check-in to check-out day and counts its nights', () {
    final store = TravelDataStore()
      ..saveAirbnb(
        AirbnbReservation(
          id: 's1',
          propertyName: 'Casa QA',
          location: 'Lisbon, Portugal',
          checkIn: DateTime(2026, 11, 16),
          checkOut: DateTime(2026, 11, 19),
          numberOfGuests: 1,
          numberOfRooms: 1,
          pricePerNight: 80,
          bookingReference: 'QASTAY',
        ),
      );
    final e = BookingsTimeline.entriesFor(store, from, to).single;
    expect(e.title, 'Casa QA');
    expect(e.subtitle, 'Lisbon, Portugal · 3 nights');
    expect(e.start, DateTime(2026, 11, 16));
    expect(e.end, DateTime(2026, 11, 20));
    expect(e.allDay, isTrue);
  });

  test('dated itinerary items appear, unless they are a booked reservation or undated', () {
    final store = TravelDataStore()
      ..saveTransport(flight())
      ..saveTrip(
        trip(
          items: [
            ItineraryItem(
              id: 'walk',
              title: 'Alfama walk',
              itemType: ItineraryItemType.activity,
              location: 'Alfama, Lisbon',
              scheduledStart: DateTime(2026, 11, 17, 10),
              scheduledEnd: DateTime(2026, 11, 17, 12),
            ),
            ItineraryItem(
              id: 'booked',
              title: 'Flight to Lisbon',
              itemType: ItineraryItemType.transport,
              location: 'Tunis',
              scheduledStart: DateTime(2026, 11, 16, 7, 40),
              reservationId: 'f1',
            ),
            const ItineraryItem(id: 'someday', title: 'Fado night', itemType: ItineraryItemType.activity, location: ''),
          ],
        ),
      );
    final ids = BookingsTimeline.entriesFor(store, from, to).map((e) => e.id).toSet();
    expect(ids, {'bookings:trip:t1', 'bookings:item:t1:walk', 'bookings:transport:f1'});
    final walk = BookingsTimeline.entriesFor(store, from, to).firstWhere((e) => e.id == 'bookings:item:t1:walk');
    expect(walk.subtitle, 'Lisbon city break · Alfama, Lisbon');
    expect(walk.place, 'Alfama');
  });

  test('records outside the window are left out', () {
    final store = TravelDataStore()..saveTrip(trip(start: DateTime(2027, 6, 1)));
    expect(BookingsTimeline.entriesFor(store, from, to), isEmpty);
  });

  test("another account's trip is not on the line", () {
    var owner = 'qa-b';
    final store = TravelDataStore()..currentOwner = () => owner;
    store.saveTrip(trip());
    owner = 'qa-a';
    expect(BookingsTimeline.entriesFor(store, from, to), isEmpty);
    owner = 'qa-b';
    expect(BookingsTimeline.entriesFor(store, from, to), hasLength(1));
  });

  test('the stream emits again when a booking is saved', () async {
    final store = TravelDataStore();
    final seen = <int>[];
    final sub = BookingsTimeline(store).entriesBetween(from, to).listen((list) => seen.add(list.length));
    await pumpEventQueue();
    store.saveTransport(flight());
    await pumpEventQueue();
    expect(seen, [0, 1]);
    await sub.cancel();
  });
}
