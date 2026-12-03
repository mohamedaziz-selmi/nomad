import 'package:flutter/foundation.dart';

import 'payments.dart';

/// Nomad Rewards on the NOMAD server: points, ranks, discounts and
/// achievements. Every figure comes from the server; the app only shows them.
/// [account] is the local NOMAD account on this phone (wallets are per account).
abstract interface class LoyaltyService {
  Future<LoyaltyWallet> wallet({String? account});
  Future<List<LoyaltyTransaction>> history({String? account});
  Future<List<LoyaltyReward>> rewards({String? account});
  Future<List<LoyaltyTier>> tiers();
  Future<List<LoyaltyGoal>> achievements({String? account});
  Future<LoyaltyChallenges> challenges({String? account});

  /// The checkout breakdown for a booking, with [rewardId] applied when given:
  /// price, discount, amount to pay and the points it will earn.
  Future<CheckoutPreview> preview(PaymentRequest request, {String? account, String? rewardId});
}

@immutable
class LoyaltyTier {
  const LoyaltyTier({
    required this.id,
    required this.name,
    required this.minLifetimePoints,
    required this.badge,
    this.benefits = const [],
  });

  final String id;
  final String name;
  final int minLifetimePoints;

  /// compass, backpack, globe, crown…
  final String badge;
  final List<String> benefits;
}

@immutable
class LoyaltyWallet {
  const LoyaltyWallet({
    required this.availablePoints,
    required this.lifetimePoints,
    required this.reservedPoints,
    required this.tier,
    required this.pointsToNextTier,
    required this.progress,
    this.nextTier,
    this.rewardsAvailable = 0,
    this.pendingPoints = 0,
    this.pendingBookings = 0,
  });

  final int availablePoints;

  /// Decides the rank; spending never lowers it.
  final int lifetimePoints;

  /// Held by a checkout that isn't paid yet.
  final int reservedPoints;
  final LoyaltyTier tier;
  final LoyaltyTier? nextTier;
  final int pointsToNextTier;

  /// 0…1 towards [nextTier] (1 at the top rank).
  final double progress;

  /// Discounts the available points already pay for.
  final int rewardsAvailable;

  /// On the way: points for paid bookings that aren't complete yet (credited
  /// after the journey or the stay). Not spendable until then.
  final int pendingPoints;
  final int pendingBookings;
}

enum LoyaltyTransactionType { earn, redeem, redeemReturn, bonus, refundReversal, expire }

@immutable
class LoyaltyTransaction {
  const LoyaltyTransaction({
    required this.id,
    required this.type,
    required this.points,
    required this.description,
    required this.createdAt,
    this.bookingKind,
    this.bookingReference,
  });

  final String id;
  final LoyaltyTransactionType type;

  /// Signed: positive added, negative removed.
  final int points;
  final String description;
  final DateTime createdAt;
  final PayableKind? bookingKind;
  final String? bookingReference;
}

@immutable
class LoyaltyReward {
  const LoyaltyReward({
    required this.id,
    required this.name,
    required this.description,
    required this.pointsRequired,
    required this.isPercent,
    required this.discountValue,
    required this.eligibleKinds,
    required this.affordable,
    required this.pointsShort,
    this.expiresAt,
    this.eligible,
    this.reason,
    this.discount,
  });

  final String id;
  final String name;
  final String description;
  final int pointsRequired;

  /// Percent (5 = 5 %) or a fixed amount in major units.
  final bool isPercent;
  final double discountValue;
  final Set<PayableKind> eligibleKinds;
  final DateTime? expiresAt;
  final bool affordable;
  final int pointsShort;

  /// At checkout: usable for this booking, and why not when it isn't.
  final bool? eligible;
  final String? reason;

  /// At checkout: what it takes off this booking.
  final Money? discount;
}

/// The server's checkout figures for one booking.
@immutable
class CheckoutPreview {
  const CheckoutPreview({
    required this.listPrice,
    required this.discount,
    required this.payable,
    required this.pointsCost,
    required this.pointsEstimate,
    required this.availablePoints,
    required this.availableAfter,
    required this.lifetimeAfterCompletion,
    required this.rewards,
    this.rewardId,
  });

  final Money listPrice;
  final Money discount;
  final Money payable;
  final String? rewardId;
  final int pointsCost;

  /// Points this booking earns once complete (on the amount actually paid).
  final int pointsEstimate;
  final int availablePoints;
  final int availableAfter;
  final int lifetimeAfterCompletion;
  final List<LoyaltyReward> rewards;
}

@immutable
class LoyaltyGoal {
  const LoyaltyGoal({
    required this.id,
    required this.title,
    required this.description,
    required this.badge,
    required this.rewardPoints,
    required this.current,
    required this.completed,
    this.target,
    this.completedAt,
    this.endsAt,
  });

  final String id;
  final String title;
  final String description;
  final String badge;
  final int rewardPoints;
  final int current;
  final int? target;
  final bool completed;
  final DateTime? completedAt;
  final DateTime? endsAt;

  double get progress => target == null || target == 0 ? (completed ? 1 : 0) : (current / target!).clamp(0, 1);
}

@immutable
class LoyaltyCampaign {
  const LoyaltyCampaign({
    required this.id,
    required this.title,
    required this.description,
    required this.multiplier,
    this.endsAt,
  });

  final String id;
  final String title;
  final String description;
  final double multiplier;
  final DateTime? endsAt;
}

@immutable
class LoyaltyChallenges {
  const LoyaltyChallenges({required this.challenges, required this.campaigns});

  final List<LoyaltyGoal> challenges;
  final List<LoyaltyCampaign> campaigns;
}
