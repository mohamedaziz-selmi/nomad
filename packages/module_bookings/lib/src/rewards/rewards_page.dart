import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../payments/booking_payments.dart';
import 'rewards_widgets.dart';

/// Everything about Nomad Rewards: rank and points, discounts, points history,
/// achievements and challenges, and what each rank brings.
class RewardsPage extends StatefulWidget {
  const RewardsPage({super.key, this.loyalty});

  final LoyaltyService? loyalty;

  @override
  State<RewardsPage> createState() => _RewardsPageState();
}

class _RewardsData {
  const _RewardsData(this.wallet, this.rewards, this.history, this.tiers, this.achievements, this.challenges);

  final LoyaltyWallet wallet;
  final List<LoyaltyReward> rewards;
  final List<LoyaltyTransaction> history;
  final List<LoyaltyTier> tiers;
  final List<LoyaltyGoal> achievements;
  final LoyaltyChallenges challenges;
}

class _RewardsPageState extends State<RewardsPage> {
  LoyaltyService? get _loyalty => widget.loyalty ?? BookingPayments.availableLoyalty;
  late Future<_RewardsData>? _data = _load();

  @override
  void initState() {
    super.initState();
    BookingPayments.rewardsChanged.addListener(_refresh);
  }

  @override
  void dispose() {
    BookingPayments.rewardsChanged.removeListener(_refresh);
    super.dispose();
  }

  Future<_RewardsData>? _load() {
    final loyalty = _loyalty;
    if (loyalty == null) return null;
    final account = BookingPayments.loyaltyAccount;
    return () async {
      final results = await Future.wait<Object>([
        loyalty.wallet(account: account),
        loyalty.rewards(account: account),
        loyalty.history(account: account),
        loyalty.tiers(),
        loyalty.achievements(account: account),
        loyalty.challenges(account: account),
      ]);
      return _RewardsData(
        results[0] as LoyaltyWallet,
        results[1] as List<LoyaltyReward>,
        results[2] as List<LoyaltyTransaction>,
        results[3] as List<LoyaltyTier>,
        results[4] as List<LoyaltyGoal>,
        results[5] as LoyaltyChallenges,
      );
    }();
  }

  void _refresh() => setState(() {
    _data = _load();
  });

