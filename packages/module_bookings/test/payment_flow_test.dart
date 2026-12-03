import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/payments/booking_payments.dart';
import 'package:module_bookings/src/reservation_pages.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _eur = 'EUR';

/// The payments server and Stripe, as the bookings module sees them.
class FakeGateway implements PaymentGateway {
  final paid = <PaymentRequest>[];
  final emails = <String?>[];
  final records = <String, PaymentRecord>{};

  /// What the next payment sheet does.
  PaymentStatus nextResult = PaymentStatus.paid;
  bool sheetClosed = false;
  PaymentException? refuse;

  @override
  bool get available => true;

  @override
  String? get unavailableReason => null;

  @override
  Future<List<PaymentOffer>> offers(PayableKind kind) async => switch (kind) {
    PayableKind.transport => [
      PaymentOffer(
        id: 'tr-1',
        kind: kind,
        title: 'Tunis → Rome',
        price: const Money(9500, _eur, 2),
        departure: 'Tunis',
        arrival: 'Rome',
        transportType: 'Flight',
        company: 'Sample Air',
        departsAt: DateTime.utc(2027, 3, 15, 8, 10),
        arrivesAt: DateTime.utc(2027, 3, 15, 9, 40),
      ),
    ],
    PayableKind.stay => [
      PaymentOffer(
        id: 'stay-1',
        kind: kind,
        title: 'Casa do Alecrim',
        price: const Money(8000, _eur, 2),
        location: 'Lisbon',
        maxGuests: 4,
      ),
    ],
    PayableKind.pack => const [],
  };

  @override
  Future<PaymentQuote> quote(PaymentRequest request) async => switch (request.kind) {
    PayableKind.transport => const PaymentQuote(total: Money(9500, _eur, 2), quantity: 1, description: 'Tunis → Rome'),
    PayableKind.stay => PaymentQuote(
      total: Money(8000 * request.checkOut!.difference(request.checkIn!).inDays, _eur, 2),
      quantity: request.checkOut!.difference(request.checkIn!).inDays,
      description: 'Casa do Alecrim',
    ),
    PayableKind.pack => PaymentQuote(
      total: Money(42000 * request.travelers!, 'USD', 2),
      quantity: request.travelers!,
      description: 'Lisbon city break · ${request.travelers} travellers',
    ),
  };

  PaymentRecord _record(PaymentRequest request, PaymentStatus status) => PaymentRecord(
    id: 'pay_${request.bookingId}',
    status: status,
    amount: const Money(9500, _eur, 2),
    stripeReference: 'pi_${request.bookingId}',
    paymentMethod: 'card visa •••• 4242',
    failureMessage: status == PaymentStatus.failed ? 'Your card was declined.' : null,
  );

  @override
  Future<PaymentOutcome> pay(
    PaymentRequest request, {
    required String customerName,
    String? localUserId,
    String? customerEmail,
  }) async {
    if (refuse case final error?) throw error;
    paid.add(request);
    emails.add(customerEmail);
    if (sheetClosed) {
      final record = records[request.bookingId] = _record(request, PaymentStatus.pending);
      return PaymentAbandoned(record);
    }
    final record = records[request.bookingId] = _record(request, nextResult);
    return nextResult == PaymentStatus.failed ? PaymentFailed(record.failureMessage!, record) : PaymentSettled(record);
  }

  @override
  Future<PaymentRecord?> latest(PayableKind kind, String bookingId) async => records[bookingId];

