import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/payments/booking_payments.dart';
import 'package:module_bookings/src/reservation_pages.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// The NOMAD server with fixed rates: 1 EUR = 3.38 TND, 1 EUR = 1.08 USD.
class FakeConverter implements PaymentGateway, CurrencyConverter {
  final requests = <(double, String, String)>[];
  PaymentException? refuse;

  @override
  bool get available => true;
  @override
  String? get unavailableReason => null;
  @override
  Future<List<PaymentOffer>> offers(PayableKind kind) async => const [];
  @override
  Future<PaymentQuote> quote(PaymentRequest request) => throw UnimplementedError();
  @override
  Future<PaymentOutcome> pay(
    PaymentRequest request, {
    required String customerName,
    String? localUserId,
    String? customerEmail,
  }) => throw UnimplementedError();
  @override
  Future<PaymentRecord?> latest(PayableKind kind, String bookingId) async => null;
  @override
  Future<PaymentRecord> cancel(String paymentId) => throw UnimplementedError();

  @override
  Future<CurrencyConversion> convert(double amount, {required String from, required String to}) async {
    requests.add((amount, from, to));
    if (refuse case final error?) throw error;
    final rate = to == 'TND' ? 3.38 : 1.08;
    final exponent = to == 'TND' ? 3 : 2;
    return CurrencyConversion(
      amount: amount,
      from: from,
      converted: Money((amount * rate * [1, 10, 100, 1000][exponent]).round(), to, exponent),
      rate: rate,
      asOf: DateTime(2026, 11, 3),
      fetchedAt: DateTime(2026, 11, 3, 12),
      sources: const [('Rates By Exchange Rate API', 'https://www.exchangerate-api.com')],
    );
  }
}

Widget _app(TravelDataStore store, Widget page) => TravelDataScope(
  store: store,
  child: MaterialApp(theme: NomadTheme.light(), home: page),
);

Finder _input(String label) => find.descendant(
  of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
  matching: find.byType(TextField),
);

void main() {
  late FakeConverter server;
  late TravelDataStore store;

  setUp(() {
    store = TravelDataStore();
    server = FakeConverter();
    BookingPayments.gateway = server;
    BookingPayments.converter = server;
    BookingPayments.lastTargetCurrency = null;
  });
  tearDown(() {
    store.dispose();
    BookingPayments.gateway = null;
    BookingPayments.converter = null;
    BookingPayments.lastTargetCurrency = null;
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

  testWidgets('transport price: converts what the form says now, with rate, date and source', (tester) async {
    tall(tester);
    await tester.pumpWidget(_app(store, const TransportReservationFormPage()));
    await tester.pumpAndSettle();
    await tester.enterText(_input('Total price'), '95');
    await tester.enterText(_input('Currency'), 'eur');

    await tap(tester, find.text('Convert to TND'));
    expect(server.requests.single, (95.0, 'EUR', 'TND'));
    expect(find.text('€95.00 ≈ TND 321.100'), findsOneWidget);
    expect(find.text('1 EUR = 3.38 TND · rate of 03/11/2026 · Rates By Exchange Rate API'), findsOneWidget);
  });

  testWidgets('another currency can be chosen, and is remembered for the next price', (tester) async {
    tall(tester);
    await tester.pumpWidget(_app(store, const AirbnbReservationFormPage()));
    await tester.pumpAndSettle();
    await tester.enterText(_input('Price per night'), '80');
    await tester.enterText(_input('Currency'), 'EUR');

    await tap(tester, find.text('Change currency'));
    await tap(tester, find.text('USD · US dollar'));
    expect(server.requests.single, (80.0, 'EUR', 'USD'));
    expect(find.text('€80.00 ≈ \$86.40'), findsOneWidget);
    expect(BookingPayments.lastTargetCurrency, 'USD');
  });

  testWidgets('trip budget and pack price have the same conversion', (tester) async {
    tall(tester);
    store.saveTrip(
      TripPlan(
        id: 'trip-1',
        title: 'Lisbon',
        departureCity: 'Tunis',
        destination: 'Lisbon',
        startDate: DateTime(2027, 4, 1),
        endDate: DateTime(2027, 4, 4),
        numberOfTravelers: 2,
        budget: 1000,
        currency: 'EUR',
      ),
    );
    await tester.pumpWidget(_app(store, TripPlanFormPage(existing: store.tripPlans.single)));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Convert to TND'));
    expect(server.requests.last, (1000.0, 'EUR', 'TND'));

    await tester.pumpWidget(_app(store, const TripPlanDetailsPage(tripId: 'trip-1')));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Convert to TND'));
    expect(find.text('€1000.00 ≈ TND 3380.000'), findsOneWidget);

    BookingPayments.session = ValueNotifier(
      const NomadSession(userId: 'a', displayName: 'Admin', role: UserRole.admin),
    );
    addTearDown(() => BookingPayments.session = null);
    await tester.pumpWidget(_app(store, const PackFormPage()));
    await tester.pumpAndSettle();
    await tester.enterText(_input('Base price'), '420');
    await tester.enterText(_input('Currency'), 'USD');
    await tap(tester, find.text('Convert to TND'));
    expect(server.requests.last, (420.0, 'USD', 'TND'));
  });

  testWidgets('explains what is missing or why it failed', (tester) async {
    tall(tester);
    await tester.pumpWidget(_app(store, const TransportReservationFormPage()));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Convert to TND'));
    expect(find.text('Enter a price first.'), findsOneWidget);
    expect(server.requests, isEmpty);

    await tester.enterText(_input('Total price'), '95');
    server.refuse = const PaymentException(
      'fx_unavailable',
      'Couldn’t get an exchange rate right now. Please try again.',
    );
    await tap(tester, find.text('Convert to TND'));
    expect(find.text('Couldn’t get an exchange rate right now. Please try again.'), findsOneWidget);

    BookingPayments.gateway = null;
    await tap(tester, find.text('Convert to TND'));
    expect(find.text('This build has no online payment. You can still add bookings by hand.'), findsOneWidget);
  });
}
