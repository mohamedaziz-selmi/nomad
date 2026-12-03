import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/payments/booking_payments.dart';
import 'package:module_bookings/src/payments/payment_panel.dart';
import 'package:module_bookings/src/rewards/rewards_card.dart';
import 'package:module_bookings/src/rewards/rewards_page.dart';
import 'package:module_bookings/src/rewards/rewards_widgets.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'payment_flow_test.dart' show FakeGateway;

const _explorer = LoyaltyTier(
  id: 'explorer',
  name: 'Explorer',
  minLifetimePoints: 0,
  badge: 'compass',
  benefits: ['Earn points'],
);
const _adventurer = LoyaltyTier(
  id: 'adventurer',
  name: 'Adventurer',
  minLifetimePoints: 1000,
  badge: 'backpack',
  benefits: ['Exclusive offers'],
);

LoyaltyReward _reward(String id, int points, {bool eligible = true, String? reason, int discount = 0}) => LoyaltyReward(
  id: id,
  name: '$id off',
  description: '',
  pointsRequired: points,
  isPercent: true,
  discountValue: 5,
  eligibleKinds: PayableKind.values.toSet(),
  affordable: eligible,
  pointsShort: eligible ? 0 : points - 1250,
  eligible: eligible,
  reason: reason,
  discount: Money(discount, 'USD', 2),
);

/// The server's answers, as the app would receive them.
class FakeLoyalty implements LoyaltyService {
  FakeLoyalty({this.available = 1250, this.lifetime = 1250});

  int available;
  int lifetime;
  int pending = 0;
  Object? failWallet;
  final previews = <String?>[];

  @override
  Future<LoyaltyWallet> wallet({String? account}) async {
    if (failWallet != null) throw failWallet!;
    return LoyaltyWallet(
      availablePoints: available,
      lifetimePoints: lifetime,
      reservedPoints: 0,
      tier: lifetime >= 1000 ? _adventurer : _explorer,
      nextTier: lifetime >= 1000 ? null : _adventurer,
      pointsToNextTier: lifetime >= 1000 ? 0 : 1000 - lifetime,
      progress: lifetime >= 1000 ? 1 : lifetime / 1000,
      rewardsAvailable: available >= 1000 ? 1 : 0,
      pendingPoints: pending,
      pendingBookings: pending > 0 ? 1 : 0,
    );
  }

  @override
  Future<List<LoyaltyTransaction>> history({String? account}) async => [
    LoyaltyTransaction(
      id: 't1',
      type: LoyaltyTransactionType.earn,
      points: 840,
      description: 'Travel pack booking',
      createdAt: DateTime(2026, 11, 2),
      bookingKind: PayableKind.pack,
      bookingReference: 'NMD-7KQ2XD',
    ),
    LoyaltyTransaction(
      id: 't2',
      type: LoyaltyTransactionType.redeem,
      points: -1000,
      description: 'Stay discount',
      createdAt: DateTime(2026, 11, 3),
    ),
  ];

  @override
  Future<List<LoyaltyReward>> rewards({String? account}) async => [
    _reward('5%', 1000),
    _reward('10%', 2000, eligible: false),
  ];

  @override
  Future<List<LoyaltyTier>> tiers() async => const [_explorer, _adventurer];

  @override
  Future<List<LoyaltyGoal>> achievements({String? account}) async => [
    const LoyaltyGoal(
      id: 'welcome',
      title: 'Welcome',
      description: 'First booking',
      badge: 'sparkles',
      rewardPoints: 100,
      current: 1,
      target: 1,
      completed: true,
    ),
    const LoyaltyGoal(
      id: 'three',
      title: 'Seasoned traveller',
      description: 'Three bookings',
      badge: 'medal',
      rewardPoints: 150,
      current: 1,
      target: 3,
      completed: false,
    ),
  ];

