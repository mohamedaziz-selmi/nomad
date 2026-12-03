import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/reservation_pages.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

Widget _app(TravelDataStore store, Widget page) => TravelDataScope(
  store: store,
  child: MaterialApp(theme: NomadTheme.light(), home: page),
);

TransportReservation _transport(
  String id,
  String from,
  String to, {
  ReservationStatus status = ReservationStatus.confirmed,
  PaymentStatus payment = PaymentStatus.unpaid,
  double price = 100,
}) => TransportReservation(
  id: id,
  passengerName: 'Amina',
  departure: from,
  arrival: to,
  departureDate: DateTime(2026, 12, 1, 9),
  arrivalDate: DateTime(2026, 12, 1, 11),
  transportType: 'Flight',
  bookingReference: 'REF-$id',
  totalPrice: price,
  status: status,
  paymentStatus: payment,
);

Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

void _useTallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 7200);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('transport search narrows the list, explains no results and clears', (tester) async {
    _useTallScreen(tester);
    final store = TravelDataStore()
      ..saveTransport(_transport('1', 'Tunis', 'Rome'))
      ..saveTransport(_transport('2', 'Paris', 'Lisbon'))
      ..saveTransport(_transport('3', 'Tunis', 'Paris', status: ReservationStatus.cancelled));
    addTearDown(store.dispose);

    await tester.pumpWidget(_app(store, const TransportReservationsPage()));
    await tester.pumpAndSettle();
    expect(find.text('Search transport'), findsOneWidget);
    expect(find.text('3 reservations'), findsOneWidget);

    await _search(tester, 'tUNis');
    expect(find.text('2 of 3 reservations'), findsOneWidget);
    expect(find.text('Paris → Lisbon'), findsNothing);

    await _search(tester, 'ref-2');
    expect(find.text('Paris → Lisbon'), findsOneWidget);

    await _search(tester, 'zurich');
    expect(find.text('No results for “zurich”.'), findsOneWidget);
    await tester.tap(find.text('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('3 reservations'), findsOneWidget);
  });

  testWidgets('filters combine with search, show chips and can be cleared', (tester) async {
    _useTallScreen(tester);
    final store = TravelDataStore()
      ..saveTransport(_transport('1', 'Tunis', 'Rome', payment: PaymentStatus.paid))
      ..saveTransport(_transport('2', 'Tunis', 'Paris', status: ReservationStatus.cancelled))
      ..saveTransport(_transport('3', 'Paris', 'Lisbon'));
    addTearDown(store.dispose);

    await tester.pumpWidget(_app(store, const TransportReservationsPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('confirmed').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show results'));
    await tester.pumpAndSettle();

    expect(find.text('Status: confirmed'), findsOneWidget);
    expect(find.text('Filters · 1'), findsOneWidget);
    expect(find.text('2 of 3 reservations'), findsOneWidget);

    await _search(tester, 'tunis');
    expect(find.text('1 of 3 reservations'), findsOneWidget);
    expect(find.text('Tunis → Rome'), findsOneWidget);

    await _search(tester, 'lisbon rome');
    expect(find.text('No matches for these filters.'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Status: confirmed'), findsNothing);

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(find.text('3 reservations'), findsOneWidget);
  });

  testWidgets('sorting shows the active option', (tester) async {
    _useTallScreen(tester);
    final store = TravelDataStore()
      ..saveTransport(_transport('1', 'Tunis', 'Rome', price: 50))
      ..saveTransport(_transport('2', 'Paris', 'Lisbon', price: 300));
    addTearDown(store.dispose);

    await tester.pumpWidget(_app(store, const TransportReservationsPage()));
    await tester.pumpAndSettle();
    expect(find.text('Sort: Newest first'), findsOneWidget);

    await tester.tap(find.text('Sort: Newest first'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Price: high to low'));
    await tester.pumpAndSettle();

    expect(find.text('Sort: Price: high to low'), findsOneWidget);
    final expensive = tester.getTopLeft(find.text('Paris → Lisbon')).dy;
    final cheap = tester.getTopLeft(find.text('Tunis → Rome')).dy;
    expect(expensive, lessThan(cheap));
  });

  testWidgets('an empty list offers one create action and no search', (tester) async {
    final store = TravelDataStore();
    addTearDown(store.dispose);

    await tester.pumpWidget(_app(store, const TripPlansPage()));
    await tester.pumpAndSettle();
    expect(find.text('No trip plans yet.'), findsOneWidget);
    expect(find.text('Create trip plan'), findsOneWidget);
    expect(find.text('Search trips'), findsNothing);
  });

  testWidgets('trip plans can be found by their travel pack', (tester) async {
    _useTallScreen(tester);
    final store = TravelDataStore();
    addTearDown(store.dispose);
    store
      ..saveTrip(
        TripPlan(
          id: 'trip-1',
          title: 'Spring break',
          departureCity: 'Tunis',
          destination: 'Lisbon',
          startDate: DateTime(2027, 3, 1),
          endDate: DateTime(2027, 3, 4),
          numberOfTravelers: 2,
          budget: 900,
          travelPackId: 'pack-lisbon',
        ),
      )
      ..saveTrip(
        TripPlan(
          id: 'trip-2',
          title: 'Rome weekend',
          departureCity: 'Tunis',
          destination: 'Rome',
          startDate: DateTime(2027, 4, 1),
          endDate: DateTime(2027, 4, 3),
          numberOfTravelers: 1,
          budget: 400,
        ),
      );

    await tester.pumpWidget(_app(store, const TripPlansPage()));
    await tester.pumpAndSettle();
    await _search(tester, 'city break');
    expect(find.text('Spring break'), findsOneWidget);
    expect(find.text('Rome weekend'), findsNothing);

    await _search(tester, '03/04/2027');
    expect(find.text('Rome weekend'), findsOneWidget);
  });

  testWidgets('all bookings labels each result with its type and opens it', (tester) async {
    _useTallScreen(tester);
    final store = TravelDataStore()
      ..saveTransport(_transport('1', 'Tunis', 'Lisbon'))
      ..saveAirbnb(
        AirbnbReservation(
          id: 'stay-1',
          propertyName: 'Casa do Alecrim',
          location: 'Lisbon',
          checkIn: DateTime(2026, 12, 1),
          checkOut: DateTime(2026, 12, 4),
          numberOfGuests: 2,
          numberOfRooms: 1,
          pricePerNight: 80,
          bookingReference: 'AB-1',
          currency: 'EUR',
        ),
      );
    addTearDown(store.dispose);

    await tester.pumpWidget(_app(store, const AllBookingsPage()));
    await tester.pumpAndSettle();
    expect(find.text('Search transport and stays'), findsOneWidget);
    expect(find.text('TRANSPORT'), findsOneWidget);
    expect(find.text('AIRBNB STAY'), findsOneWidget);
    expect(find.textContaining('€240.00'), findsOneWidget);

    await _search(tester, 'alecrim');
    expect(find.text('1 of 2 bookings'), findsOneWidget);
    await tester.tap(find.text('Casa do Alecrim'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Airbnb stay'), findsOneWidget);
  });

  testWidgets('reservation form saves payment and currency, and keeps stored coordinates', (tester) async {
    _useTallScreen(tester);
    final store = TravelDataStore()
      ..saveTransport(
        TransportReservation(
          id: '1',
          passengerName: 'Amina',
          departure: 'Tunis',
          arrival: 'Rome',
          departureDate: DateTime(2026, 12, 1, 9),
          arrivalDate: DateTime(2026, 12, 1, 11),
          transportType: 'Flight',
          bookingReference: 'REF-1',
          totalPrice: 100,
          arrivalLatitude: 41.9,
          arrivalLongitude: 12.5,
        ),
      );
    addTearDown(store.dispose);

    await tester.pumpWidget(_app(store, TransportReservationFormPage(existing: store.transportReservations.single)));
    await tester.pumpAndSettle();
    // Coordinates are no longer edited on this form.
    expect(find.textContaining('latitude'), findsNothing);
    expect(find.textContaining('longitude'), findsNothing);

    Finder field(String label) => find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
      matching: find.byType(TextField),
    );
    await tester.enterText(field('Currency'), 'eur');
    await tester.tap(find.text('paid'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Save reservation'),
      300,
      scrollable: find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save reservation'));
    await tester.pumpAndSettle();

    final saved = store.transportReservations.single;
    expect(saved.currency, 'EUR');
    expect(saved.paymentStatus, PaymentStatus.paid);
    expect((saved.arrivalLatitude, saved.arrivalLongitude), (41.9, 12.5));
    expect(saved.departureLatitude, isNull);
  });
}
