import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/ai/budget_assistant_page.dart';
import 'package:module_bookings/src/ai/pack_recommendations_page.dart';
import 'package:module_bookings/src/payments/booking_payments.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _tnd = 'TND';
Money _tndMoney(int minor) => Money(minor, _tnd, 3);

/// The NOMAD server, as the assistants see it.
class FakeServer implements PaymentGateway, TravelAssistant {
  BudgetRequest? budgetRequest;
  String? packRequest;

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
  Future<BudgetAnalysis> analyzeBudget(BudgetRequest request) async {
    budgetRequest = request;
    return BudgetAnalysis(
      budget: _tndMoney(1500000),
      total: _tndMoney(1650000),
      confirmed: _tndMoney(1150000),
      estimated: _tndMoney(500000),
      remaining: _tndMoney(-150000),
      breakdown: [
        BudgetShare(kind: CostKind.transport, total: _tndMoney(450000), shareOfCost: 27.3, shareOfBudget: 30),
        BudgetShare(kind: CostKind.stay, total: _tndMoney(700000), shareOfCost: 42.4, shareOfBudget: 46.7),
      ],
      excluded: const [],
      alternatives: [
        BudgetAlternative(
          id: 'stay-cheap',
          kind: PayableKind.stay,
          title: 'Galata hostel',
          detail: 'Istanbul · 5 nights',
          cost: _tndMoney(400000),
          saving: _tndMoney(300000),
          replaces: 'Hotel in Sultanahmet',
          recommended: true,
        ),
      ],
      summary: 'Your trip exceeds your budget by 150.000 TND.',
      answer: 'Not with 1,000 TND: you would be 650 TND short.',
      recommendations: const ['Choose a cheaper accommodation option.'],
      aiPowered: true,
    );
  }

  @override
  Future<PackRecommendations> recommendPacks(String request, {int? travelers}) async {
    packRequest = request;
    return PackRecommendations(
      travelers: 2,
      understood: const ['Tunisia', 'beach', '7 days', '2 travellers', 'budget 2000 TND'],
      aiPowered: true,
      results: [
        PackRecommendation(
          offer: PaymentOffer(
            id: 'pack-hammamet',
            kind: PayableKind.pack,
            title: 'Hammamet Beach Package',
            price: _tndMoney(875000),
            destination: 'Hammamet, Tunisia',
            durationDays: 7,
            includesTransport: true,
            includesAccommodation: true,
          ),
          total: _tndMoney(1750000),
          match: PackMatch.strong,
          reason: 'It matches your budget and has accommodation near the beach.',
          fitsBudget: true,
        ),
      ],
    );
  }
}

Widget _app(TravelDataStore store, Widget page) => TravelDataScope(
  store: store,
  child: MaterialApp(theme: NomadTheme.light(), home: page),
);

TripPlan _istanbul({double budget = 1500, String? packId}) => TripPlan(
  id: 'trip-1',
  title: 'Istanbul',
  departureCity: 'Tunis',
  destination: 'Istanbul',
  startDate: DateTime(2027, 5, 1),
  endDate: DateTime(2027, 5, 6),
  numberOfTravelers: 1,
  budget: budget,
  currency: _tnd,
  travelPackId: packId,
  items: const [
    ItineraryItem(
      id: 'i1',
      title: 'Food & visits',
      itemType: ItineraryItemType.activity,
      location: 'Istanbul',
      estimatedCost: 500,
    ),
  ],
);

