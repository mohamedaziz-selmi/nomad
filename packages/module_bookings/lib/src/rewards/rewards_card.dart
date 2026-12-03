import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../payments/booking_payments.dart';
import 'rewards_page.dart';
import 'rewards_widgets.dart';

/// Nomad Rewards on the Bookings page: rank, points, progress to the next
/// rank and the discounts the points already pay for. Every figure comes from
/// the server. Hidden when this build has no rewards (no online payment).
class NomadRewardsCard extends StatefulWidget {
  const NomadRewardsCard({super.key, this.loyalty});

  /// Tests pass their own; by default the app's.
  final LoyaltyService? loyalty;

  @override
  State<NomadRewardsCard> createState() => _NomadRewardsCardState();
}

class _NomadRewardsCardState extends State<NomadRewardsCard> {
  LoyaltyService? get _loyalty => widget.loyalty ?? BookingPayments.availableLoyalty;
  late Future<LoyaltyWallet>? _wallet = _load();

  Future<LoyaltyWallet>? _load() => _loyalty?.wallet(account: BookingPayments.loyaltyAccount);

  @override
  void initState() {
    super.initState();
    // Another account signs in: its own points. A payment confirmed: new points.
    BookingPayments.session?.addListener(_reload);
    BookingPayments.rewardsChanged.addListener(_reload);
  }

  @override
  void dispose() {
    BookingPayments.session?.removeListener(_reload);
    BookingPayments.rewardsChanged.removeListener(_reload);
    super.dispose();
  }

  void _reload() => setState(() {
    _wallet = _load();
  });

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RewardsPage(loyalty: _loyalty)));
    if (mounted) _reload(); // points may have changed
  }

  @override
  Widget build(BuildContext context) {
    final future = _wallet;
    if (future == null) return const SizedBox.shrink();
    final c = context.nomadColors;
    return NomadCard(
      padding: const EdgeInsets.all(14),
      child: FutureBuilder<LoyaltyWallet>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const NomadText('Nomad Rewards', spec: NomadTypeTokens.titleM),
                const SizedBox(height: 6),
                RewardsProblem(message: rewardsProblem(snapshot.error!), onRetry: _reload),
              ],
            );
          }
          final wallet = snapshot.data;
          if (wallet == null) return const NomadSkeleton(lines: 3);
          final next = wallet.nextTier;
          final color = tierColor(context, wallet.tier.id);
          return Semantics(
            container: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    RankBadge(tier: wallet.tier),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          NomadText('NOMAD REWARDS', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                          NomadText(wallet.tier.name, spec: NomadTypeTokens.titleM),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        NomadText(formatXp(wallet.availablePoints), spec: NomadTypeTokens.titleL),
                        NomadText('available', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                AnimatedPointsBar(value: wallet.progress, color: color),
                const SizedBox(height: 6),
                NomadText(
                  next == null
                      ? 'Top rank reached: ${formatXp(wallet.lifetimePoints)} earned in total.'
                      : '${formatXp(wallet.pointsToNextTier)} to ${next.name} '
                            '(${formatXp(next.minLifetimePoints)}) · ${(wallet.progress * 100).round()}%',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
                if (wallet.pendingPoints > 0) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(Icons.schedule_rounded, size: 16, color: c.accentMeadow),
                      const SizedBox(width: 6),
                      Expanded(
                        child: NomadText(
                          '${signedXp(wallet.pendingPoints)} on the way · added after your '
                          '${wallet.pendingBookings == 1 ? 'trip' : 'trips'}',
                          spec: NomadTypeTokens.bodyS,
                          color: c.accentMeadow,
                        ),
                      ),
                    ],
                  ),
                ],
                if (wallet.reservedPoints > 0) ...[
                  const SizedBox(height: 2),
                  NomadText(
                    '${formatXp(wallet.reservedPoints)} held for a checkout in progress',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkTertiary,
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(Icons.local_offer_outlined, size: 18, color: c.inkSecondary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: NomadText(
                        wallet.lifetimePoints == 0 && wallet.pendingPoints == 0
                            ? 'Earn points on every catalogue booking you pay online.'
                            : wallet.rewardsAvailable == 0
                            ? 'No discount unlocked yet. Keep booking to earn more.'
                            : '${wallet.rewardsAvailable} discount${wallet.rewardsAvailable == 1 ? '' : 's'} '
                                  'available: use ${wallet.rewardsAvailable == 1 ? 'it' : 'one'} when you pay.',
                        spec: NomadTypeTokens.bodyS,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                NomadButton.secondary(
                  key: const Key('view-rewards'),
                  label: 'View Rewards',
                  expand: true,
                  onPressed: _open,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
