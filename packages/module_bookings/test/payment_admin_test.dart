import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/admin/payment_admin_page.dart';
import 'package:module_bookings/src/bookings_home.dart';
import 'package:module_bookings/src/payments/booking_payments.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _eur = 'EUR';

/// The payments server as an administrator sees it.
class FakeAdmin implements PaymentGateway, PaymentAdmin {
  FakeAdmin({this.registered = true});

  final bool registered;
  final queries = <AdminPaymentQuery>[];
  final publishedPacks = <TravelPack>[];
  final withdrawnPacks = <String>[];

  @override
  Future<void> publishPack(TravelPack pack) async {
    if (!registered) throw const PaymentException('not_admin', 'This account is not a payments administrator.');
    publishedPacks.add(pack);
  }

  @override
  Future<void> withdrawPack(String id) async {
    if (!registered) throw const PaymentException('not_admin', 'This account is not a payments administrator.');
    withdrawnPacks.add(id);
  }

  final refunds = <(String, int?, RefundReason)>[];
  int refundedMinor = 0;

  AdminPaymentSummary get _flight => AdminPaymentSummary(
    id: 'pay_0123456789abcdef0123456789abcdef',
    kind: PayableKind.transport,
    bookingId: 'transport-1',
    offerId: 'tr-1',
    amount: const Money(9500, _eur, 2),
    status: refundedMinor == 0 ? PaymentStatus.paid : PaymentStatus.partiallyRefunded,
    createdAt: DateTime.utc(2026, 12, 1, 10),
    firebaseUid: 'uid-alice',
    stripeReference: 'pi_3Rflight',
    customerName: 'Amina',
    localUserId: 'u_1',
    offerTitle: 'Tunis → Rome',
    paymentMethod: 'card visa •••• 4242',
    refunded: refundedMinor == 0 ? null : Money(refundedMinor, _eur, 2),
    paidAt: DateTime.utc(2026, 12, 1, 10, 2),
  );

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
  Future<AdminIdentity> identity() async => AdminIdentity(uid: 'uid-device-7', anonymous: true, admin: registered);

  @override
  Future<PaymentStats> stats() async => PaymentStats(
    counts: {
      PaymentStatus.paid: refundedMinor == 0 ? 1 : 0,
      PaymentStatus.partiallyRefunded: refundedMinor == 0 ? 0 : 1,
      PaymentStatus.pending: 2,
      PaymentStatus.failed: 1,
    },
    total: 4,
    currencies: [
      CurrencyTotals(revenue: Money(9500 - refundedMinor, _eur, 2), refunded: Money(refundedMinor, _eur, 2)),
    ],
  );

  @override
  Future<AdminPaymentPage> payments(AdminPaymentQuery query) async {
    queries.add(query);
    final items = query.text.isEmpty || query.text.contains('Amina') ? [_flight] : <AdminPaymentSummary>[];
    return AdminPaymentPage(items: items, total: items.length, page: query.page, pageSize: query.pageSize);
  }

  AdminPaymentDetail _detail() => AdminPaymentDetail(
    summary: _flight,
    quantity: 1,
    refundable: Money(9500 - refundedMinor, _eur, 2),
    refunds: [
      if (refundedMinor > 0)
        RefundEntry(
          id: 're_1',
          amount: Money(refundedMinor, _eur, 2),
          status: 'succeeded',
          createdAt: DateTime.utc(2026, 12, 2),
          requestedBy: 'uid-device-7',
        ),
    ],
    history: const [],
  );

  @override
  Future<AdminPaymentDetail> payment(String id) async => _detail();

  @override
  Future<AdminPaymentDetail> refund(
    String id, {
    int? amountMinor,
    RefundReason reason = RefundReason.requestedByCustomer,
    String note = '',
    required String requestId,
  }) async {
    refunds.add((id, amountMinor, reason));
    refundedMinor += amountMinor ?? 9500 - refundedMinor;
    return _detail();
  }
}

Widget _app(TravelDataStore store, Widget page) => TravelDataScope(
  store: store,
  child: MaterialApp(theme: NomadTheme.light(), home: page),
);

NomadSession _session(UserRole role) => NomadSession(userId: 'u_1', displayName: 'Amina', role: role);

