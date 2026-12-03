import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// "1,250 XP"
String formatXp(int points) {
  final digits = points.abs().toString();
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(',');
    grouped.write(digits[i]);
  }
  return '${points < 0 ? '−' : ''}$grouped XP';
}

/// "+100 XP" / "−1,000 XP"
String signedXp(int points) => points > 0 ? '+${formatXp(points)}' : formatXp(points);

IconData rewardIcon(String badge) => switch (badge) {
  'compass' => Icons.explore_rounded,
  'backpack' => Icons.backpack_rounded,
  'globe' => Icons.public_rounded,
  'crown' => Icons.workspace_premium_rounded,
  'sparkles' => Icons.auto_awesome_rounded,
  'plane' => Icons.flight_rounded,
  'bed' => Icons.hotel_rounded,
  'suitcase' => Icons.luggage_rounded,
  'medal' => Icons.military_tech_rounded,
  'trophy' => Icons.emoji_events_rounded,
  'bolt' => Icons.bolt_rounded,
  'users' => Icons.group_rounded,
  'cake' => Icons.cake_rounded,
  _ => Icons.star_rounded,
};

/// A rank's colour, from the app's own accents (higher ranks warmer).
Color tierColor(BuildContext context, String tierId) {
  final c = context.nomadColors;
  return switch (tierId) {
    'explorer' => c.accentMeadow,
    'adventurer' => c.accentArrow,
    'globetrotter' => c.accentNow,
    _ => c.signalSos,
  };
}

/// Round rank badge.
class RankBadge extends StatelessWidget {
  const RankBadge({super.key, required this.tier, this.size = 44, this.locked = false});

  final LoyaltyTier tier;
  final double size;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final color = locked ? c.inkTertiary : tierColor(context, tier.id);
    return Semantics(
      label: '${tier.name} rank${locked ? ', locked' : ''}',
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: locked ? 0.10 : 0.16),
          border: Border.all(color: color, width: 2),
        ),
        child: Icon(locked ? Icons.lock_rounded : rewardIcon(tier.badge), size: size * 0.5, color: color),
      ),
    );
  }
}

/// Progress that fills in when it first appears (no motion when reduced).
class AnimatedPointsBar extends StatelessWidget {
  const AnimatedPointsBar({super.key, required this.value, this.color, this.height = 10});

  final double value;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0, 1)),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: LinearProgressIndicator(
          value: v,
          minHeight: height,
          color: color ?? c.accentMeadow,
          backgroundColor: c.surfaceSunken,
        ),
      ),
    );
  }
}

/// "+840 XP" that pops in once, for points just confirmed.
class PointsEarnedBanner extends StatelessWidget {
  const PointsEarnedBanner({super.key, required this.points, required this.message});

  final int points;
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.6, end: 1),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 600),
      curve: Curves.elasticOut,
      builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
      child: Semantics(
        liveRegion: true,
        child: DecoratedBox(
          decoration: BoxDecoration(color: c.stateSelectedBg, borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_rounded, color: c.stateSelectedFg),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(signedXp(points), spec: NomadTypeTokens.titleM, color: c.stateSelectedFg),
                      NomadText(message, spec: NomadTypeTokens.bodyS, color: c.stateSelectedFg),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Loading / error-with-retry for reward sections.
class RewardsProblem extends StatelessWidget {
  const RewardsProblem({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      NomadText(message, spec: NomadTypeTokens.bodyS, color: context.nomadColors.inkSecondary),
      const SizedBox(height: 6),
      NomadButton.secondary(label: 'Try again', compact: true, onPressed: onRetry),
    ],
  );
}

String rewardsProblem(Object error) =>
    error is PaymentException ? error.message : 'Couldn’t load your rewards. Check your connection and try again.';