  @override
  Future<PaymentRecord> cancel(String paymentId) async {
    final entry = records.entries.firstWhere((e) => e.value.id == paymentId);
    final cancelled = PaymentRecord(id: paymentId, status: PaymentStatus.cancelled, amount: entry.value.amount);
    records[entry.key] = cancelled;
    return cancelled;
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

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late FakeGateway gateway;

  setUp(() {
    gateway = FakeGateway();
    BookingPayments.gateway = gateway;
    BookingPayments.session = ValueNotifier(
      const NomadSession(userId: 'u_1', displayName: 'Amina', email: 'amina@example.com'),
    );
  });
  tearDown(() {
    BookingPayments.gateway = null;
    BookingPayments.session = null;
  });

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  testWidgets('transport: choose from catalogue, review, pay; the verified result is stored', (tester) async {
    tall(tester);
    final store = TravelDataStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(store, const TransportReservationFormPage()));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Choose from catalogue'));
    expect(find.text('Transport catalogue'), findsOneWidget);
    expect(find.text('€95.00 per seat'), findsOneWidget);
    await _tap(tester, find.text('Choose'));

    // The offer fills the form and fixes its priced fields.
    expect(tester.widget<TextField>(_input('Departure')).controller!.text, 'Tunis');
    expect(tester.widget<TextField>(_input('Total price')).enabled, isFalse);
    expect(find.text('Payment reference'), findsNothing);
    await tester.enterText(_input('Passenger name'), 'Amina');
    await _tap(tester, find.text('Save reservation'));

    // Saved and straight to review with Pay now.
    final saved = store.transportReservations.single;
    expect(saved.transportId, 'tr-1');
    expect(saved.bookingReference, startsWith('NMD-'));
    expect(find.text('Total · €95.00'), findsOneWidget);
    expect(find.text('Not paid'), findsOneWidget);

    await _tap(tester, find.text('Pay now'));
    expect(gateway.paid.single.offerId, 'tr-1');
    expect(
      find.text('Payment confirmed. Your booking is paid. A confirmation email is on its way to amina@example.com.'),
      findsOneWidget,
    );
    // Emails go to the signed-in user's address (the one Journey shows), with the booking reference.
    expect(gateway.emails.single, 'amina@example.com');
    expect(gateway.paid.single.bookingReference, saved.bookingReference);
    expect(find.text('Paid'), findsOneWidget);
    expect(find.text('Pay now'), findsNothing);

    final stored = store.transportReservations.single;
    expect(stored.paymentStatus, PaymentStatus.paid);
    expect(stored.paymentId, 'pay_${saved.id}');
    expect(stored.paymentReference, 'pi_${saved.id}');

    // Saving the form again keeps the server's status.
    await _tap(tester, find.text('Save reservation'));
    expect(store.transportReservations.single.paymentStatus, PaymentStatus.paid);
  });

  testWidgets('a closed payment sheet leaves the booking unpaid and says so', (tester) async {
    tall(tester);
    final store = TravelDataStore()
      ..saveTransport(
        TransportReservation(
          id: 'transport-1',
          passengerName: 'Amina',
          departure: 'Tunis',
          arrival: 'Rome',
          departureDate: DateTime(2027, 3, 15, 9),
          arrivalDate: DateTime(2027, 3, 15, 10),
          transportType: 'Flight',
          transportId: 'tr-1',
          bookingReference: 'NMD-1',
          totalPrice: 95,
          currency: _eur,
        ),
      );
    addTearDown(store.dispose);
    gateway.sheetClosed = true;
    await tester.pumpWidget(_app(store, TransportReservationFormPage(existing: store.transportReservations.single)));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Pay now'));
    expect(find.text('Payment not completed. Nothing was charged; you can try again.'), findsOneWidget);
    expect(store.transportReservations.single.paymentStatus, PaymentStatus.pending);

    await _tap(tester, find.text('Cancel payment'));
    expect(find.text('Payment cancelled. Nothing was charged.'), findsOneWidget);
    expect(store.transportReservations.single.paymentStatus, PaymentStatus.cancelled);
  });

