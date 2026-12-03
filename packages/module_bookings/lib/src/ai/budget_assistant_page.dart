import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../list_query.dart';
import '../payments/booking_payments.dart';
import '../payments/payment_panel.dart';
import '../reservation_pages.dart';

/// The trip's costs as this phone knows them, for the budget assistant.
/// Catalogue bookings carry their offer id so the server prices them itself.
List<BudgetItem> tripBudgetItems(TravelDataStore store, TripPlan trip) {
  bool confirmed(ReservationStatus status, PaymentStatus payment) =>
      status == ReservationStatus.confirmed || settledPaymentStatuses.contains(payment);
  final pack = store.travelPacks.where((p) => p.id == trip.travelPackId).firstOrNull;
  return [
    for (final r in store.transportReservations)
      if (r.tripPlanId == trip.id && r.status != ReservationStatus.cancelled)
        BudgetItem(
          kind: CostKind.transport,
          label: '${r.departure} → ${r.arrival}',
          amount: r.totalPrice,
          currency: r.currency,
          confirmed: confirmed(r.status, r.paymentStatus),
          offerId: r.hasOffer ? r.transportId : null,
        ),
    for (final r in store.airbnbReservations)
      if (r.tripPlanId == trip.id && r.status != ReservationStatus.cancelled)
        BudgetItem(
          kind: CostKind.stay,
          label: r.propertyName,
          amount: r.totalPrice,
          currency: r.currency,
          confirmed: confirmed(r.status, r.paymentStatus),
          offerId: r.offerId,
          nights: r.nights,
        ),
    if (trip.travelPackId case final packId?)
      BudgetItem(
        kind: CostKind.pack,
        label: pack?.name ?? 'Travel pack',
        amount: (pack?.basePrice ?? 0) * trip.numberOfTravelers,
        currency: pack?.currency ?? trip.currency,
        confirmed: settledPaymentStatuses.contains(trip.paymentStatus),
        offerId: packId,
      ),
    for (final item in trip.items)
      if (item.reservationId == null && item.estimatedCost > 0)
        BudgetItem(
          kind: CostKind.other,
          label: item.title,
          amount: item.estimatedCost,
          currency: trip.currency,
          confirmed: false,
        ),
  ];
}

String costKindLabel(CostKind kind) => switch (kind) {
  CostKind.transport => 'Transport',
  CostKind.stay => 'Accommodation',
  CostKind.pack => 'Travel pack',
  CostKind.other => 'Other costs',
};

/// AI Budget Assistant for one trip. NOMAD's server computes every figure;
/// the AI explains them and suggests what to change.
class BudgetAssistantPage extends StatefulWidget {
  const BudgetAssistantPage({super.key, required this.tripId});

  final String tripId;

  @override
  State<BudgetAssistantPage> createState() => _BudgetAssistantPageState();
}

