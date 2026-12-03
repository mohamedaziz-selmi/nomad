import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../payments/booking_payments.dart';
import '../payments/payment_panel.dart' show formatPrice;
import 'rewards_widgets.dart';

/// Nomad Rewards at checkout: choose a discount, see the server's breakdown
/// (price, discount, amount to pay) and the points this booking will earn.
/// Only the reward's id goes with the payment; the server prices it.
class CheckoutRewards extends StatefulWidget {
  const CheckoutRewards({
    super.key,
    required this.request,
    required this.selected,
    required this.onSelected,
    this.onPreview,
    this.loyalty,
  });

  final PaymentRequest request;
  final String? selected;
  final ValueChanged<String?> onSelected;

  /// The latest breakdown (for the points shown after paying).
  final ValueChanged<CheckoutPreview>? onPreview;
  final LoyaltyService? loyalty;

  @override
  State<CheckoutRewards> createState() => _CheckoutRewardsState();
}

class _CheckoutRewardsState extends State<CheckoutRewards> {
  LoyaltyService? get _loyalty => widget.loyalty ?? BookingPayments.availableLoyalty;
  Future<CheckoutPreview>? _preview;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CheckoutRewards old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _load();
  }

  void _load() {
    final loyalty = _loyalty;
    if (loyalty == null) return;
    final future = loyalty.preview(widget.request, account: BookingPayments.loyaltyAccount, rewardId: widget.selected);
    _preview = future;
    future.then(
      (p) => widget.onPreview?.call(p),
      onError: (Object error) {
        // The chosen reward no longer applies (points spent elsewhere, expired…): back to no reward.
        if (error is PaymentException && error.code.startsWith('reward_') && widget.selected != null && mounted) {
          setState(() => _notice = error.message);
          widget.onSelected(null);
        }
      },
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final future = _preview;
    if (future == null) return const SizedBox.shrink();
    final c = context.nomadColors;
    return DecoratedBox(
      decoration: BoxDecoration(color: c.surfaceSunken, borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: FutureBuilder<CheckoutPreview>(
          future: future,
          builder: (context, snapshot) {
            final preview = snapshot.data;
            if (snapshot.hasError && preview == null) {
              if (snapshot.error case PaymentException(:final code) when code.startsWith('reward_')) {
                return const NomadSkeleton(lines: 2);
              }
              return RewardsProblem(message: rewardsProblem(snapshot.error!), onRetry: _load);
            }
            if (preview == null) return const NomadSkeleton(lines: 3);
            final pending = switch (widget.request.kind) {
              PayableKind.transport => 'after your journey',
              PayableKind.stay => 'after your stay',
              PayableKind.pack => 'once your payment is confirmed',
            };
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, size: 18, color: c.accentMeadow),
                    const SizedBox(width: 6),
                    const Expanded(child: NomadText('Nomad Rewards', spec: NomadTypeTokens.titleM)),
                    NomadText(
                      '${formatXp(preview.availablePoints)} available',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      key: const Key('reward-none'),
                      label: const Text('No discount'),
                      selected: widget.selected == null,
                      onSelected: (_) => widget.onSelected(null),
                    ),
                    for (final reward in preview.rewards)
                      ChoiceChip(
                        key: Key('reward-${reward.id}'),
                        label: Text('${reward.name} · ${formatXp(reward.pointsRequired)}'),
                        tooltip: reward.reason,
                        selected: widget.selected == reward.id,
                        onSelected: reward.eligible == true ? (_) => widget.onSelected(reward.id) : null,
                      ),
                  ],
                ),
                if (_notice != null) ...[
                  const SizedBox(height: 6),
                  NomadText(_notice!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
                ] else if (preview.rewards.every((r) => r.eligible != true) && preview.rewards.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  NomadText(
                    preview.rewards.first.reason ?? 'No discount available for this booking yet.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkTertiary,
                  ),
                ],
                const SizedBox(height: 10),
                _Line('Original price', formatPrice(preview.listPrice)),
                if (preview.discount.minor > 0)
                  _Line(
                    'Points discount (${formatXp(preview.pointsCost)})',
                    '−${formatPrice(preview.discount)}',
                    color: c.accentMeadow,
                  ),
                _Line('You pay', formatPrice(preview.payable), strong: true),
                const SizedBox(height: 8),
                NomadText(
                  'You’ll earn ${signedXp(preview.pointsEstimate)} $pending · '
                  '${formatXp(preview.availableAfter + preview.pointsEstimate)} after that.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
                if (preview.discount.minor > 0)
                  NomadText(
                    'Points are held now and only spent if the payment goes through.',
                    spec: NomadTypeTokens.labelMicro,
                    color: c.inkTertiary,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.strong = false, this.color});

  final String label;
  final String value;
  final bool strong;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Row(
      children: [
        Expanded(child: NomadText(label, spec: strong ? NomadTypeTokens.titleM : NomadTypeTokens.bodyS)),
        NomadText(value, spec: strong ? NomadTypeTokens.titleM : NomadTypeTokens.bodyS, color: color),
      ],
    ),
  );
}
