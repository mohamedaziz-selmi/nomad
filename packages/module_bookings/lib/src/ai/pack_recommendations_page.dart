import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../payments/booking_payments.dart';
import '../payments/payment_panel.dart';
import '../trip_pack_pages.dart';

/// AI Travel Pack Recommendations: the traveller describes the trip they want;
/// the server ranks NOMAD's bookable packs (never invented ones) and explains.
class PackRecommendationsPage extends StatefulWidget {
  const PackRecommendationsPage({super.key});

  @override
  State<PackRecommendationsPage> createState() => _PackRecommendationsPageState();
}

class _PackRecommendationsPageState extends State<PackRecommendationsPage> {
  final _request = TextEditingController();
  PackRecommendations? _result;
  String? _error;
  bool _busy = false;

  static const _examples = [
    'A 7-day beach vacation in Tunisia for two people, budget 2,000 TND, hotel near the beach',
    'A relaxed city break in Lisbon for 4 days',
    'Culture and wine in Portugal for a couple, around 1,200 USD',
  ];

  @override
  void dispose() {
    _request.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final assistant = BookingPayments.availableAssistant;
    final text = _request.text.trim();
    if (text.length < 3) {
      setState(() => _error = 'Describe the trip you would like.');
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
      final result = await assistant.recommendPacks(text);
      if (mounted) setState(() => _result = result);
    } on PaymentException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Couldn’t reach the assistant. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The app's own pack when it has it, otherwise one built from the catalogue offer.
  TravelPack _packFor(PaymentOffer offer) {
    final local = TravelDataScope.of(context).travelPacks.where((p) => p.id == offer.id).firstOrNull;
    return local ??
        TravelPack(
          id: offer.id,
          name: offer.title,
          description: offer.description,
          destination: offer.destination ?? offer.title,
          durationDays: offer.durationDays ?? 1,
          basePrice: offer.price.amount,
          travelStyle: '',
          status: TravelPackStatus.published,
          currency: offer.price.currency,
          includesTransport: offer.includesTransport,
          includesAccommodation: offer.includesAccommodation,
        );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    final result = _result;
    return Material(
      color: c.surfaceGround,
      child: CustomScrollView(
        slivers: [
          NomadSliverAppBar(
            kicker: 'AI TRAVEL PACKS',
            title: 'Find your pack',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(margin, 12, margin, 32 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverList.list(
              children: [
                NomadText(
                  'Describe the trip you want: destination, length, who is travelling, budget, what matters to you.',
                  spec: NomadTypeTokens.bodyM,
                  color: c.inkSecondary,
                ),
                const SizedBox(height: 14),
                NomadTextField(
                  label: 'Your ideal trip',
                  controller: _request,
                  hint: _examples.first,
                  minLines: 2,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final example in _examples.skip(1))
                      NomadButton.ghost(
                        label: example,
                        compact: true,
                        onPressed: () => setState(() => _request.text = example),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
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
                NomadButton(label: 'Find packs', expand: true, loading: _busy, onPressed: _busy ? null : _search),
                if (result != null) ...[
                  const SizedBox(height: 20),
                  if (result.understood.isNotEmpty)
                    NomadText(
                      'Understood: ${result.understood.join(' · ')}',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                  if (result.notice case final notice?) ...[
                    const SizedBox(height: 6),
                    NomadText(notice, spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
                  ],
                  if (result.note case final note?) ...[
                    const SizedBox(height: 6),
                    NomadText(note, spec: NomadTypeTokens.bodyM),
                  ],
                  const SizedBox(height: 12),
                  if (result.results.isEmpty)
                    const NomadEmptyState(
                      title: 'No matching pack yet.',
                      message: 'Try a different destination or budget, or browse all packs.',
                    )
                  else
                    for (final rec in result.results)
                      _RecommendationCard(
                        recommendation: rec,
                        travelers: result.travelers,
                        aiPowered: result.aiPowered,
                        onCustomize: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => TripPlanFormPage(pack: _packFor(rec.offer), travelers: result.travelers),
                          ),
                        ),
                      ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({
    required this.recommendation,
    required this.travelers,
    required this.aiPowered,
    required this.onCustomize,
  });

  final PackRecommendation recommendation;
  final int travelers;
  final bool aiPowered;
  final VoidCallback onCustomize;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final offer = recommendation.offer;
    final (matchLabel, matchColor) = switch (recommendation.match) {
      PackMatch.strong => ('Strong match', c.accentMeadow),
      PackMatch.good => ('Good match', c.inkSecondary),
      PackMatch.partial => ('Partial match', c.inkTertiary),
    };
    final includes = [if (offer.includesAccommodation) 'accommodation', if (offer.includesTransport) 'transport'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: NomadCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: NomadText(offer.title, spec: NomadTypeTokens.titleM)),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    border: Border.all(color: matchColor),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: NomadText(matchLabel, spec: NomadTypeTokens.bodyS, color: matchColor),
                ),
              ],
            ),
            const SizedBox(height: 4),
            NomadText(
              '${formatPrice(recommendation.total)} for $travelers ${travelers == 1 ? 'traveller' : 'travellers'}'
              '${recommendation.fitsBudget == true
                  ? ' · within budget'
                  : recommendation.fitsBudget == false
                  ? ' · over budget'
                  : ''}',
              spec: NomadTypeTokens.bodyM,
              color: recommendation.fitsBudget == false ? c.signalSos : null,
            ),
            NomadText(
              [
                if (offer.durationDays case final days?) '$days days',
                ?offer.destination,
                if (includes.isNotEmpty) '${includes.join(' and ')} included',
              ].join(' · '),
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
            const SizedBox(height: 8),
            NomadText('${aiPowered ? 'Why: ' : ''}${recommendation.reason}', spec: NomadTypeTokens.bodyS),
            const SizedBox(height: 10),
            NomadButton(label: 'Customize', compact: true, onPressed: onCustomize),
          ],
        ),
      ),
    );
  }
}