void main() {
  late TravelDataStore store;

  setUp(() => store = TravelDataStore());
  tearDown(() {
    store.dispose();
    BookingPayments.gateway = null;
    BookingPayments.admin = null;
    BookingPayments.session = null;
  });

  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(1440, 9000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('admin tools appear on Bookings for admins only', (tester) async {
    tall(tester);
    final session = ValueNotifier<NomadSession?>(_session(UserRole.traveller));
    BookingPayments.session = session;
    await tester.pumpWidget(_app(store, const BookingsHome()));
    await tester.pumpAndSettle();
    expect(find.text('Payment management'), findsNothing);
    expect(find.text('Pack catalogue'), findsNothing);

    session.value = _session(UserRole.admin);
    await tester.pumpAndSettle();
    expect(find.text('Payment management'), findsOneWidget);
    expect(find.text('Pack catalogue'), findsOneWidget);
  });

  testWidgets('travellers cannot open the pack catalogue but can still customize packs', (tester) async {
    tall(tester);
    BookingPayments.session = ValueNotifier(_session(UserRole.traveller));
    await tester.pumpWidget(_app(store, const AdminTravelPacksPage()));
    await tester.pumpAndSettle();
    expect(find.text('Administrators only.'), findsOneWidget);
    expect(find.text('Create travel pack'), findsNothing);

    await tester.pumpWidget(_app(store, const TravelPacksPage()));
    await tester.pumpAndSettle();
    expect(find.text('Customize'), findsNWidgets(2));
  });

  testWidgets('a local admin unknown to the payments server is shown how to register', (tester) async {
    tall(tester);
    final admin = FakeAdmin(registered: false);
    BookingPayments.gateway = admin;
    BookingPayments.admin = admin;
    await tester.pumpWidget(_app(store, const PaymentAdminPage()));
    await tester.pumpAndSettle();
    expect(find.text('Not a payments administrator.'), findsOneWidget);
    expect(find.text('uid-device-7'), findsOneWidget);
    expect(find.text('Total revenue'), findsNothing);
    expect(admin.queries, isEmpty);
  });

  testWidgets('registered admins see statistics, transactions, search and can refund', (tester) async {
    tall(tester);
    final admin = FakeAdmin();
    BookingPayments.gateway = admin;
    BookingPayments.admin = admin;
    await tester.pumpWidget(_app(store, const PaymentAdminPage()));
    await tester.pumpAndSettle();

    // Statistics from the server.
    expect(find.text('Total revenue'), findsOneWidget);
    expect(find.text('€95.00'), findsWidgets);
    expect(find.bySemanticsLabel('Pending: 2'), findsOneWidget);
    expect(find.bySemanticsLabel('Failed: 1'), findsOneWidget);

    // The transactions table.
    expect(find.text('Stripe reference'), findsWidgets);
    expect(find.text('Amina'), findsOneWidget);
    expect(find.text('1 payment · page 1 of 1'), findsOneWidget);

    // Search goes to the server (debounced).
    await tester.enterText(find.byType(TextField).first, 'nobody');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(admin.queries.last.text, 'nobody');
    expect(find.text('No payments match.'), findsOneWidget);
    await tap(tester, find.text('Clear filters'));
    expect(find.text('Amina'), findsOneWidget);

    // Details and a partial refund.
    await tap(tester, find.text('View'));
    expect(find.text('Payment details'), findsOneWidget);
    expect(find.text('pi_3Rflight'), findsWidgets);
    await tap(tester, find.text('Refund'));
    await tap(tester, find.text('Partial refund'));
    await tester.enterText(
      find.descendant(
        of: find.ancestor(of: find.text('Amount (EUR)'), matching: find.byType(NomadTextField)),
        matching: find.byType(TextField),
      ),
      '20',
    );
    await tap(tester, find.text('Continue'));
    expect(find.text('Refund €20.00?'), findsOneWidget);
    await tap(tester, find.text('Refund').last);

    expect(admin.refunds.single.$2, 2000);
    expect(find.textContaining('Refund of €20.00 accepted by Stripe'), findsOneWidget);
    expect(find.text('Still refundable'), findsOneWidget);
    expect(find.text('€75.00'), findsWidgets);
  });

  testWidgets('a refund above what is left is stopped before reaching the server', (tester) async {
    tall(tester);
    final admin = FakeAdmin();
    BookingPayments.gateway = admin;
    BookingPayments.admin = admin;
    await tester.pumpWidget(_app(store, const PaymentAdminPage()));
    await tester.pumpAndSettle();
    await tap(tester, find.text('View'));
    await tap(tester, find.text('Refund'));
    await tap(tester, find.text('Partial refund'));
    await tester.enterText(
      find.descendant(
        of: find.ancestor(of: find.text('Amount (EUR)'), matching: find.byType(NomadTextField)),
        matching: find.byType(TextField),
      ),
      '120',
    );
    await tap(tester, find.text('Continue'));
    expect(find.text('At most €95.00 can still be refunded.'), findsOneWidget);
    expect(admin.refunds, isEmpty);
  });
}