  @override
  Future<LoyaltyChallenges> challenges({String? account}) async => const LoyaltyChallenges(
    challenges: [],
    campaigns: [LoyaltyCampaign(id: 'double', title: 'Double points', description: '', multiplier: 2)],
  );

  @override
  Future<CheckoutPreview> preview(PaymentRequest request, {String? account, String? rewardId}) async {
    previews.add(rewardId);
    final discount = rewardId == '5%' ? 2100 : 0;
    return CheckoutPreview(
      listPrice: const Money(42000, 'USD', 2),
      discount: Money(discount, 'USD', 2),
      payable: Money(42000 - discount, 'USD', 2),
      rewardId: rewardId,
      pointsCost: rewardId == null ? 0 : 1000,
      pointsEstimate: rewardId == null ? 840 : 798,
      availablePoints: available,
      availableAfter: available - (rewardId == null ? 0 : 1000),
      lifetimeAfterCompletion: lifetime + 840,
      rewards: [
        _reward('5%', 1000, discount: 2100),
        _reward('10%', 2000, eligible: false, reason: 'You don’t have enough points for this reward.'),
      ],
    );
  }
}

Widget _app(Widget child) => MaterialApp(
  theme: NomadTheme.light(),
  home: Scaffold(
    body: ListView(padding: const EdgeInsets.all(16), children: [child]),
  ),
);