void main() {
  late TravelDataStore store;
  late FakeServer server;

  setUp(() {
    store = TravelDataStore();
    server = FakeServer();
    BookingPayments.gateway = server;
    BookingPayments.assistant = server;
  });
  tearDown(() {
    store.dispose();
    BookingPayments.gateway = null;
    BookingPayments.assistant = null;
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

  Finder input(String label) => find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
    matching: find.byType(TextField),
  );

  test('a trip’s costs: linked bookings, the pack and unbooked estimates, not cancelled ones', () {
    store
      ..saveTrip(_istanbul(packId: 'pack-lisbon'))
      ..saveTransport(
        TransportReservation(
          id: 't1',
          passengerName: 'Amina',
          departure: 'Tunis',
          arrival: 'Istanbul',
          departureDate: DateTime(2027, 5, 1, 8),
          arrivalDate: DateTime(2027, 5, 1, 11),
          transportType: 'Flight',
          transportId: 'tr-ist',
          bookingReference: 'NMD-1',
          totalPrice: 450,
          currency: _tnd,
          tripPlanId: 'trip-1',
        ),
      )
      ..saveTransport(
        TransportReservation(
          id: 't2',
          passengerName: 'Amina',
          departure: 'Istanbul',
          arrival: 'Tunis',
          departureDate: DateTime(2027, 5, 6, 8),
          arrivalDate: DateTime(2027, 5, 6, 11),
          transportType: 'Flight',
          bookingReference: 'X',
          totalPrice: 400,
          currency: _tnd,
          status: ReservationStatus.cancelled,
          tripPlanId: 'trip-1',
        ),
      )
      ..saveAirbnb(
        AirbnbReservation(
          id: 'a1',
          propertyName: 'Hotel in Sultanahmet',
          location: 'Istanbul',
          checkIn: DateTime(2027, 5, 1),
          checkOut: DateTime(2027, 5, 6),
          numberOfGuests: 1,
          numberOfRooms: 1,
          pricePerNight: 140,
          bookingReference: 'H1',
          currency: _tnd,
          status: ReservationStatus.pending,
          tripPlanId: 'trip-1',
        ),
      );
    final items = tripBudgetItems(store, store.tripPlans.single);
    expect(items.map((i) => (i.kind, i.label, i.amount, i.confirmed, i.offerId)).toList(), [
      (CostKind.transport, 'Tunis → Istanbul', 450.0, true, 'tr-ist'),
      (CostKind.stay, 'Hotel in Sultanahmet', 700.0, false, null),
      (CostKind.pack, 'Lisbon city break', 420.0, false, 'pack-lisbon'),
      (CostKind.other, 'Food & visits', 500.0, false, null),
    ]);
    expect(items[1].nights, 5);
  });

  testWidgets('budget assistant: sends the trip and budget, shows the server’s analysis', (tester) async {
    tall(tester);
    store.saveTrip(_istanbul());
    await tester.pumpWidget(_app(store, const BudgetAssistantPage(tripId: 'trip-1')));
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(input('Your total budget (TND)')).controller!.text, '1500');
    expect(find.text('Other costs · Food & visits'), findsOneWidget);
    await tester.enterText(input('Ask the assistant'), 'Can I organize this trip with 1,000 TND?');
    await tap(tester, find.text('Analyze my budget'));

    final sent = server.budgetRequest!;
    expect((sent.budget, sent.currency, sent.destination, sent.items.length), (1500.0, 'TND', 'Istanbul', 1));
    expect(sent.question, 'Can I organize this trip with 1,000 TND?');

    expect(find.text('Estimated total trip cost'), findsOneWidget);
    expect(find.text('TND 1650.000'), findsOneWidget);
    expect(find.text('Budget exceeded'), findsOneWidget);
    expect(find.text('Budget alert: your planned costs are TND 150.000 over your budget.'), findsOneWidget);
    expect(find.text('AI recommendation'), findsOneWidget);
    expect(find.text('Not with 1,000 TND: you would be 650 TND short.'), findsOneWidget);
    expect(find.text('• Choose a cheaper accommodation option.'), findsOneWidget);
    expect(find.text('Galata hostel'), findsOneWidget);
    expect(find.text('SUGGESTED'), findsOneWidget);
    expect(find.text('Book this instead'), findsOneWidget);
  });

  testWidgets('trip details: an over-budget alert and the assistant button', (tester) async {
    tall(tester);
    store.saveTrip(_istanbul(budget: 300));
    await tester.pumpWidget(_app(store, const TripPlanDetailsPage(tripId: 'trip-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Over budget by'), findsOneWidget);
    await tap(tester, find.text('AI budget assistant'));
    expect(find.text('AI BUDGET ASSISTANT'), findsOneWidget);
  });

  testWidgets('pack recommendations: ranked real packs, then Customize with the travellers', (tester) async {
    tall(tester);
    await tester.pumpWidget(_app(store, const TravelPacksPage()));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Find a pack with AI'));

    await tester.enterText(input('Your ideal trip'), '7-day beach vacation in Tunisia for two people, 2,000 TND');
    await tap(tester, find.text('Find packs'));
    expect(server.packRequest, '7-day beach vacation in Tunisia for two people, 2,000 TND');
    expect(find.text('Understood: Tunisia · beach · 7 days · 2 travellers · budget 2000 TND'), findsOneWidget);
    expect(find.text('Hammamet Beach Package'), findsOneWidget);
    expect(find.text('Strong match'), findsOneWidget);
    expect(find.text('TND 1750.000 for 2 travellers · within budget'), findsOneWidget);
    expect(find.text('7 days · Hammamet, Tunisia · accommodation and transport included'), findsOneWidget);

    await tap(tester, find.text('Customize'));
    expect(find.text('Create trip plan'), findsOneWidget);
    expect(tester.widget<TextField>(input('Travelers')).controller!.text, '2');
    expect(tester.widget<TextField>(input('Destination')).controller!.text, 'Hammamet, Tunisia');
  });

  testWidgets('without the NOMAD server the assistants say why', (tester) async {
    tall(tester);
    BookingPayments.gateway = null;
    BookingPayments.assistant = null;
    await tester.pumpWidget(_app(store, const PackRecommendationsPage()));
    await tester.pumpAndSettle();
    await tester.enterText(input('Your ideal trip'), 'A city break');
    await tap(tester, find.text('Find packs'));
    expect(find.text('This build has no online payment. You can still add bookings by hand.'), findsOneWidget);
  });
}