  Future<void> _pullToRefresh() async {
    _refresh();
    // The indicator stays until the reload ends; errors show on the page.
    await _data?.then((_) {}, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    final future = _data;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: RefreshIndicator(
        onRefresh: _pullToRefresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            NomadSliverAppBar(
              kicker: 'NOMAD REWARDS',
              title: 'Rewards',
              onBack: () => Navigator.of(context).maybePop(),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(margin, 8, margin, 32 + MediaQuery.paddingOf(context).bottom),
              sliver: future == null
                  ? SliverToBoxAdapter(
                      child: NomadText(
                        BookingPayments.unavailableMessage,
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                    )
                  : FutureBuilder<_RewardsData>(
                      future: future,
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return SliverToBoxAdapter(
                            child: RewardsProblem(message: rewardsProblem(snapshot.error!), onRetry: _refresh),
                          );
                        }
                        final data = snapshot.data;
                        if (data == null) return const SliverToBoxAdapter(child: NomadSkeleton(lines: 6));
                        return SliverList.list(children: _sections(context, data));
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _sections(BuildContext context, _RewardsData data) {
    final c = context.nomadColors;
    final wallet = data.wallet;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 10),
      child: NomadText(text, spec: NomadTypeTokens.titleM),
    );
    return [
      // ---------------------------------------------------------------- overview
      NomadCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                RankBadge(tier: wallet.tier, size: 56),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText('YOUR RANK', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                      NomadText(wallet.tier.name, spec: NomadTypeTokens.titleL),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _Figure(label: 'Available', value: formatXp(wallet.availablePoints)),
                ),
                Expanded(
                  child: _Figure(label: 'Earned in total', value: formatXp(wallet.lifetimePoints)),
                ),
                if (wallet.pendingPoints > 0)
                  Expanded(
                    child: _Figure(label: 'On the way', value: formatXp(wallet.pendingPoints)),
                  ),
                if (wallet.reservedPoints > 0)
                  Expanded(
                    child: _Figure(label: 'Held', value: formatXp(wallet.reservedPoints)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            AnimatedPointsBar(value: wallet.progress, color: tierColor(context, wallet.tier.id)),
            const SizedBox(height: 6),
            NomadText(
              wallet.nextTier == null
                  ? 'You’ve reached the top rank.'
                  : '${formatXp(wallet.pointsToNextTier)} more to ${wallet.nextTier!.name}. '
                        'Rank follows the points you’ve earned; spending them never lowers it.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
          ],
        ),
      ),

      // ---------------------------------------------------------------- campaigns
      for (final campaign in data.challenges.campaigns) ...[
        const SizedBox(height: 12),
        DecoratedBox(
          decoration: BoxDecoration(color: c.stateSelectedBg, borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(rewardIcon('bolt'), color: c.stateSelectedFg),
                const SizedBox(width: 10),
                Expanded(
                  child: NomadText(
                    '${campaign.title}: ×${campaign.multiplier.toStringAsFixed(campaign.multiplier % 1 == 0 ? 0 : 1)} points'
                    '${campaign.endsAt == null ? '' : ' until ${_day(campaign.endsAt!)}'}',
                    spec: NomadTypeTokens.bodyS,
                    color: c.stateSelectedFg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],

      // ---------------------------------------------------------------- rewards
      heading('Available rewards'),
      if (data.rewards.isEmpty)
        NomadText('No rewards right now.', spec: NomadTypeTokens.bodyS, color: c.inkSecondary)
      else
        for (final reward in data.rewards) _RewardTile(reward: reward),
      NomadText(
        'Choose a reward when you pay for a catalogue booking. Points are only spent once the payment goes through.',
        spec: NomadTypeTokens.labelMicro,
        color: c.inkTertiary,
      ),

      // ---------------------------------------------------------------- achievements
      heading('Achievements'),
      for (final goal in [...data.achievements, ...data.challenges.challenges]) _GoalTile(goal: goal),

      // ---------------------------------------------------------------- history
      heading('Points history'),
      if (data.history.isEmpty)
        const NomadEmptyState(
          title: 'No points yet.',
          message:
              'Points arrive when a paid booking is complete: after your journey, after your stay, or once a pack is paid. '
              'Bookings still to come show as “on the way”.',
        )
      else
        for (final t in data.history) _HistoryTile(transaction: t),

      // ---------------------------------------------------------------- benefits
      heading('Membership benefits'),
      for (final tier in data.tiers)
        _TierTile(
          tier: tier,
          reached: wallet.lifetimePoints >= tier.minLifetimePoints,
          current: tier.id == wallet.tier.id,
        ),
    ];
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _day(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      NomadText(label.toUpperCase(), spec: NomadTypeTokens.labelMicro, color: context.nomadColors.inkTertiary),
      const SizedBox(height: 2),
      NomadText(value, spec: NomadTypeTokens.titleM),
    ],
  );
}

class _RewardTile extends StatelessWidget {
  const _RewardTile({required this.reward});

  final LoyaltyReward reward;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final kinds = reward.eligibleKinds.length == PayableKind.values.length
        ? 'Any booking'
        : reward.eligibleKinds
              .map(
                (k) => switch (k) {
                  PayableKind.transport => 'Transport',
                  PayableKind.stay => 'Stays',
                  PayableKind.pack => 'Packs',
                },
              )
              .join(', ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: NomadCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.local_offer_rounded, color: reward.affordable ? c.accentMeadow : c.inkTertiary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText(reward.name, spec: NomadTypeTokens.titleM),
                  NomadText(
                    '${formatXp(reward.pointsRequired)} · $kinds'
                    '${reward.expiresAt == null ? '' : ' · until ${_day(reward.expiresAt!)}'}',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                ],
              ),
            ),
            NomadText(
              reward.affordable ? 'Unlocked' : '${formatXp(reward.pointsShort)} to go',
              spec: NomadTypeTokens.labelMicro,
              color: reward.affordable ? c.accentMeadow : c.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _GoalTile extends StatelessWidget {
  const _GoalTile({required this.goal});

  final LoyaltyGoal goal;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: NomadCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: goal.completed ? c.stateSelectedBg : c.surfaceSunken,
              ),
              child: Icon(rewardIcon(goal.badge), color: goal.completed ? c.stateSelectedFg : c.inkTertiary, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText(goal.title, spec: NomadTypeTokens.titleM),
                  NomadText(goal.description, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                  if (!goal.completed && goal.target != null) ...[
                    const SizedBox(height: 6),
                    AnimatedPointsBar(value: goal.progress, height: 6),
                    const SizedBox(height: 2),
                    NomadText(
                      '${goal.current} / ${goal.target}',
                      spec: NomadTypeTokens.labelMicro,
                      color: c.inkTertiary,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            NomadText(
              goal.completed ? 'Done' : '+${goal.rewardPoints}',
              spec: NomadTypeTokens.labelMicro,
              color: goal.completed ? c.accentMeadow : c.inkSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.transaction});

  final LoyaltyTransaction transaction;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final t = transaction;
    final (label, icon) = switch (t.type) {
      LoyaltyTransactionType.earn => ('Earned', Icons.add_circle_outline_rounded),
      LoyaltyTransactionType.bonus => ('Bonus', Icons.auto_awesome_rounded),
      LoyaltyTransactionType.redeem => ('Redeemed', Icons.local_offer_outlined),
      LoyaltyTransactionType.redeemReturn => ('Returned', Icons.undo_rounded),
      LoyaltyTransactionType.refundReversal => ('Reversed', Icons.remove_circle_outline_rounded),
      LoyaltyTransactionType.expire => ('Expired', Icons.hourglass_bottom_rounded),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.lineHairline)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 20, color: t.points >= 0 ? c.accentMeadow : c.inkTertiary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The reference is on the line below; the server also appends it to some descriptions.
                  NomadText(
                    '$label · ${switch (t.bookingReference) {
                      final ref? when t.description.endsWith(' · $ref') => t.description.substring(0, t.description.length - ref.length - 3),
                      _ => t.description,
                    }}',
                    spec: NomadTypeTokens.bodyS,
                    maxLines: 2,
                  ),
                  NomadText(
                    [_day(t.createdAt), ?t.bookingReference].join(' · '),
                    spec: NomadTypeTokens.labelMicro,
                    color: c.inkTertiary,
                  ),
                ],
              ),
            ),
            NomadText(
              signedXp(t.points),
              spec: NomadTypeTokens.bodyS,
              color: t.points >= 0 ? c.accentMeadow : c.inkSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _TierTile extends StatelessWidget {
  const _TierTile({required this.tier, required this.reached, required this.current});

  final LoyaltyTier tier;
  final bool reached;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: reached ? 1 : 0.7,
        child: NomadCard(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RankBadge(tier: tier, size: 38, locked: !reached),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: NomadText(tier.name, spec: NomadTypeTokens.titleM)),
                        NomadText(
                          current ? 'Your rank' : (reached ? 'Reached' : 'From ${formatXp(tier.minLifetimePoints)}'),
                          spec: NomadTypeTokens.labelMicro,
                          color: current ? c.accentMeadow : c.inkTertiary,
                        ),
                      ],
                    ),
                    for (final benefit in tier.benefits)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              reached ? Icons.check_rounded : Icons.lock_outline_rounded,
                              size: 16,
                              color: c.inkTertiary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(child: NomadText(benefit, spec: NomadTypeTokens.bodyS)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