void main() {
  setUp(() {
    BookingPayments.gateway = null;
    BookingPayments.loyalty = null;
    BookingPayments.session = null;
  });

  test('points read as XP with thousands separators', () {
    expect(formatXp(1250), '1,250 XP');
    expect(signedXp(100), '+100 XP');
    expect(signedXp(-1000), '−1,000 XP');
    expect(formatXp(0), '0 XP');
  });

  testWidgets('rewards card: rank, points, progress to the next rank and View Rewards', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final loyalty = FakeLoyalty(available: 625, lifetime: 625);
    await tester.pumpWidget(_app(NomadRewardsCard(loyalty: loyalty)));
    await tester.pumpAndSettle();
    expect(find.text('Explorer'), findsOneWidget);
    expect(find.text('625 XP'), findsOneWidget);
    expect(find.text('375 XP to Adventurer (1,000 XP) · 63%'), findsOneWidget);
    expect(find.text('No discount unlocked yet. Keep booking to earn more.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('view-rewards')));
    await tester.pumpAndSettle();
    expect(find.byType(RewardsPage), findsOneWidget);
  });

  testWidgets('rewards card: a new user, an error with retry, and hidden without rewards', (tester) async {
    final loyalty = FakeLoyalty(available: 0, lifetime: 0);
    await tester.pumpWidget(_app(NomadRewardsCard(loyalty: loyalty)));
    await tester.pumpAndSettle();
    expect(find.text('Earn points on every catalogue booking you pay online.'), findsOneWidget);
    expect(find.text('0 XP'), findsOneWidget);

    loyalty.failWallet = const PaymentException('network', 'Couldn’t reach NOMAD’s server.');
    await tester.pumpWidget(_app(NomadRewardsCard(key: const ValueKey('again'), loyalty: loyalty)));
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t reach NOMAD’s server.'), findsOneWidget);
    loyalty.failWallet = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Explorer'), findsOneWidget);

    // No online payment in this build: no card at all.
    await tester.pumpWidget(_app(const NomadRewardsCard(key: ValueKey('none'))));
    await tester.pumpAndSettle();
    expect(find.text('NOMAD REWARDS'), findsNothing);
  });

  testWidgets('a paid trip shows its points on the way, and the card updates by itself after paying', (tester) async {
    final loyalty = FakeLoyalty(available: 0, lifetime: 0);
    await tester.pumpWidget(_app(NomadRewardsCard(loyalty: loyalty)));
    await tester.pumpAndSettle();
    expect(find.text('0 XP'), findsOneWidget);

    // A transport booking is paid: its 12 XP arrive after the journey.
    loyalty.pending = 12;
    BookingPayments.rewardsChanged.value++;
    await tester.pumpAndSettle();
    expect(find.text('+12 XP on the way · added after your trip'), findsOneWidget);
    expect(find.text('0 XP'), findsOneWidget, reason: 'not spendable until the trip is complete');

    // The trip completes (the server credits it): the card follows.
    loyalty
      ..pending = 0
      ..available = 12
      ..lifetime = 12;
    BookingPayments.rewardsChanged.value++;
    await tester.pumpAndSettle();
    expect(find.text('12 XP'), findsOneWidget);
    expect(find.textContaining('on the way'), findsNothing);
  });

  testWidgets('rewards page: overview, rewards, achievements, history and benefits', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 6000)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: RewardsPage(loyalty: FakeLoyalty()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Adventurer'), findsWidgets);
    expect(find.text('Double points: ×2 points'), findsOneWidget);
    expect(find.text('5% off'), findsOneWidget);
    expect(find.text('UNLOCKED'), findsOneWidget);
    expect(find.text('Seasoned traveller'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('Earned · Travel pack booking'), findsOneWidget);
    expect(find.text('2 NOV 2026 · NMD-7KQ2XD'), findsOneWidget, reason: 'micro labels are upper-cased');
    expect(find.text('+840 XP'), findsOneWidget);
    expect(find.text('−1,000 XP'), findsOneWidget);
    expect(find.text('Membership benefits'), findsOneWidget);
  });

  testWidgets('checkout: choose a reward, see the server’s breakdown, pay with only its id', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 4200)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final gateway = FakeGateway();
    final loyalty = FakeLoyalty();
    BookingPayments.gateway = gateway;
    BookingPayments.loyalty = loyalty;
    PaymentRecord? verified;
    await tester.pumpWidget(
      _app(
        PaymentPanel(
          request: const PaymentRequest(
            kind: PayableKind.pack,
            bookingId: 'trip-1',
            offerId: 'pack-lisbon',
            travelers: 1,
          ),
          status: PaymentStatus.unpaid,
          onVerified: (r) => verified = r,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nomad Rewards'), findsOneWidget);
    expect(find.text('You’ll earn +840 XP once your payment is confirmed · 2,090 XP after that.'), findsOneWidget);

    // Not enough points: can't be chosen.
    final tooMuch = tester.widget<ChoiceChip>(find.byKey(const Key('reward-10%')));
    expect(tooMuch.onSelected, isNull);

    await tester.tap(find.byKey(const Key('reward-5%')));
    await tester.pumpAndSettle();
    expect(loyalty.previews.last, '5%');
    expect(find.text('Points discount (1,000 XP)'), findsOneWidget);
    expect(find.text('−\$21.00'), findsOneWidget);
    expect(find.text('\$399.00'), findsOneWidget);

    final ticks = BookingPayments.rewardsChanged.value;
    await tester.ensureVisible(find.text('Pay now'));
    await tester.tap(find.text('Pay now'));
    await tester.pumpAndSettle();
    expect(BookingPayments.rewardsChanged.value, greaterThan(ticks), reason: 'reward screens reload after paying');
    expect(gateway.paid.single.rewardId, '5%', reason: 'only the reward id is sent');
    expect(verified, isNotNull);
    expect(find.text('+798 XP'), findsOneWidget);
    expect(find.text('Added to your Nomad Rewards now that your pack is paid.'), findsOneWidget);
  });

  testWidgets('checkout without rewards in this build looks as before', (tester) async {
    BookingPayments.gateway = FakeGateway();
    await tester.pumpWidget(
      _app(
        PaymentPanel(
          request: const PaymentRequest(
            kind: PayableKind.pack,
            bookingId: 'trip-1',
            offerId: 'pack-lisbon',
            travelers: 1,
          ),
          status: PaymentStatus.unpaid,
          onVerified: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nomad Rewards'), findsNothing);
    expect(find.textContaining('Total ·'), findsOneWidget);
  });
}
