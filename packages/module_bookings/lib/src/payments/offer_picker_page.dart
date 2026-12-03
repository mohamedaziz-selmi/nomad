import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../list_query.dart';
import 'booking_payments.dart';
import 'payment_panel.dart';

/// "Choose from catalogue": the server's bookable offers. Pops the chosen
/// [PaymentOffer]; the form fills itself from it and links the booking to it.
class OfferPickerPage extends StatefulWidget {
  const OfferPickerPage({super.key, required this.kind});

  final PayableKind kind;

  @override
  State<OfferPickerPage> createState() => _OfferPickerPageState();
}

class _OfferPickerPageState extends State<OfferPickerPage> {
  late Future<List<PaymentOffer>> _offers = _load();

  Future<List<PaymentOffer>> _load() => BookingPayments.available?.offers(widget.kind) ?? Future.value(const []);

  String get _title => switch (widget.kind) {
    PayableKind.transport => 'Transport catalogue',
    PayableKind.stay => 'Stay catalogue',
    PayableKind.pack => 'Pack catalogue',
  };

  String _detail(PaymentOffer offer) => switch (offer.kind) {
    PayableKind.transport => [
      offer.transportType,
      offer.company,
      if (offer.departsAt case final at?) '${formatDay(at.toLocal())} · ${_time(at.toLocal())}',
    ].whereType<String>().join(' · '),
    PayableKind.stay => [
      offer.location,
      if (offer.maxGuests case final guests?) 'sleeps $guests',
    ].whereType<String>().join(' · '),
    PayableKind.pack => offer.description,
  };

  String _unit(PayableKind kind) => switch (kind) {
    PayableKind.transport => 'per seat',
    PayableKind.stay => 'per night',
    PayableKind.pack => 'per traveller',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    return Material(
      color: c.surfaceGround,
      child: CustomScrollView(
        slivers: [
          NomadSliverAppBar(kicker: 'BOOK ONLINE', title: _title, onBack: () => Navigator.of(context).maybePop()),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(margin, 12, margin, 32 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverToBoxAdapter(
              child: FutureBuilder<List<PaymentOffer>>(
                future: _offers,
                builder: (context, snapshot) {
                  if (BookingPayments.available == null) {
                    return NomadEmptyState(
                      title: 'Online booking is off in this build.',
                      message: BookingPayments.unavailableMessage,
                    );
                  }
                  if (snapshot.connectionState != ConnectionState.done) return const NomadSkeleton(lines: 6);
                  if (snapshot.hasError) {
                    return NomadErrorCard(
                      message: 'Couldn’t load the catalogue. Check your connection.',
                      actionLabel: 'Try again',
                      onAction: () => setState(() {
                        _offers = _load();
                      }),
                    );
                  }
                  final offers = snapshot.data!;
                  if (offers.isEmpty) {
                    return const NomadEmptyState(
                      title: 'Nothing to book right now.',
                      message: 'New offers will appear here when they are added to the catalogue.',
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      NomadText(
                        'Bookings from the catalogue can be paid online. Prices are set by NOMAD.',
                        spec: NomadTypeTokens.bodyM,
                        color: c.inkSecondary,
                      ),
                      const SizedBox(height: 16),
                      for (final offer in offers)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: NomadCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                NomadText(offer.title, spec: NomadTypeTokens.titleM),
                                const SizedBox(height: 4),
                                NomadText(_detail(offer), spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                                const SizedBox(height: 4),
                                NomadText(
                                  '${formatPrice(offer.price)} ${_unit(offer.kind)}',
                                  spec: NomadTypeTokens.bodyM,
                                ),
                                const SizedBox(height: 10),
                                NomadButton.secondary(
                                  label: 'Choose',
                                  compact: true,
                                  semanticLabel: 'Choose ${offer.title}',
                                  onPressed: () => Navigator.of(context).pop(offer),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _time(DateTime value) => '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
