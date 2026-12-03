import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/payments/booking_payments.dart';
import 'package:module_bookings/src/payments/payment_receipt.dart';
import 'package:module_bookings/src/reservation_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _eur = 'EUR';

PaymentRecord _record(PaymentStatus status, {int refunded = 0}) => PaymentRecord(
  id: 'pay_0123456789abcdef0123456789abcdef',
  status: status,
  amount: const Money(9500, _eur, 2),
  refunded: refunded == 0 ? null : Money(refunded, _eur, 2),
  stripeReference: 'pi_3Rflight',
  paymentMethod: 'card visa •••• 4242',
  paidAt: DateTime(2026, 12, 1, 10, 5),
);

/// The server: one payment whose status the test sets.
class _Server implements PaymentGateway {
  PaymentRecord? record;

  @override
  bool get available => true;
  @override
  String? get unavailableReason => null;
  @override
  Future<List<PaymentOffer>> offers(PayableKind kind) async => const [];
  @override
  Future<PaymentQuote> quote(PaymentRequest request) async =>
      const PaymentQuote(total: Money(9500, _eur, 2), quantity: 1, description: 'Tunis → Rome');
  @override
  Future<PaymentOutcome> pay(
    PaymentRequest request, {
    required String customerName,
    String? localUserId,
    String? customerEmail,
  }) => throw UnimplementedError();
  @override
  Future<PaymentRecord?> latest(PayableKind kind, String bookingId) async => record;
  @override
  Future<PaymentRecord> cancel(String paymentId) => throw UnimplementedError();
}

TransportReservation _flight(PaymentStatus status) => TransportReservation(
  id: 'transport-1',
  passengerName: 'Amina',
  departure: 'Tunis',
  arrival: 'Rome',
  departureDate: DateTime(2027, 3, 15, 9, 10),
  arrivalDate: DateTime(2027, 3, 15, 10, 40),
  transportType: 'Flight',
  companyName: 'Sample Air',
  transportId: 'tr-1',
  bookingReference: 'NMD-7KQ2XD',
  totalPrice: 95,
  currency: _eur,
  paymentStatus: status,
);

void main() {
  late _Server server;
  final saved = <(String, Uint8List)>[];

  setUp(() {
    server = _Server();
    saved.clear();
    BookingPayments.gateway = server;
    BookingPayments.session = ValueNotifier(
      const NomadSession(userId: 'u_1', displayName: 'Amina', email: 'amina@example.com'),
    );
    saveReceipt = (pdf, name) async {
      saved.add((name, pdf));
      return 'Downloads/$name';
    };
  });
  tearDown(() {
    BookingPayments.gateway = null;
    BookingPayments.session = null;
  });

  test('the payment section shows refunds and what was finally paid', () {
    expect(receiptPaymentRows(_record(PaymentStatus.partiallyRefunded, refunded: 2000)), [
      ('Amount paid', '€95.00'),
      ('Refunded', '− €20.00'),
      ('Net paid', '€75.00'),
      ('Currency', 'EUR'),
      ('Status', 'Paid · partially refunded'),
      ('Payment method', 'card visa •••• 4242'),
      ('Paid on', '1 Dec 2026, 10:05'),
      ('Payment ID', 'pay_0123456789abcdef0123456789abcdef'),
      ('Stripe reference', 'pi_3Rflight'),
    ]);
    expect(receiptPaymentRows(_record(PaymentStatus.paid)).map((r) => r.$1), isNot(contains('Refunded')));
  });

  test('receipts exist only once money was taken', () {
    expect(hasReceipt(_record(PaymentStatus.paid)), isTrue);
    expect(hasReceipt(_record(PaymentStatus.refunded)), isTrue);
    expect(hasReceipt(_record(PaymentStatus.pending)), isFalse);
    expect(hasReceipt(null), isFalse);
  });

  test('builds a PDF with the booking, customer and payment', () async {
    final pdf = await buildPaymentReceipt(
      record: _record(PaymentStatus.paid),
      booking: transportReceipt(_flight(PaymentStatus.paid)),
      customer: const ReceiptCustomer(name: 'Amina', email: 'amina@example.com', accountId: 'u_1'),
      issuedAt: DateTime(2026, 12, 1, 11),
    );
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    expect(pdf.length, greaterThan(1000));
  });

  test('the booking section describes the transport', () {
    final booking = transportReceipt(_flight(PaymentStatus.paid));
    expect(booking.title, 'Tunis → Rome');
    expect(booking.details, contains(('Booking reference', 'NMD-7KQ2XD')));
    expect(booking.details, contains(('Departure', '15/03/2027 09:10')));
  });

  testWidgets('Receipt (PDF) sits right of Refresh status for a paid booking and saves the file', (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = TravelDataStore()..saveTransport(_flight(PaymentStatus.paid));
    addTearDown(store.dispose);
    server.record = _record(PaymentStatus.paid);

    await tester.pumpWidget(
      TravelDataScope(
        store: store,
        child: MaterialApp(
          theme: NomadTheme.light(),
          home: TransportReservationFormPage(existing: store.transportReservations.single),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final refresh = tester.getTopRight(find.text('Refresh status'));
    final receipt = tester.getTopLeft(find.text('Receipt (PDF)'));
    expect(receipt.dx, greaterThan(refresh.dx));

    await tester.ensureVisible(find.text('Receipt (PDF)'));
    await tester.tap(find.text('Receipt (PDF)'));
    await tester.pumpAndSettle();
    expect(saved.single.$1, 'NOMAD-receipt-pay_0123456789abcdef0123456789abcdef.pdf');
    expect(String.fromCharCodes(saved.single.$2.take(5)), '%PDF-');
    expect(
      find.text('Receipt saved to Downloads/NOMAD-receipt-pay_0123456789abcdef0123456789abcdef.pdf and opened.'),
      findsOneWidget,
    );
  });

  testWidgets('no receipt before the payment is completed', (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = TravelDataStore()..saveTransport(_flight(PaymentStatus.unpaid));
    addTearDown(store.dispose);
    await tester.pumpWidget(
      TravelDataScope(
        store: store,
        child: MaterialApp(
          theme: NomadTheme.light(),
          home: TransportReservationFormPage(existing: store.transportReservations.single),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pay now'), findsOneWidget);
    expect(find.text('Receipt (PDF)'), findsNothing);
  });
}