class _BudgetAssistantPageState extends State<BudgetAssistantPage> {
  late final _budget = TextEditingController();
  final _question = TextEditingController();
  BudgetAnalysis? _analysis;
  String? _error;
  bool _busy = false;
  bool _filled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filled) return;
    final trip = _trip(TravelDataScope.of(context));
    if (trip != null) _budget.text = trip.budget.toStringAsFixed(trip.budget == trip.budget.roundToDouble() ? 0 : 2);
    _filled = true;
  }

  @override
  void dispose() {
    _budget.dispose();
    _question.dispose();
    super.dispose();
  }

  TripPlan? _trip(TravelDataStore store) => store.tripPlans.where((t) => t.id == widget.tripId).firstOrNull;

  Future<void> _analyze(TripPlan trip, List<BudgetItem> items) async {
    final assistant = BookingPayments.availableAssistant;
    final budget = double.tryParse(_budget.text.trim().replaceAll(',', '.'));
    if (budget == null || budget < 0) {
      setState(() => _error = 'Enter your total budget as a number.');
      return;
    }
    if (assistant == null) {
      setState(() => _error = BookingPayments.unavailableMessage);
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final analysis = await assistant.analyzeBudget(
        BudgetRequest(
          tripTitle: trip.title,
          destination: trip.destination,
          startDate: trip.startDate,
          endDate: trip.endDate,
          travelers: trip.numberOfTravelers,
          budget: budget,
          currency: trip.currency,
          items: items,
          question: _question.text.trim().isEmpty ? null : _question.text.trim(),
        ),
      );
      if (mounted) setState(() => _analysis = analysis);
    } on PaymentException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Couldn’t reach the assistant. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _book(BudgetAlternative alternative) async {
    final kind = alternative.kind;
    final offers = await BookingPayments.available?.offers(kind) ?? const <PaymentOffer>[];
    final offer = offers.where((o) => o.id == alternative.id).firstOrNull;
    if (!mounted) return;
    if (offer == null) {
      setState(() => _error = 'This option is no longer available.');
      return;
    }
    final page = kind == PayableKind.transport
        ? TransportReservationFormPage(offer: offer)
        : AirbnbReservationFormPage(offer: offer);
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    final store = TravelDataScope.of(context);
    return Material(
      color: c.surfaceGround,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final trip = _trip(store);
          if (trip == null) return const SizedBox.shrink();
          final items = tripBudgetItems(store, trip);
          return CustomScrollView(
            slivers: [
              NomadSliverAppBar(
                kicker: 'AI BUDGET ASSISTANT',
                title: trip.title,
                onBack: () => Navigator.of(context).maybePop(),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(margin, 12, margin, 32 + MediaQuery.paddingOf(context).bottom),
                sliver: SliverList.list(
                  children: [
                    NomadText(
                      'Check your trip against your budget and get suggestions to stay within it.',
                      spec: NomadTypeTokens.bodyM,
                      color: c.inkSecondary,
                    ),
                    const SizedBox(height: 16),
                    NomadTextField(
                      label: 'Your total budget (${trip.currency})',
                      controller: _budget,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    ),
                    const SizedBox(height: 12),
                    NomadTextField(
                      label: 'Ask the assistant',
                      controller: _question,
                      helper: 'Optional',
                      hint: 'Can I organize this trip with 1,000 ${trip.currency}?',
                      minLines: 1,
                      maxLines: 3,
                    ),
                    const SizedBox(height: 14),
                    _CostsToAnalyze(items: items),
                    const SizedBox(height: 14),
                    if (_error != null) ...[
                      NomadText(_error!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
                      const SizedBox(height: 10),
                    ],
                    if (_busy) ...[
                      NomadText(
                        'The assistant is thinking. This can take up to 30 seconds.',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkTertiary,
                      ),
                      const SizedBox(height: 8),
                    ],
                    NomadButton(
                      label: _analysis == null ? 'Analyze my budget' : 'Analyze again',
                      expand: true,
                      loading: _busy,
                      onPressed: _busy ? null : () => _analyze(trip, items),
                    ),
                    if (_analysis case final analysis?) ...[
                      const SizedBox(height: 24),
                      _AnalysisView(analysis: analysis, onBook: _book),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// What will be sent: the costs this phone knows about the trip.
class _CostsToAnalyze extends StatelessWidget {
  const _CostsToAnalyze({required this.items});

  final List<BudgetItem> items;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return NomadOutlineCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const NomadText('Costs in this trip', spec: NomadTypeTokens.titleM),
          const SizedBox(height: 6),
          if (items.isEmpty)
            NomadText(
              'No costs yet. Link transport or a stay to this trip, or add itinerary items with an estimated cost.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            )
          else
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: NomadText('${costKindLabel(item.kind)} · ${item.label}', spec: NomadTypeTokens.bodyS),
                    ),
                    NomadText(
                      '${formatMoney(item.amount, item.currency)} · ${item.confirmed ? 'confirmed' : 'estimated'}',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _AnalysisView extends StatelessWidget {
  const _AnalysisView({required this.analysis, required this.onBook});

  final BudgetAnalysis analysis;
  final ValueChanged<BudgetAlternative> onBook;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final over = analysis.exceeded;
    final gap = Money(analysis.remaining.minor.abs(), analysis.remaining.currency, analysis.remaining.exponent);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: NomadCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText('Estimated total trip cost', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                NomadText(formatPrice(analysis.total), spec: NomadTypeTokens.displayS),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _Figure(label: 'Your budget', value: formatPrice(analysis.budget)),
                    ),
                    Expanded(
                      child: _Figure(
                        label: over ? 'Budget exceeded' : 'Remaining',
                        value: formatPrice(gap),
                        color: over ? c.signalSos : c.accentMeadow,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                NomadText(
                  'Confirmed ${formatPrice(analysis.confirmed)} · estimated ${formatPrice(analysis.estimated)}',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
              ],
            ),
          ),
        ),
        if (over) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              NomadIcon(NomadGlyphs.alert, size: 18, color: c.signalSos),
              const SizedBox(width: 8),
              Expanded(
                child: NomadText(
                  'Budget alert: your planned costs are ${formatPrice(gap)} over your budget.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.signalSos,
                ),
              ),
            ],
          ),
        ],
        if (analysis.breakdown.isNotEmpty) ...[
          const SizedBox(height: 18),
          const NomadText('Cost breakdown', spec: NomadTypeTokens.titleM),
          const SizedBox(height: 8),
          for (final share in analysis.breakdown) _ShareBar(share: share),
        ],
        if (analysis.excluded.isNotEmpty) ...[
          const SizedBox(height: 8),
          NomadText(
            'Not counted (other currency): ${analysis.excluded.map((e) => '${e.$1} ${formatPrice(e.$2)}').join(', ')}.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkTertiary,
          ),
        ],
        const SizedBox(height: 18),
        NomadOutlineCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: NomadText(
                      analysis.aiPowered ? 'AI recommendation' : 'NOMAD analysis',
                      spec: NomadTypeTokens.titleM,
                    ),
                  ),
                  if (analysis.aiPowered) NomadText('Gemini', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                ],
              ),
              const SizedBox(height: 8),
              NomadText(analysis.summary, spec: NomadTypeTokens.bodyM),
              if (analysis.answer case final answer?) ...[
                const SizedBox(height: 8),
                NomadText(answer, spec: NomadTypeTokens.bodyM, color: c.inkPrimary),
              ],
              for (final tip in analysis.recommendations) ...[
                const SizedBox(height: 6),
                NomadText('• $tip', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
              ],
              if (analysis.notice case final notice?) ...[
                const SizedBox(height: 8),
                NomadText(notice, spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
              ],
            ],
          ),
        ),
        if (analysis.alternatives.isNotEmpty) ...[
          const SizedBox(height: 18),
          const NomadText('Cheaper options in NOMAD’s catalogue', spec: NomadTypeTokens.titleM),
          const SizedBox(height: 8),
          for (final alternative in analysis.alternatives)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: NomadCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (alternative.recommended)
                      NomadText('SUGGESTED', spec: NomadTypeTokens.labelMicro, color: c.accentMeadow),
                    NomadText(alternative.title, spec: NomadTypeTokens.titleM),
                    NomadText(alternative.detail, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                    const SizedBox(height: 4),
                    NomadText(
                      '${formatPrice(alternative.cost)} · saves ${formatPrice(alternative.saving)} instead of ${alternative.replaces}',
                      spec: NomadTypeTokens.bodyS,
                    ),
                    if (alternative.kind != PayableKind.pack) ...[
                      const SizedBox(height: 8),
                      NomadButton.secondary(
                        label: 'Book this instead',
                        compact: true,
                        onPressed: () => onBook(alternative),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      NomadText(label, spec: NomadTypeTokens.bodyS, color: context.nomadColors.inkSecondary),
      NomadText(value, spec: NomadTypeTokens.titleM, color: color),
    ],
  );
}

class _ShareBar extends StatelessWidget {
  const _ShareBar({required this.share});

  final BudgetShare share;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      label: '${costKindLabel(share.kind)}: ${formatPrice(share.total)}, ${share.shareOfCost} percent of the cost',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: NomadText(costKindLabel(share.kind), spec: NomadTypeTokens.bodyS)),
                NomadText(
                  '${formatPrice(share.total)} · ${share.shareOfCost}%',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (share.shareOfCost / 100).clamp(0, 1),
                minHeight: 8,
                backgroundColor: c.surfaceSunken,
                color: c.accentMeadow,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
