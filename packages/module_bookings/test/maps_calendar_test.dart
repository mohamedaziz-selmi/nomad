import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:module_bookings/src/calendar/bookings_calendar.dart';
import 'package:module_bookings/src/maps/booking_maps.dart';
import 'package:module_bookings/src/reservation_pages.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

Widget _app(TravelDataStore store, Widget page) => TravelDataScope(
  store: store,
  child: MaterialApp(theme: NomadTheme.light(), home: page),
);

Finder _input(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
  matching: find.byType(TextField),
);

TransportReservation _flight({ReservationStatus status = ReservationStatus.confirmed}) => TransportReservation(
  id: 'flight-1',
  passengerName: 'Amina',
  departure: 'Tunis',
  arrival: 'Montreal',
  departureDate: DateTime(2026, 12, 9, 22, 30),
  arrivalDate: DateTime(2026, 12, 10, 7, 15),
  transportType: 'Flight',
  bookingReference: 'NMD-1',
  totalPrice: 900,
  status: status,
);

AirbnbReservation _stay() => AirbnbReservation(
  id: 'stay-1',
  propertyName: 'Old Port loft',
  location: 'Montreal',
  checkIn: DateTime(2026, 12, 10),
  checkOut: DateTime(2026, 12, 13),
  numberOfGuests: 2,
  numberOfRooms: 1,
  pricePerNight: 120,
  bookingReference: 'NMD-2',
);

TripPlan _trip({TripPlanStatus status = TripPlanStatus.planned}) => TripPlan(
  id: 'trip-1',
  title: 'Winter in Canada',
  departureCity: 'Tunis',
  destination: 'Montreal',
  startDate: DateTime(2026, 12, 9),
  endDate: DateTime(2026, 12, 14),
  numberOfTravelers: 2,
  budget: 3000,
  status: status,
);

