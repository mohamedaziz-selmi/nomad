import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'admin/payment_admin_page.dart';
import 'calendar/bookings_calendar.dart';
import 'booking_photos.dart';
import 'rewards/rewards_card.dart';
import 'payments/booking_payments.dart';
import 'reservation_pages.dart';
import 'trip_pack_pages.dart';

class BookingsHome extends StatelessWidget {
  const BookingsHome({super.key});

  Future<void> _open(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final store = TravelDataScope.of(context);
    final c = context.nomadColors;
    final layout = NomadLayout.of(context);
    final margin = layout.screenMargin;
    // Like Journey and Care: no art with very large text or on short screens.
    final hero = layout.heroHeight > 0 ? (MediaQuery.sizeOf(context).height * 0.36).clamp(220.0, 340.0) : 0.0;
    return Material(
      color: c.surfaceGround,
      child: ListenableBuilder(
        listenable: Listenable.merge([store, ?BookingPayments.session]),
        builder: (context, _) => CustomScrollView(
          slivers: [
            if (hero > 0) ...[
              SliverToBoxAdapter(
                child: NomadHeroSlides(
                  height: hero,
                  slides: const [
                    NomadSlide(
                      'assets/art/appa-above-clouds.webp',
                      package: 'module_bookings',
                      focus: Alignment(-0.25, -0.35),
                      about: 'Appa flying above the clouds, over the mountains',
                    ),
                  ],
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(margin, 0, margin, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText('YOUR TRAVEL', spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
                      const SizedBox(height: 6),
                      Semantics(header: true, child: const NomadText('Bookings', spec: NomadTypeTokens.displayM)),
                    ],
                  ),
                ),
              ),
            ] else
              const NomadSliverAppBar(kicker: 'YOUR TRAVEL', title: 'Bookings'),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(margin, 12, margin, 32 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverList.list(
                children: [
                  NomadText(
                    'Keep reservations and trip plans together, and book and pay online from the catalogue.',
                    spec: NomadTypeTokens.bodyM,
                    color: c.inkSecondary,
                  ),
                  const SizedBox(height: 16),
                  _SearchEntry(onTap: () => _open(context, const AllBookingsPage())),
                  const SizedBox(height: 16),
                  BookingsCalendarCard(store: store),
                  const SizedBox(height: 16),
                  // In the order a trip is built: a pack (or not) makes the trip, and
                  // transport and stays are then booked and linked to that trip.
                  const _StepHeading(title: 'PLAN', detail: 'Start from a travel pack, or plan a trip of your own.'),
                  _FeatureCard(
                    title: 'Travel packs',
                    subtitle:
                        '${store.travelPacks.where((p) => p.status == TravelPackStatus.published).length} available',
                    detail: 'Browse a pack and customize it: that creates your trip, paid as one pack.',
                    image: BookingPhotos.lisbon,
                    onTap: () => _open(context, const TravelPacksPage()),
                  ),
                  const SizedBox(height: 12),
                  _FeatureCard(
                    title: 'My trip plans',
                    subtitle: '${store.tripPlans.length} plans',
                    detail: 'Dates, travelers, budget and itinerary. Create the trip before booking for it.',
                    image: BookingPhotos.landscape,
                    onTap: () => _open(context, const TripPlansPage()),
                  ),
                  const _StepHeading(title: 'BOOK', detail: 'Book and pay online, and link each booking to its trip.'),
                  _FeatureCard(
                    title: 'Transport reservations',
                    subtitle: '${store.transportReservations.length} saved',
                    detail: 'Flights, trains, buses and other transport.',
                    image: BookingPhotos.transport,
                    onTap: () => _open(context, const TransportReservationsPage()),
                  ),
                  const SizedBox(height: 12),
                  _FeatureCard(
                    title: 'Airbnb stays',
                    subtitle: '${store.airbnbReservations.length} saved',
                    detail: 'Manage check-in, check-out, guests and booking details.',
                    image: BookingPhotos.stay,
                    onTap: () => _open(context, const AirbnbReservationsPage()),
                  ),
                  // Nomad Rewards: rank, points and discounts (hidden without online payment).
                  const SizedBox(height: 16),
                  const NomadRewardsCard(),
                  // Admin tools: only for accounts with the admin role. The payments
                  // server authorizes payment data again on its own side.
                  if (isAdminSession(BookingPayments.session?.value)) ...[
                    const SizedBox(height: 28),
                    NomadText('ADMIN', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                    const SizedBox(height: 4),
                    NomadText('Visible to administrators only.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
                    const SizedBox(height: 12),
                    _FeatureCard(
                      title: 'Payment management',
                      subtitle: 'Stripe payments & refunds',
                      detail: 'Revenue, every transaction, payment status and refunds.',
                      image: BookingPhotos.lisbon,
                      onTap: () => _open(context, const PaymentAdminPage()),
                    ),
                    const SizedBox(height: 12),
                    _FeatureCard(
                      title: 'Pack catalogue',
                      subtitle: '${store.travelPacks.length} packs',
                      detail: 'Create, edit, publish, archive and delete travel packs.',
                      image: BookingPhotos.porto,
                      onTap: () => _open(context, const AdminTravelPacksPage()),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the All bookings search. Its scope is stated here because trips and
/// packs are searched inside their own lists.
class _SearchEntry extends StatelessWidget {
  const _SearchEntry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      button: true,
      label: 'Search all bookings',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: NomadOutlineCard(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(Icons.search, color: c.inkSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const NomadText('Search all bookings', spec: NomadTypeTokens.titleM),
                    const SizedBox(height: 2),
                    NomadText(
                      'Transport and Airbnb stays. Trips and packs have their own search.',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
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

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    required this.title,
    required this.subtitle,
    required this.detail,
    required this.image,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String detail;
  final String image;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: NomadCard(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText(title, spec: NomadTypeTokens.titleM),
                  const SizedBox(height: 4),
                  NomadText(subtitle, spec: NomadTypeTokens.labelMicro, color: c.accentMeadow),
                  const SizedBox(height: 6),
                  NomadText(detail, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Stack(
              alignment: Alignment.bottomRight,
              children: [
                BookingPhoto(photo: image, width: 96, height: 92),
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: c.surfaceCard, shape: BoxShape.circle),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(Icons.chevron_right, size: 18, color: c.inkPrimary),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A section heading on the Bookings page ("PLAN", "BOOK") with one line on what it's for.
class _StepHeading extends StatelessWidget {
  const _StepHeading({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NomadText(title, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
          const SizedBox(height: 2),
          NomadText(detail, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
        ],
      ),
    );
  }
}