  testWidgets('stay: pays the saved dates and guests; a declined card can be retried', (tester) async {
    tall(tester);
    final store = TravelDataStore()
      ..saveAirbnb(
        AirbnbReservation(
          id: 'airbnb-1',
          propertyName: 'Casa do Alecrim',
          location: 'Lisbon',
          checkIn: DateTime(2026, 12, 10),
          checkOut: DateTime(2026, 12, 13),
          numberOfGuests: 2,
          numberOfRooms: 1,
          pricePerNight: 80,
          bookingReference: 'NMD-2',
          currency: _eur,
          offerId: 'stay-1',
        ),
      );
    addTearDown(store.dispose);
    gateway.nextResult = PaymentStatus.failed;
    await tester.pumpWidget(_app(store, AirbnbReservationFormPage(existing: store.airbnbReservations.single)));
    await tester.pumpAndSettle();

    expect(find.text('Total · €240.00'), findsOneWidget);
    await _tap(tester, find.text('Pay now'));
    final request = gateway.paid.single;
    expect((request.kind, request.offerId, request.guests), (PayableKind.stay, 'stay-1', 2));
    expect(request.checkOut!.difference(request.checkIn!).inDays, 3);
    expect(find.text('Your card was declined.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    gateway.nextResult = PaymentStatus.paid;
    await _tap(tester, find.text('Try again'));
    expect(store.airbnbReservations.single.paymentStatus, PaymentStatus.paid);
    // Paid: dates and guests are fixed.
    expect(tester.widget<TextField>(_input('Guests')).enabled, isFalse);
  });

  testWidgets('pack: one combined payment for the customized trip, priced per traveller', (tester) async {
    tall(tester);
    final store = TravelDataStore()
      ..saveTrip(
        TripPlan(
          id: 'trip-1',
          title: 'Lisbon city break',
          departureCity: 'Tunis',
          destination: 'Lisbon, Portugal',
          startDate: DateTime(2027, 4, 1),
          endDate: DateTime(2027, 4, 4),
          numberOfTravelers: 3,
          budget: 1260,
          travelPackId: 'pack-lisbon',
        ),
      );
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(store, const TripPlanDetailsPage(tripId: 'trip-1')));
    await tester.pumpAndSettle();

    expect(find.text('Total · \$1260.00'), findsOneWidget);
    await _tap(tester, find.text('Pay now'));
    final request = gateway.paid.single;
    expect(
      (request.kind, request.bookingId, request.offerId, request.travelers),
      (PayableKind.pack, 'trip-1', 'pack-lisbon', 3),
    );
    expect(store.tripPlans.single.paymentStatus, PaymentStatus.paid);

    // The paid trip keeps its payment through an edit, and its travelers are fixed.
    await tester.pumpWidget(_app(store, TripPlanFormPage(existing: store.tripPlans.single)));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_input('Travelers')).enabled, isFalse);
    await _tap(tester, find.text('Save trip'));
    expect(store.tripPlans.single.paymentStatus, PaymentStatus.paid);
  });

  testWidgets('a booking already paid elsewhere shows as paid instead of charging again', (tester) async {
    tall(tester);
    final store = TravelDataStore()
      ..saveTransport(
        TransportReservation(
          id: 'transport-1',
          passengerName: 'Amina',
          departure: 'Tunis',
          arrival: 'Rome',
          departureDate: DateTime(2027, 3, 15, 9),
          arrivalDate: DateTime(2027, 3, 15, 10),
          transportType: 'Flight',
          transportId: 'tr-1',
          bookingReference: 'NMD-1',
          totalPrice: 95,
        ),
      );
    addTearDown(store.dispose);
    gateway.refuse = const PaymentException('already_paid', 'This booking is already paid.');
    await tester.pumpWidget(_app(store, TransportReservationFormPage(existing: store.transportReservations.single)));
    await tester.pumpAndSettle();

    gateway.records['transport-1'] = const PaymentRecord(
      id: 'pay_transport-1',
      status: PaymentStatus.paid,
      amount: Money(9500, _eur, 2),
    );
    await _tap(tester, find.text('Pay now'));
    expect(find.text('This booking is already paid.'), findsOneWidget);
    expect(store.transportReservations.single.paymentStatus, PaymentStatus.paid);
  });

  testWidgets('without a payment service, bookings stay manual records', (tester) async {
    tall(tester);
    BookingPayments.gateway = null;
    final store = TravelDataStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(store, const TransportReservationFormPage()));
    await tester.pumpAndSettle();
    expect(find.text('Payment reference'), findsOneWidget);

    // The catalogue stays findable and explains why online booking is off.
    await _tap(tester, find.text('Choose from catalogue'));
    expect(find.text('Online booking is off in this build.'), findsOneWidget);
  });

  testWidgets('Book & pay online on the list opens the catalogue, then a filled form', (tester) async {
    tall(tester);
    final store = TravelDataStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(store, const TransportReservationsPage()));
    await tester.pumpAndSettle();

    // Visible even before any booking exists.
    await _tap(tester, find.text('Book & pay online'));
    await _tap(tester, find.text('Choose'));
    expect(find.text('Add transport'), findsOneWidget);
    expect(tester.widget<TextField>(_input('Arrival')).controller!.text, 'Rome');
    await tester.enterText(_input('Passenger name'), 'Amina');
    await _tap(tester, find.text('Save reservation'));
    expect(find.text('Pay now'), findsOneWidget);
  });

  testWidgets('an unpaid catalogue booking has Pay now on its list card', (tester) async {
    tall(tester);
    final store = TravelDataStore()
      ..saveTransport(
        TransportReservation(
          id: 'transport-1',
          passengerName: 'Amina',
          departure: 'Tunis',
          arrival: 'Rome',
          departureDate: DateTime(2027, 3, 15, 9),
          arrivalDate: DateTime(2027, 3, 15, 10),
          transportType: 'Flight',
          transportId: 'tr-1',
          bookingReference: 'NMD-1',
          totalPrice: 95,
          currency: _eur,
        ),
      )
      ..saveTransport(
        TransportReservation(
          id: 'transport-2',
          passengerName: 'Amina',
          departure: 'Paris',
          arrival: 'Nice',
          departureDate: DateTime(2027, 3, 16, 9),
          arrivalDate: DateTime(2027, 3, 16, 10),
          transportType: 'Train',
          bookingReference: 'MANUAL-1',
          totalPrice: 40,
        ),
      );
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(store, const TransportReservationsPage()));
    await tester.pumpAndSettle();

    // Only the catalogue booking can be paid; the one typed in by hand cannot.
    expect(find.text('Pay now'), findsOneWidget);
    await _tap(tester, find.text('Pay now'));
    expect(find.text('REVIEW & PAY'), findsOneWidget);
    expect(find.text('Total · €95.00'), findsOneWidget);
    await _tap(tester, find.text('Pay now'));
    expect(find.textContaining('Payment confirmed. Your booking is paid.'), findsOneWidget);
    expect(store.transportReservations.firstWhere((r) => r.id == 'transport-1').paymentStatus, PaymentStatus.paid);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Pay now'), findsNothing);
  });

  testWidgets('a trip customized from a pack has Pay now on its card', (tester) async {
    tall(tester);
    final store = TravelDataStore()
      ..saveTrip(
        TripPlan(
          id: 'trip-1',
          title: 'Lisbon city break',
          departureCity: 'Tunis',
          destination: 'Lisbon, Portugal',
          startDate: DateTime(2027, 4, 1),
          endDate: DateTime(2027, 4, 4),
          numberOfTravelers: 2,
          budget: 840,
          travelPackId: 'pack-lisbon',
        ),
      );
    addTearDown(store.dispose);
    await tester.pumpWidget(_app(store, const TripPlansPage()));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Pay now'));
    expect(find.text('Total · \$840.00'), findsOneWidget);
    await _tap(tester, find.text('Pay now'));
    expect(gateway.paid.single.travelers, 2);
    expect(store.tripPlans.single.paymentStatus, PaymentStatus.paid);
  });
}