void main() {
  late TravelDataStore store;

  setUp(() => store = TravelDataStore());
  tearDown(() {
    store.dispose();
    BookingMaps.search = searchPlaces;
  });

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  test('MapTiler search results: name and [longitude, latitude] center', () {
    const answer = '''
{"type":"FeatureCollection","features":[
  {"place_name":"Tunis, Tunisia","center":[10.1815,36.8065]},
  {"place_name":"broken"},
  {"place_name":"Montréal, Québec, Canada","center":[-73.5674,45.5019,0]}
]}''';
    final places = parseMapTilerPlaces(answer);
    expect(places.map((p) => p.name), ['Tunis, Tunisia', 'Montréal, Québec, Canada']);
    expect(places.first.point, const LatLng(36.8065, 10.1815));
    expect(places.last.point, const LatLng(45.5019, -73.5674));
    expect(parseMapTilerPlaces('{"message":"Invalid key"}'), isEmpty);
  });

  group('calendar days', () {
    test('departures and next-day arrivals, every night of a stay, every day of a trip', () {
      store
        ..saveTransport(_flight())
        ..saveAirbnb(_stay())
        ..saveTrip(_trip());
      final days = bookingsByDay(store);

      expect(days[DateTime(2026, 12, 9)]!.map((e) => e.detail), ['Departs 22:30 · Flight', 'Day 1 of 6 · Montreal']);
      expect(days[DateTime(2026, 12, 10)]!.map((e) => e.detail), [
        'Arrives 07:15',
        'Check-in · Montreal',
        'Day 2 of 6 · Montreal',
      ]);
      expect(days[DateTime(2026, 12, 11)]!.map((e) => e.detail), contains('Night 2 of 3'));
      expect(days[DateTime(2026, 12, 13)]!.map((e) => e.detail), contains('Check-out'));
      expect(days[DateTime(2026, 12, 14)]!.single.detail, 'Day 6 of 6 · Montreal');
      expect(monthSummary(days, DateTime(2026, 12)), '1 departure · 1 stay · 1 trip');
      expect(monthSummary(days, DateTime(2027, 1)), 'Nothing planned this month yet.');
      expect(nextBookedDay(days, DateTime(2026, 11, 3)), DateTime(2026, 12, 9));
    });

    test('cancelled bookings and trips stay off the calendar', () {
      store
        ..saveTransport(_flight(status: ReservationStatus.cancelled))
        ..saveTrip(_trip(status: TripPlanStatus.cancelled));
      expect(bookingsByDay(store), isEmpty);
    });
  });

  testWidgets('calendar card: a day’s agenda, the next booking, and opening it', (tester) async {
    tall(tester);
    store
      ..saveTransport(_flight())
      ..saveAirbnb(_stay())
      ..saveTrip(_trip());
    await tester.pumpWidget(
      _app(
        store,
        Material(
          child: ListView(
            children: [BookingsCalendarCard(store: store, today: DateTime(2026, 11, 3))],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);
    expect(find.text('Nothing planned this day.'), findsOneWidget);

    await tap(tester, find.text('Next up · 09/12/2026 · Tunis → Montreal'));
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('1 departure · 1 stay · 1 trip'), findsOneWidget);
    expect(find.text('Departs 22:30 · Flight'), findsOneWidget);

    await tap(tester, find.text('10'));
    expect(find.text('Check-in · Montreal'), findsOneWidget);
    await tap(tester, find.text('Old Port loft'));
    expect(find.text('Edit Airbnb stay'), findsOneWidget);
  });

  testWidgets('transport form: choose departure on the map, by search; the city fills in and the point is saved', (
    tester,
  ) async {
    tall(tester);
    final searched = <String>[];
    BookingMaps.search = (query) async {
      searched.add(query);
      return const [FoundPlace('Tunis, Tunisia', LatLng(36.8065, 10.1815))];
    };
    await tester.pumpWidget(_app(store, const TransportReservationFormPage()));
    await tester.pumpAndSettle();
    expect(find.text('Departure point · not on the map yet'), findsOneWidget);

    await tap(tester, find.text('Choose on map').first);
    expect(find.text('Departure on the map'), findsOneWidget);
    await tester.enterText(_input('Search a place'), 'Tunis');
    await tap(tester, find.text('Search'));
    expect(searched, ['Tunis']);
    await tap(tester, find.text('Tunis, Tunisia'));
    expect(find.text('Tunis, Tunisia · 36.8065, 10.1815'), findsOneWidget);
    await tap(tester, find.text('Use this place'));

    expect(find.text('Departure point · 36.8065, 10.1815'), findsOneWidget);
    expect(tester.widget<TextField>(_input('Departure')).controller!.text, 'Tunis');

    await tester.enterText(_input('Passenger name'), 'Amina');
    await tester.enterText(_input('Arrival'), 'Rome');
    await tester.enterText(_input('Booking reference'), 'R-1');
    await tester.enterText(_input('Total price'), '95');
    await tap(tester, find.text('Save reservation'));
    final saved = store.transportReservations.single;
    expect((saved.departureLatitude, saved.departureLongitude), (36.8065, 10.1815));
    expect(saved.arrivalLatitude, isNull);
  });

  testWidgets('a trip customized from a pack starts at the pack’s place', (tester) async {
    tall(tester);
    final lisbon = store.travelPacks.firstWhere((p) => p.id == 'pack-lisbon');
    await tester.pumpWidget(_app(store, TripPlanFormPage(pack: lisbon)));
    await tester.pumpAndSettle();
    expect(find.text('Destination · 38.7223, -9.1393'), findsOneWidget);
  });

  testWidgets('travel packs on the map: a pin opens the pack, Customize starts the trip', (tester) async {
    tall(tester);
    await tester.pumpWidget(_app(store, const TravelPacksPage()));
    await tester.pumpAndSettle();
    await tap(tester, find.text('See packs on the map'));
    expect(find.text('Packs on the map'), findsOneWidget);
    expect(find.byTooltip('Lisbon city break'), findsOneWidget);
    expect(find.byTooltip('Porto & the Douro'), findsOneWidget);

    await tap(tester, find.byTooltip('Porto & the Douro'));
    expect(find.text('Porto, Portugal · 5 days · \$560.00 per traveler'), findsOneWidget);
    await tap(tester, find.text('Customize'));
    expect(find.text('Create trip plan'), findsOneWidget);
    expect(find.text('Destination · 41.1579, -8.6291'), findsOneWidget);
  });

  testWidgets('trip details show the trip’s places on a map', (tester) async {
    tall(tester);
    store
      ..saveTrip(
        TripPlan(
          id: 'trip-1',
          title: 'Lisbon',
          departureCity: 'Tunis',
          destination: 'Lisbon',
          startDate: DateTime(2027, 4, 1),
          endDate: DateTime(2027, 4, 4),
          numberOfTravelers: 1,
          budget: 900,
          destinationLatitude: 38.7223,
          destinationLongitude: -9.1393,
        ),
      )
      ..saveAirbnb(
        AirbnbReservation(
          id: 'stay-1',
          propertyName: 'Casa',
          location: 'Lisbon',
          checkIn: DateTime(2027, 4, 1),
          checkOut: DateTime(2027, 4, 4),
          numberOfGuests: 1,
          numberOfRooms: 1,
          pricePerNight: 80,
          bookingReference: 'NMD-3',
          tripPlanId: 'trip-1',
          latitude: 38.711,
          longitude: -9.14,
        ),
      );
    final pins = tripPins(store, store.tripPlans.single, NomadTheme.light().extension<NomadColors>()!);
    expect(pins.map((p) => p.label), ['Destination · Lisbon', 'Stay · Casa']);

    await tester.pumpWidget(_app(store, const TripPlanDetailsPage(tripId: 'trip-1')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Trip map: open the map'), findsOneWidget);
  });
}
