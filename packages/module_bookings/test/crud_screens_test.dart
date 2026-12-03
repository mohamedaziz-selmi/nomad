import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/bookings_home.dart';
import 'package:module_bookings/src/reservation_pages.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

Widget _app(TravelDataStore store, Widget page) => TravelDataScope(
  store: store,
  child: MaterialApp(key: ValueKey(page.runtimeType), theme: NomadTheme.light(), home: page),
);

Future<void> _enter(WidgetTester tester, String label, String value) async {
  await tester.scrollUntilVisible(
    find.text(label),
    120,
    scrollable: find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(Scrollable)).first,
    maxScrolls: 20,
  );
  final input = find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
    matching: find.byType(TextField),
  );
  await tester.ensureVisible(input);
  await tester.enterText(input, value);
}

Future<void> _makeVisible(WidgetTester tester, Finder target) async {
  for (var attempt = 0; attempt < 20 && target.hitTestable().evaluate().isEmpty; attempt++) {
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -320));
    await tester.pumpAndSettle();
  }
  expect(target.hitTestable(), findsOneWidget);
}

Future<void> _tap(WidgetTester tester, String label) async {
  tester.testTextInput.hide();
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  final target = find.text(label);
  await _makeVisible(tester, target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('booking subpages show a back arrow that returns to Bookings', (tester) async {
    final store = TravelDataStore();
    addTearDown(store.dispose);

    await tester.pumpWidget(_app(store, const BookingsHome()));
    await tester.pumpAndSettle();
    // The calendar sits above the module cards.
    await tester.scrollUntilVisible(
      find.text('Transport reservations'),
      200,
      scrollable: find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transport reservations'));
    await tester.pumpAndSettle();

    final appBar = tester.widget<NomadSliverAppBar>(find.byType(NomadSliverAppBar));
    expect(appBar.onBack, isNotNull);
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();

    expect(find.text('Bookings'), findsOneWidget);
    // The transport page is closed (its description is gone; the calendar legend also says "Transport").
    expect(find.text('Your flights, trains, buses and other transport.'), findsNothing);
  });

  testWidgets('transport reservation can be created, edited and deleted', (tester) async {
    final store = TravelDataStore();
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(store, const TransportReservationsPage()));
    await tester.pumpAndSettle();
    await _tap(tester, 'Add reservation');

    await _enter(tester, 'Passenger name', 'Amina');
    await _enter(tester, 'Departure', 'Tunis');
    await _enter(tester, 'Arrival', 'Rome');
    await _enter(tester, 'Transport type', 'Flight');
    await _enter(tester, 'Booking reference', 'FL-123');
    await _enter(tester, 'Total price', '95');
    await _tap(tester, 'Save reservation');

    expect(store.transportReservations, hasLength(1));
    expect(store.transportReservations.single.bookingReference, 'FL-123');
    await _tap(tester, 'Tunis → Rome');
    await _enter(tester, 'Passenger name', 'Amina B.');
    await _tap(tester, 'Save reservation');
    expect(store.transportReservations.single.passengerName, 'Amina B.');

    await _tap(tester, 'Tunis → Rome');
    await _tap(tester, 'Delete reservation');
    await _tap(tester, 'Delete');
    expect(store.transportReservations, isEmpty);
  });

  testWidgets('trip plan supports an itinerary item and exposes published packs', (tester) async {
    final store = TravelDataStore();
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(store, const TripPlansPage()));
    await tester.pumpAndSettle();
    await _tap(tester, 'Create trip plan');

    await _enter(tester, 'Trip title', 'Rome break');
    await _enter(tester, 'Departure city', 'Tunis');
    await _enter(tester, 'Destination', 'Rome');
    await _enter(tester, 'Travelers', '2');
    await _enter(tester, 'Budget', '700');
    await _tap(tester, 'Save trip');

    expect(store.tripPlans, hasLength(1));
    await _tap(tester, 'Rome break');
    await _tap(tester, 'Add itinerary item');
    await _enter(tester, 'Title', 'Colosseum visit');
    await _enter(tester, 'Location', 'Rome');
    await _enter(tester, 'Estimated cost', '30');
    await _tap(tester, 'Save item');
    expect(store.tripPlans.single.items.single.title, 'Colosseum visit');
    expect(store.estimatedTotalFor(store.tripPlans.single), 30);

    await tester.pumpWidget(_app(store, const TravelPacksPage()));
    await tester.pumpAndSettle();
    await _makeVisible(tester, find.text('Lisbon city break'));
    expect(find.text('Lisbon city break'), findsOneWidget);
    await _makeVisible(tester, find.text('Porto & the Douro'));
    expect(find.text('Porto & the Douro'), findsOneWidget);
    expect(find.byType(Image), findsNWidgets(2));
  });
}
