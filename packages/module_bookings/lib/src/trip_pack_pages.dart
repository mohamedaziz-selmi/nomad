import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:latlong2/latlong.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'ai/budget_assistant_page.dart';
import 'ai/pack_recommendations_page.dart';
import 'booking_list_view.dart';
import 'booking_photos.dart';
import 'list_query.dart';
import 'maps/booking_maps.dart';
import 'payments/booking_payment_page.dart';
import 'payments/converted_amount.dart';
import 'payments/booking_payments.dart';
import 'payments/pack_publishing.dart';
import 'payments/payment_panel.dart';

class TripPlansPage extends StatelessWidget {
  const TripPlansPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = TravelDataScope.of(context);
    return Material(
      color: context.nomadColors.surfaceGround,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => BookingListView<TripPlan>(
          kicker: 'TRIP PLANNING',
          title: 'My trips',
          description: 'Build an itinerary, set a budget and keep bookings connected to each trip.',
          items: store.tripPlans,
          config: tripListConfig(store),
          scopeLabel: 'trips',
          searchHint: 'Name, destination, date, pack…',
          noun: 'trips',
          emptyTitle: 'No trip plans yet.',
          emptyMessage: 'Create a trip from scratch or start from a published travel pack.',
          addLabel: 'Create trip plan',
          onAdd: () => _push(context, const TripPlanFormPage()),
          itemBuilder: (context, trip) => _ItemCard(
            title: trip.title,
            detail: '${trip.departureCity} → ${trip.destination} · ${_dateRange(trip.startDate, trip.endDate)}',
            meta:
                '${enumLabel(trip.status)} · ${trip.items.length} itinerary items · '
                'budget ${formatMoney(trip.budget, trip.currency)} · '
                'estimated ${formatMoney(store.estimatedTotalFor(trip), trip.currency)}'
                '${trip.travelPackId == null ? '' : ' · pack ${enumLabel(trip.paymentStatus)}'}',
            photo: BookingPhotos.forDestination(trip.destination),
            photoFile: trip.photoPath,
            onTap: () => _push(context, TripPlanDetailsPage(tripId: trip.id)),
            // A trip customized from a pack is paid as one pack payment.
            actionLabel: trip.travelPackId != null && awaitsPayment(trip.paymentStatus) ? 'Pay now' : null,
            actionPrimary: true,
            onAction: () => _push(
              context,
              BookingPaymentPage(
                title: trip.title,
                summary: [
                  '${trip.departureCity} → ${trip.destination} · ${_dateRange(trip.startDate, trip.endDate)}',
                  '${trip.numberOfTravelers} ${trip.numberOfTravelers == 1 ? 'traveler' : 'travelers'} · '
                      'pack ${store.travelPacks.where((p) => p.id == trip.travelPackId).firstOrNull?.name ?? trip.travelPackId}',
                ],
                request: tripPaymentRequest(trip),
                receipt: tripReceipt(
                  trip,
                  packName: store.travelPacks.where((p) => p.id == trip.travelPackId).firstOrNull?.name,
                ),
                status: trip.paymentStatus,
                onVerified: (store, record) => storeTripPayment(store, trip.id, record),
                onOpenBooking: () => _push(context, TripPlanDetailsPage(tripId: trip.id)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TravelPacksPage extends StatelessWidget {
  const TravelPacksPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = TravelDataScope.of(context);
    return Material(
      color: context.nomadColors.surfaceGround,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => BookingListView<TravelPack>(
          kicker: 'TRAVEL PACKS',
          title: 'Find a starting point',
          description: 'Browse published packs. Customizing one creates a separate trip plan.',
          items: store.travelPacks.where((p) => p.status == TravelPackStatus.published).toList(),
          config: packListConfig(admin: false),
          scopeLabel: 'packs',
          searchHint: 'Name, destination, description…',
          noun: 'packs',
          emptyTitle: 'No published packs yet.',
          emptyMessage: 'Published packs from the catalogue will appear here.',
          headerAction: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NomadButton(
                label: 'Find a pack with AI',
                expand: true,
                onPressed: () => _push(context, const PackRecommendationsPage()),
              ),
              const SizedBox(height: 8),
              NomadButton.secondary(
                label: 'See packs on the map',
                expand: true,
                onPressed: () => _push(
                  context,
                  _PacksMapPage(
                    packs: [
                      for (final pack in store.travelPacks)
                        if (pack.status == TravelPackStatus.published &&
                            pack.latitude != null &&
                            pack.longitude != null)
                          pack,
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              NomadText(
                'Describe your ideal trip and get packs ranked for you, with the reasons.',
                spec: NomadTypeTokens.bodyS,
                color: context.nomadColors.inkTertiary,
              ),
            ],
          ),
          itemBuilder: (context, pack) => _ItemCard(
            title: pack.name,
            detail: '${pack.destination} · ${pack.durationDays} days · ${pack.travelStyle}',
            meta:
                '${formatMoney(pack.basePrice, pack.currency)} per traveler · ${_packTerms(pack)} · ${pack.description}',
            photo: BookingPhotos.forPack(pack),
            actionLabel: 'Customize',
            onAction: () => _push(context, TripPlanFormPage(pack: pack)),
          ),
        ),
      ),
    );
  }
}

class AdminTravelPacksPage extends StatelessWidget {
  const AdminTravelPacksPage({super.key});

  @override
  Widget build(BuildContext context) {
    if (!isAdminSession(BookingPayments.session?.value)) return const _AdminOnly(title: 'Pack catalogue');
    final store = TravelDataScope.of(context);
    // A Scaffold, so publishing results (snackbars) show on this page.
    return Scaffold(
      backgroundColor: context.nomadColors.surfaceGround,
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => BookingListView<TravelPack>(
          kicker: 'MOCK ADMIN · NOT SECURED',
          title: 'Pack catalogue',
          description: 'Prototype-only tools to create, edit, publish, archive and delete catalogue packs.',
          items: store.travelPacks,
          config: packListConfig(admin: true),
          scopeLabel: 'catalogue',
          searchHint: 'Name, destination, status…',
          noun: 'packs',
          emptyTitle: 'No packs in the catalogue.',
          emptyMessage: 'Create a draft pack to start building the catalogue.',
          addLabel: 'Create travel pack',
          onAdd: () => _push(context, const PackFormPage()),
          // Packs saved before publishing existed: put them online in one go.
          headerAction: PublishAllPacksButton(packs: store.travelPacks),
          itemBuilder: (context, pack) => _ItemCard(
            title: pack.name,
            detail: '${pack.destination} · ${pack.durationDays} days · ${formatMoney(pack.basePrice, pack.currency)}',
            meta: '${enumLabel(pack.status)} · ${pack.travelStyle} · ${_packTerms(pack)}',
            photo: BookingPhotos.forPack(pack),
            onTap: () => _push(context, PackFormPage(existing: pack)),
          ),
        ),
      ),
    );
  }
}

ListConfig<TripPlan> tripListConfig(TravelDataStore store) {
  final packNames = {for (final pack in store.travelPacks) pack.id: pack.name};
  String packName(TripPlan trip) => packNames[trip.travelPackId] ?? '';
  return ListConfig(
    searchFields: (trip) => [
      trip.title,
      trip.destination,
      trip.departureCity,
      formatDay(trip.startDate),
      formatDay(trip.endDate),
      packName(trip),
      enumLabel(trip.status),
    ],
    filters: [
      enumChoice(id: 'status', label: 'Trip status', values: TripPlanStatus.values, value: (trip) => trip.status),
      ChoiceFilter(id: 'destination', label: 'Destination', values: (trip) => [trip.destination]),
      DateRangeFilter(id: 'start', label: 'Start date', start: (trip) => trip.startDate),
      DateRangeFilter(id: 'end', label: 'End date', start: (trip) => trip.endDate),
      ChoiceFilter(
        id: 'pack',
        label: 'Travel pack',
        values: (trip) => [if (packName(trip).isEmpty) _noPack else packName(trip)],
      ),
      RangeFilter(id: 'budget', label: 'Budget', value: (trip) => trip.budget),
    ],
    sorts: [
      sortBy(id: 'newest', label: 'Newest first', key: (trip) => trip.createdAt, descending: true),
      sortBy(id: 'oldest', label: 'Oldest first', key: (trip) => trip.createdAt),
      sortBy(id: 'start', label: 'Start date: soonest', key: (trip) => trip.startDate),
      sortBy(id: 'start-late', label: 'Start date: latest', key: (trip) => trip.startDate, descending: true),
      sortBy(id: 'budget', label: 'Budget: low to high', key: (trip) => trip.budget),
      sortBy(id: 'budget-high', label: 'Budget: high to low', key: (trip) => trip.budget, descending: true),
      sortBy(id: 'name', label: 'Name: A–Z', key: (trip) => trip.title.toLowerCase()),
      sortBy(id: 'name-desc', label: 'Name: Z–A', key: (trip) => trip.title.toLowerCase(), descending: true),
      sortBy(id: 'status', label: 'Status', key: (trip) => trip.status.index),
    ],
  );
}

const _noPack = 'No pack';

/// Where a pack stands today: not published, not yet bookable, past its window, or available.
String _availability(TravelPack pack) {
  final today = DateTime.now();
  final day = DateTime(today.year, today.month, today.day);
  if (pack.status != TravelPackStatus.published) return 'unpublished';
  if (pack.validFrom != null && day.isBefore(pack.validFrom!)) return 'upcoming';
  if (pack.validUntil != null && day.isAfter(pack.validUntil!)) return 'expired';
  return 'available';
}

const _availabilityLabels = {
  'available': 'Available now',
  'upcoming': 'Not yet bookable',
  'expired': 'Expired',
  'unpublished': 'Not published',
};

/// Validity and what is included, e.g. "Valid until 30/06/2027 · transport + stay included".
String _packTerms(TravelPack pack) {
  final validity = switch ((pack.validFrom, pack.validUntil)) {
    (null, null) => 'Valid any time',
    (final from?, null) => 'Valid from ${formatDay(from)}',
    (null, final until?) => 'Valid until ${formatDay(until)}',
    (final from?, final until?) => 'Valid ${_dateRange(from, until)}',
  };
  final included = [if (pack.includesTransport) 'transport', if (pack.includesAccommodation) 'stay'];
  return included.isEmpty ? validity : '$validity · ${included.join(' + ')} included';
}

ListConfig<TravelPack> packListConfig({required bool admin}) => ListConfig(
  searchFields: (pack) => [pack.name, pack.destination, pack.description, pack.travelStyle, enumLabel(pack.status)],
  filters: [
    ChoiceFilter(id: 'destination', label: 'Destination', values: (pack) => [pack.destination]),
    if (admin)
      enumChoice(id: 'status', label: 'Package status', values: TravelPackStatus.values, value: (pack) => pack.status),
    ChoiceFilter(
      id: 'availability',
      label: 'Availability',
      values: (pack) => [_availability(pack)],
      options: [
        for (final option in _availabilityLabels.keys)
          if (admin || option != 'unpublished') option,
      ],
      optionLabel: (option) => _availabilityLabels[option]!,
    ),
    RangeFilter(id: 'price', label: 'Price per traveler', value: (pack) => pack.basePrice),
    DateRangeFilter(
      id: 'validity',
      label: 'Valid during',
      start: (pack) => pack.validFrom,
      end: (pack) => pack.validUntil,
    ),
    ChoiceFilter(
      id: 'includes',
      label: 'Includes',
      values: (pack) => [if (pack.includesTransport) 'transport', if (pack.includesAccommodation) 'accommodation'],
      options: const ['transport', 'accommodation'],
      optionLabel: (option) => option == 'transport' ? 'Transport' : 'Accommodation',
      matchAll: true,
    ),
  ],
  sorts: [
    sortBy(id: 'newest', label: 'Newest first', key: (pack) => pack.createdAt, descending: true),
    sortBy(id: 'oldest', label: 'Oldest first', key: (pack) => pack.createdAt),
    sortBy(id: 'valid-from', label: 'Valid from: soonest', key: (pack) => pack.validFrom),
    sortBy(id: 'price', label: 'Price: low to high', key: (pack) => pack.basePrice),
    sortBy(id: 'price-high', label: 'Price: high to low', key: (pack) => pack.basePrice, descending: true),
    sortBy(id: 'name', label: 'Name: A–Z', key: (pack) => pack.name.toLowerCase()),
    sortBy(id: 'name-desc', label: 'Name: Z–A', key: (pack) => pack.name.toLowerCase(), descending: true),
    if (admin) sortBy(id: 'status', label: 'Status', key: (pack) => pack.status.index),
  ],
);

/// Shown instead of an admin tool to accounts without the admin role.
class _AdminOnly extends StatelessWidget {
  const _AdminOnly({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Material(
    color: context.nomadColors.surfaceGround,
    child: CustomScrollView(
      slivers: [
        NomadSliverAppBar(kicker: 'ADMIN', title: title, onBack: () => Navigator.of(context).maybePop()),
        SliverPadding(
          padding: EdgeInsets.all(NomadLayout.of(context).screenMargin),
          sliver: const SliverToBoxAdapter(
            child: NomadEmptyState(
              title: 'Administrators only.',
              message: 'Sign in with an administrator account to manage the pack catalogue.',
            ),
          ),
        ),
      ],
    ),
  );
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({
    required this.title,
    required this.detail,
    required this.meta,
    this.photo = BookingPhotos.landscape,
    this.photoFile = '',
    this.onTap,
    this.actionLabel,
    this.onAction,
    this.actionPrimary = false,
  });

  final String title;
  final String detail;
  final String meta;
  final String photo;

  /// The person's own photo; empty for the built-in [photo].
  final String photoFile;
  final VoidCallback? onTap;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// The action is the card's main step (Pay now), not a side option.
  final bool actionPrimary;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: NomadCard(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              BookingPhoto(photo: photo, file: photoFile, height: 148, width: double.infinity),
              const SizedBox(height: 12),
              NomadText(title, spec: NomadTypeTokens.titleM),
              const SizedBox(height: 4),
              NomadText(detail, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
              const SizedBox(height: 4),
              NomadText(meta, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
              if (actionLabel != null) ...[
                const SizedBox(height: 12),
                if (actionPrimary)
                  NomadButton(label: actionLabel!, expand: true, onPressed: onAction)
                else
                  NomadButton.secondary(label: actionLabel!, compact: true, onPressed: onAction),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class TripPlanFormPage extends StatefulWidget {
  const TripPlanFormPage({super.key, this.existing, this.pack, this.travelers});

  final TripPlan? existing;
  final TravelPack? pack;

  /// Suggested number of travelers for a new trip.
  final int? travelers;

  @override
  State<TripPlanFormPage> createState() => _TripPlanFormPageState();
}

class _TripPlanFormPageState extends State<TripPlanFormPage> {
  bool get _paid => settledPaymentStatuses.contains(widget.existing?.paymentStatus);

  late final _title = TextEditingController(text: widget.existing?.title ?? widget.pack?.name ?? '');
  late final _departure = TextEditingController(text: widget.existing?.departureCity ?? '');
  late final _destination = TextEditingController(text: widget.existing?.destination ?? widget.pack?.destination ?? '');
  late final _travelers = TextEditingController(
    text: widget.existing?.numberOfTravelers.toString() ?? '${widget.travelers ?? 1}',
  );
  late final _budget = TextEditingController(
    text: widget.existing?.budget.toString() ?? widget.pack?.basePrice.toString() ?? '',
  );
  late final _currency = TextEditingController(
    text: widget.existing?.currency ?? widget.pack?.currency ?? defaultCurrencyCode,
  );
  late DateTime _startDate = widget.existing?.startDate ?? DateTime.now().add(const Duration(days: 7));
  late DateTime _endDate =
      widget.existing?.endDate ?? _startDate.add(Duration(days: (widget.pack?.durationDays ?? 1) - 1));
  late String? _packId = widget.existing?.travelPackId ?? widget.pack?.id;
  late TripPlanStatus _status = widget.existing?.status ?? TripPlanStatus.draft;
  // A trip from a pack starts at the pack's place.
  late LatLng? _destinationPoint =
      pointOf(widget.existing?.destinationLatitude, widget.existing?.destinationLongitude) ??
      pointOf(widget.pack?.latitude, widget.pack?.longitude);

  // The saved photo, or one just picked (kept when the trip is saved).
  late String _photoPath = widget.existing?.photoPath ?? '';
  Uint8List? _pickedPhoto;

  Future<void> _pickDestination() async {
    final picked = await pickLocation(
      context,
      title: 'Destination on the map',
      initial: _destinationPoint,
      query: _destination.text,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _destinationPoint = picked.point;
      if (_destination.text.trim().isEmpty && picked.name != null) _destination.text = placeShortName(picked.name!);
    });
  }

  String? _error;

  @override
  void dispose() {
    for (final controller in [_title, _departure, _destination, _travelers, _budget, _currency]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate({required bool start}) async {
    final current = start ? _startDate : _endDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final date = DateTime(picked.year, picked.month, picked.day);
      if (start) {
        _startDate = date;
        if (_endDate.isBefore(date)) _endDate = date;
      } else {
        _endDate = date;
      }
    });
  }

  void _save() {
    final travelers = int.tryParse(_travelers.text.trim());
    final budget = double.tryParse(_budget.text.trim());
    if ([_title, _departure, _destination].any((c) => c.text.trim().isEmpty) ||
        travelers == null ||
        travelers <= 0 ||
        budget == null ||
        budget < 0) {
      setState(() => _error = 'Enter a title, both cities, at least one traveler and a valid non-negative budget.');
      return;
    }
    if (_endDate.isBefore(_startDate)) {
      setState(() => _error = 'The trip end date must be on or after its start date.');
      return;
    }
    final currency = _currency.text.trim().toUpperCase();
    if (!isValidCurrencyCode(currency)) {
      setState(() => _error = _currencyMessage);
      return;
    }
    final store = TravelDataScope.of(context);
    store.saveTrip(
      TripPlan(
        id: widget.existing?.id ?? store.newId('trip'),
        title: _title.text.trim(),
        departureCity: _departure.text.trim(),
        destination: _destination.text.trim(),
        startDate: _startDate,
        endDate: _endDate,
        numberOfTravelers: travelers,
        budget: budget,
        status: _status,
        travelPackId: _packId,
        items: widget.existing?.items ?? const [],
        currency: currency,
        createdAt: widget.existing == null ? DateTime.now() : widget.existing!.createdAt,
        paymentStatus: widget.existing?.paymentStatus ?? PaymentStatus.unpaid,
        paymentReference: widget.existing?.paymentReference ?? '',
        paymentId: widget.existing?.paymentId,
        destinationLatitude: _destinationPoint?.latitude,
        destinationLongitude: _destinationPoint?.longitude,
        photoPath: _pickedPhoto == null ? _photoPath : store.keepPhoto(_pickedPhoto!),
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => _FormPage(
    kicker: 'TRIP PLANNING',
    title: widget.existing == null ? 'Create trip plan' : 'Edit trip plan',
    error: _error,
    fields: [
      _textField('Trip title', _title),
      _textField('Departure city', _departure),
      _textField('Destination', _destination),
      MapField(
        label: 'Destination',
        point: _destinationPoint,
        onPick: _pickDestination,
        onClear: () => setState(() => _destinationPoint = null),
      ),
      ListenableBuilder(
        listenable: _destination,
        builder: (context, _) => BookingPhotoField(
          label: 'Trip photo',
          fallback: BookingPhotos.forDestination(_destination.text),
          path: _photoPath,
          picked: _pickedPhoto,
          onPicked: (bytes) => setState(() => _pickedPhoto = bytes),
          onRemove: () => setState(() {
            _pickedPhoto = null;
            _photoPath = '';
          }),
        ),
      ),
      _dateButton('Start date', _startDate, () => _pickDate(start: true)),
      _dateButton('End date', _endDate, () => _pickDate(start: false)),
      // A paid pack was priced per traveller; the count and the pack are then fixed.
      _textField('Travelers', _travelers, keyboardType: TextInputType.number, enabled: !_paid),
      _textField('Budget', _budget, keyboardType: const TextInputType.numberWithOptions(decimal: true)),
      _currencyField(_currency),
      ConvertedAmount(
        amount: () => double.tryParse(_budget.text.trim().replaceAll(',', '.')),
        currency: () => _currency.text,
      ),
      if (_paid)
        NomadText(
          'Paid as a pack for ${widget.existing!.numberOfTravelers} travelers. The pack and traveler count can’t change.',
          spec: NomadTypeTokens.bodyS,
          color: context.nomadColors.inkSecondary,
        )
      else
        _PackPicker(value: _packId, onChanged: (value) => setState(() => _packId = value)),
      _StatusPicker<TripPlanStatus>(
        label: 'Trip status',
        value: _status,
        values: TripPlanStatus.values,
        onChanged: (value) => setState(() => _status = value),
      ),
    ],
    saveLabel: 'Save trip',
    onSave: _save,
  );
}

class TripPlanDetailsPage extends StatelessWidget {
  const TripPlanDetailsPage({super.key, required this.tripId});

  final String tripId;

  @override
  Widget build(BuildContext context) {
    final store = TravelDataScope.of(context);
    return Material(
      color: context.nomadColors.surfaceGround,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final trip = store.tripPlans.where((value) => value.id == tripId).firstOrNull;
          if (trip == null) return const SizedBox.shrink();
          return CustomScrollView(
            slivers: [
              NomadSliverAppBar(
                kicker: 'TRIP · ${trip.status.name.toUpperCase()}',
                title: trip.title,
                onBack: () => Navigator.of(context).maybePop(),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  NomadLayout.of(context).screenMargin,
                  16,
                  NomadLayout.of(context).screenMargin,
                  32,
                ),
                sliver: SliverList.list(
                  children: [
                    BookingPhoto(
                      photo: BookingPhotos.forDestination(trip.destination),
                      file: trip.photoPath,
                      height: 180,
                      width: double.infinity,
                    ),
                    const SizedBox(height: 12),
                    NomadText(
                      '${trip.departureCity} → ${trip.destination} · ${_dateRange(trip.startDate, trip.endDate)}',
                      spec: NomadTypeTokens.bodyM,
                      color: context.nomadColors.inkSecondary,
                    ),
                    const SizedBox(height: 6),
                    NomadText(
                      '${trip.numberOfTravelers} travelers · Budget ${formatMoney(trip.budget, trip.currency)} · '
                      'Estimate ${formatMoney(store.estimatedTotalFor(trip), trip.currency)}',
                      spec: NomadTypeTokens.bodyS,
                    ),
                    // The budget in another currency (display only).
                    ConvertedAmount(amount: () => trip.budget, currency: () => trip.currency),
                    // Budget alert from the phone's own estimate (works offline).
                    if (store.estimatedTotalFor(trip) > trip.budget) ...[
                      const SizedBox(height: 6),
                      NomadText(
                        'Over budget by ${formatMoney(store.estimatedTotalFor(trip) - trip.budget, trip.currency)}. '
                        'Ask the budget assistant how to bring it down.',
                        spec: NomadTypeTokens.bodyS,
                        color: context.nomadColors.signalSos,
                      ),
                    ],
                    if (tripPins(store, trip, context.nomadColors) case final pins when pins.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      MapPreview(title: 'Trip map', pins: pins),
                    ],
                    const SizedBox(height: 12),
                    NomadButton.secondary(
                      label: 'AI budget assistant',
                      expand: true,
                      onPressed: () => _push(context, BudgetAssistantPage(tripId: trip.id)),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: NomadButton.secondary(
                            label: 'Edit trip',
                            onPressed: () => _push(context, TripPlanFormPage(existing: trip)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: NomadButton(
                            label: 'Add itinerary item',
                            onPressed: () => _push(context, ItineraryItemFormPage(tripId: trip.id)),
                          ),
                        ),
                      ],
                    ),
                    if (trip.travelPackId case final packId?) ...[
                      const SizedBox(height: 16),
                      PaymentPanel(
                        key: ValueKey('pack-payment-${trip.id}-${trip.numberOfTravelers}-$packId'),
                        request: PaymentRequest(
                          kind: PayableKind.pack,
                          bookingId: trip.id,
                          offerId: packId,
                          travelers: trip.numberOfTravelers,
                        ),
                        receipt: tripReceipt(
                          trip,
                          packName: store.travelPacks.where((p) => p.id == packId).firstOrNull?.name,
                        ),
                        status: trip.paymentStatus,
                        onVerified: (record) => storeTripPayment(TravelDataScope.of(context), trip.id, record),
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (trip.items.isEmpty)
                      const NomadEmptyState(
                        title: 'Itinerary is empty.',
                        message: 'Add transport, a stay, activity or rest stop.',
                      )
                    else
                      for (final item in trip.items)
                        _ItineraryCard(
                          item: item,
                          currency: trip.currency,
                          onTap: () => _push(context, ItineraryItemFormPage(tripId: trip.id, existing: item)),
                        ),
                    const SizedBox(height: 20),
                    NomadButton(
                      label: 'Delete trip plan',
                      variant: NomadButtonVariant.destructive,
                      onPressed: () => _deleteTrip(context, trip),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _deleteTrip(BuildContext context, TripPlan trip) async {
    final confirmed = await _confirm(context, 'Delete this trip plan and its itinerary?');
    if (confirmed && context.mounted) {
      TravelDataScope.of(context).deleteTrip(trip.id);
      Navigator.of(context).pop();
    }
  }
}

class ItineraryItemFormPage extends StatefulWidget {
  const ItineraryItemFormPage({super.key, required this.tripId, this.existing});

  final String tripId;
  final ItineraryItem? existing;

  @override
  State<ItineraryItemFormPage> createState() => _ItineraryItemFormPageState();
}

class _ItineraryItemFormPageState extends State<ItineraryItemFormPage> {
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _location = TextEditingController(text: widget.existing?.location);
  late final _description = TextEditingController(text: widget.existing?.description);
  late final _cost = TextEditingController(text: widget.existing?.estimatedCost.toString() ?? '0');
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late ItineraryItemType _type = widget.existing?.itemType ?? ItineraryItemType.activity;
  late DateTime? _scheduledStart = widget.existing?.scheduledStart;
  late DateTime? _scheduledEnd = widget.existing?.scheduledEnd;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_title, _location, _description, _cost, _notes]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    final cost = double.tryParse(_cost.text.trim());
    if (_title.text.trim().isEmpty || _location.text.trim().isEmpty || cost == null || cost < 0) {
      setState(() => _error = 'Enter a title, location and a valid non-negative estimated cost.');
      return;
    }
    if (_scheduledStart != null && _scheduledEnd != null && _scheduledEnd!.isBefore(_scheduledStart!)) {
      setState(() => _error = 'The scheduled end must be after the start.');
      return;
    }
    final store = TravelDataScope.of(context);
    final trip = store.tripPlans.where((value) => value.id == widget.tripId).firstOrNull;
    store.saveItineraryItem(
      widget.tripId,
      ItineraryItem(
        id: widget.existing?.id ?? store.newId('item'),
        title: _title.text.trim(),
        description: _description.text.trim(),
        itemType: _type,
        location: _location.text.trim(),
        estimatedCost: cost,
        sortOrder: widget.existing?.sortOrder ?? trip?.items.length ?? 0,
        notes: _notes.text.trim(),
        scheduledStart: _scheduledStart,
        scheduledEnd: _scheduledEnd,
        reservationId: widget.existing?.reservationId,
      ),
    );
    Navigator.of(context).pop();
  }

  Future<void> _pickDate({required bool start}) async {
    final current = (start ? _scheduledStart : _scheduledEnd) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current));
    if (time == null || !mounted) return;
    setState(() {
      final selected = DateTime(picked.year, picked.month, picked.day, time.hour, time.minute);
      if (start) {
        _scheduledStart = selected;
      } else {
        _scheduledEnd = selected;
      }
    });
  }

  Future<void> _delete() async {
    final confirmed = await _confirm(context, 'Remove this itinerary item?');
    if (confirmed && mounted) {
      TravelDataScope.of(context).deleteItineraryItem(widget.tripId, widget.existing!.id);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => _FormPage(
    kicker: 'ITINERARY ITEM',
    title: widget.existing == null ? 'Add item' : 'Edit item',
    error: _error,
    fields: [
      _textField('Title', _title),
      _StatusPicker<ItineraryItemType>(
        label: 'Type',
        value: _type,
        values: ItineraryItemType.values,
        onChanged: (value) => setState(() => _type = value),
      ),
      _textField('Location', _location),
      _textField('Description', _description, required: false),
      _dateButton('Starts', _scheduledStart, () => _pickDate(start: true)),
      _dateButton('Ends', _scheduledEnd, () => _pickDate(start: false)),
      _textField('Estimated cost', _cost, keyboardType: const TextInputType.numberWithOptions(decimal: true)),
      _textField('Notes', _notes, required: false),
    ],
    saveLabel: 'Save item',
    onSave: _save,
    onDelete: widget.existing == null ? null : _delete,
  );
}

class _ItineraryCard extends StatelessWidget {
  const _ItineraryCard({required this.item, required this.currency, required this.onTap});

  final ItineraryItem item;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: NomadOutlineCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadText(item.title, spec: NomadTypeTokens.titleM),
            NomadText(
              '${item.itemType.name} · ${item.location}',
              spec: NomadTypeTokens.bodyS,
              color: context.nomadColors.inkSecondary,
            ),
            if (item.description.isNotEmpty) NomadText(item.description, spec: NomadTypeTokens.bodyS),
            NomadText('Estimate · ${formatMoney(item.estimatedCost, currency)}', spec: NomadTypeTokens.labelMicro),
          ],
        ),
      ),
    ),
  );
}

class PackFormPage extends StatefulWidget {
  const PackFormPage({super.key, this.existing});

  final TravelPack? existing;

  @override
  State<PackFormPage> createState() => _PackFormPageState();
}

class _PackFormPageState extends State<PackFormPage> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _description = TextEditingController(text: widget.existing?.description);
  late final _destination = TextEditingController(text: widget.existing?.destination);
  late final _duration = TextEditingController(text: widget.existing?.durationDays.toString() ?? '');
  late final _price = TextEditingController(text: widget.existing?.basePrice.toString() ?? '');
  late final _style = TextEditingController(text: widget.existing?.travelStyle);
  late final _currency = TextEditingController(text: widget.existing?.currency ?? defaultCurrencyCode);
  late DateTime? _validFrom = widget.existing?.validFrom;
  late DateTime? _validUntil = widget.existing?.validUntil;
  late bool _includesTransport = widget.existing?.includesTransport ?? false;
  late bool _includesAccommodation = widget.existing?.includesAccommodation ?? false;
  late String _imageAsset = widget.existing == null ? BookingPhotos.lisbon : BookingPhotos.forPack(widget.existing!);
  late LatLng? _point = pointOf(widget.existing?.latitude, widget.existing?.longitude);

  Future<void> _pickPoint() async {
    final picked = await pickLocation(context, title: 'Pack on the map', initial: _point, query: _destination.text);
    if (picked == null || !mounted) return;
    setState(() {
      _point = picked.point;
      if (_destination.text.trim().isEmpty && picked.name != null) {
        _destination.text = placeShortName(picked.name!);
      }
    });
  }

  late TravelPackStatus _status = widget.existing?.status ?? TravelPackStatus.draft;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_name, _description, _destination, _duration, _price, _style, _currency]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _save() {
    final days = int.tryParse(_duration.text.trim());
    final price = double.tryParse(_price.text.trim());
    if ([_name, _description, _destination, _style].any((c) => c.text.trim().isEmpty) ||
        days == null ||
        days <= 0 ||
        price == null ||
        price < 0) {
      setState(() => _error = 'Enter all text fields, a positive duration and a valid non-negative price.');
      return;
    }
    final currency = _currency.text.trim().toUpperCase();
    if (!isValidCurrencyCode(currency)) {
      setState(() => _error = _currencyMessage);
      return;
    }
    if (_validFrom != null && _validUntil != null && _validUntil!.isBefore(_validFrom!)) {
      setState(() => _error = 'The validity end date must be on or after its start date.');
      return;
    }
    final store = TravelDataScope.of(context);
    final pack = TravelPack(
      id: widget.existing?.id ?? store.newId('pack'),
      name: _name.text.trim(),
      description: _description.text.trim(),
      destination: _destination.text.trim(),
      durationDays: days,
      basePrice: price,
      travelStyle: _style.text.trim(),
      imageUrl: widget.existing?.imageUrl ?? '',
      imageAsset: _imageAsset,
      status: _status,
      currency: currency,
      validFrom: _validFrom,
      validUntil: _validUntil,
      includesTransport: _includesTransport,
      includesAccommodation: _includesAccommodation,
      createdAt: widget.existing == null ? DateTime.now() : widget.existing!.createdAt,
      latitude: _point?.latitude,
      longitude: _point?.longitude,
    );
    store.savePack(pack);
    // Also into the online catalogue, so trips made from it can be paid.
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    publishPackOnline(pack).then((message) {
      if (message != null) messenger?.showSnackBar(SnackBar(content: Text(message)));
    });
  }

  Future<void> _pickValidity({required bool from}) async {
    final current = (from ? _validFrom : _validUntil) ?? _validFrom ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final date = DateTime(picked.year, picked.month, picked.day);
      if (from) {
        _validFrom = date;
      } else {
        _validUntil = date;
      }
    });
  }

  Future<void> _delete() async {
    final confirmed = await _confirm(context, 'Delete this pack from the catalogue?');
    if (confirmed && mounted) {
      final pack = widget.existing!;
      TravelDataScope.of(context).deletePack(pack.id);
      // Off sale online too (kept there for past payments).
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      unawaited(
        withdrawPackOnline(pack).then((message) {
          if (message != null) messenger?.showSnackBar(SnackBar(content: Text(message)));
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) => _FormPage(
    kicker: 'MOCK ADMIN · NOT SECURED',
    title: widget.existing == null ? 'Create travel pack' : 'Edit travel pack',
    error: _error,
    fields: [
      _textField('Pack name', _name),
      _textField('Description', _description),
      _textField('Destination', _destination),
      _textField('Duration (days)', _duration, keyboardType: TextInputType.number),
      _textField('Base price', _price, keyboardType: const TextInputType.numberWithOptions(decimal: true)),
      _currencyField(_currency),
      ConvertedAmount(
        amount: () => double.tryParse(_price.text.trim().replaceAll(',', '.')),
        currency: () => _currency.text,
      ),
      _textField('Travel style', _style),
      MapField(
        label: 'Pack destination',
        point: _point,
        onPick: _pickPoint,
        onClear: () => setState(() => _point = null),
      ),
      _PackPhotoPicker(value: _imageAsset, onChanged: (value) => setState(() => _imageAsset = value)),
      _StatusPicker<TravelPackStatus>(
        label: 'Catalogue status',
        value: _status,
        values: TravelPackStatus.values,
        onChanged: (value) => setState(() => _status = value),
      ),
      _optionalDate('Valid from', _validFrom, () => _pickValidity(from: true), () => setState(() => _validFrom = null)),
      _optionalDate(
        'Valid until',
        _validUntil,
        () => _pickValidity(from: false),
        () => setState(() => _validUntil = null),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const NomadText('Included in the pack', spec: NomadTypeTokens.bodyS),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _toggle('Transport', _includesTransport, () => setState(() => _includesTransport = !_includesTransport)),
              _toggle(
                'Accommodation',
                _includesAccommodation,
                () => setState(() => _includesAccommodation = !_includesAccommodation),
              ),
            ],
          ),
        ],
      ),
    ],
    saveLabel: 'Save pack',
    onSave: _save,
    onDelete: widget.existing == null ? null : _delete,
  );
}

class _FormPage extends StatelessWidget {
  const _FormPage({
    required this.kicker,
    required this.title,
    required this.fields,
    required this.saveLabel,
    required this.onSave,
    required this.error,
    this.onDelete,
  });

  final String kicker;
  final String title;
  final List<Widget> fields;
  final String saveLabel;
  final VoidCallback onSave;
  final VoidCallback? onDelete;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final margin = NomadLayout.of(context).screenMargin;
    return Material(
      color: context.nomadColors.surfaceGround,
      child: CustomScrollView(
        slivers: [
          NomadSliverAppBar(kicker: kicker, title: title, onBack: () => Navigator.of(context).maybePop()),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(margin, 16, margin, 32 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverList.list(
              children: [
                for (final field in fields) ...[field, const SizedBox(height: 14)],
                if (error != null) ...[
                  NomadText(error!, spec: NomadTypeTokens.bodyS, color: context.nomadColors.signalSos),
                  const SizedBox(height: 12),
                ],
                NomadButton(label: saveLabel, expand: true, onPressed: onSave),
                if (onDelete != null) ...[
                  const SizedBox(height: 8),
                  NomadButton(
                    label: 'Delete',
                    variant: NomadButtonVariant.destructive,
                    expand: true,
                    onPressed: onDelete,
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

class _PackPhotoPicker extends StatelessWidget {
  const _PackPhotoPicker({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const NomadText('Cover photo', spec: NomadTypeTokens.bodyS),
      const SizedBox(height: 8),
      BookingPhoto(photo: value, height: 132, width: double.infinity),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final entry in BookingPhotos.choices.entries)
            if (entry.key == value)
              NomadButton(label: entry.value, compact: true, onPressed: () => onChanged(entry.key))
            else
              NomadButton.secondary(label: entry.value, compact: true, onPressed: () => onChanged(entry.key)),
        ],
      ),
    ],
  );
}

class _PackPicker extends StatelessWidget {
  const _PackPicker({required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final packs = TravelDataScope.of(context).travelPacks.where((p) => p.status == TravelPackStatus.published);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const NomadText('Start from a pack (optional)', spec: NomadTypeTokens.bodyS),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (value == null)
              const NomadButton(label: 'No pack', compact: true, onPressed: null)
            else
              NomadButton.secondary(label: 'No pack', compact: true, onPressed: () => onChanged(null)),
            for (final pack in packs)
              if (value == pack.id)
                NomadButton(label: pack.name, compact: true, onPressed: () => onChanged(pack.id))
              else
                NomadButton.secondary(label: pack.name, compact: true, onPressed: () => onChanged(pack.id)),
          ],
        ),
      ],
    );
  }
}

class _StatusPicker<T extends Enum> extends StatelessWidget {
  const _StatusPicker({required this.label, required this.value, required this.values, required this.onChanged});

  final String label;
  final T value;
  final List<T> values;
  final ValueChanged<T> onChanged;

  String _label(Enum item) =>
      item.name.replaceAllMapped(RegExp('[A-Z]'), (match) => ' ${match.group(0)!.toLowerCase()}');

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      NomadText(label, spec: NomadTypeTokens.bodyS),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final item in values)
            if (value == item)
              NomadButton(label: _label(item), compact: true, onPressed: () => onChanged(item))
            else
              NomadButton.secondary(label: _label(item), compact: true, onPressed: () => onChanged(item)),
        ],
      ),
    ],
  );
}

Widget _textField(
  String label,
  TextEditingController controller, {
  bool required = true,
  TextInputType? keyboardType,
  bool enabled = true,
}) => NomadTextField(
  label: label,
  controller: controller,
  enabled: enabled,
  keyboardType: keyboardType,
  helper: required ? null : 'Optional',
  textCapitalization: TextCapitalization.sentences,
);

Widget _dateButton(String label, DateTime? date, VoidCallback onPressed) => NomadButton.secondary(
  label: date == null ? '$label · Not set' : '$label · ${formatDay(date)}',
  icon: NomadGlyphs.bookings,
  expand: true,
  onPressed: onPressed,
);

Future<bool> _confirm(BuildContext context, String body) async {
  var confirmed = false;
  await showNomadDialog<void>(
    context: context,
    title: 'Are you sure?',
    body: body,
    primaryLabel: 'Delete',
    secondaryLabel: 'Keep',
    onPrimary: () => confirmed = true,
  );
  return confirmed;
}

void _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

String _dateRange(DateTime start, DateTime end) => '${formatDay(start)} – ${formatDay(end)}';

Widget _currencyField(TextEditingController controller) => NomadTextField(
  label: 'Currency',
  controller: controller,
  hint: 'USD, EUR, TND…',
  helper: 'Three-letter code',
  textCapitalization: TextCapitalization.characters,
);

const _currencyMessage = 'Enter a three-letter currency code, such as EUR or TND.';

/// A date that may be left open; "Clear" removes it.
Widget _optionalDate(String label, DateTime? date, VoidCallback onPick, VoidCallback onClear) => Row(
  children: [
    Expanded(child: _dateButton(label, date, onPick)),
    if (date != null) ...[
      const SizedBox(width: 8),
      NomadButton.ghost(label: 'Clear', compact: true, onPressed: onClear),
    ],
  ],
);

Widget _toggle(String label, bool selected, VoidCallback onPressed) => selected
    ? NomadButton(label: label, icon: NomadGlyphs.check, compact: true, onPressed: onPressed)
    : NomadButton.secondary(label: label, compact: true, onPressed: onPressed);

/// What of a trip is on the map: its destination, linked transport and stays.
List<MapPin> tripPins(TravelDataStore store, TripPlan trip, NomadColors c) => [
  if (pointOf(trip.destinationLatitude, trip.destinationLongitude) case final point?)
    MapPin(point, label: 'Destination · ${trip.destination}', color: c.accentNow),
  for (final r in store.transportReservations)
    if (r.tripPlanId == trip.id && r.status != ReservationStatus.cancelled) ...[
      if (pointOf(r.departureLatitude, r.departureLongitude) case final point?)
        MapPin(point, label: 'Departure · ${r.departure}', color: c.accentArrow),
      if (pointOf(r.arrivalLatitude, r.arrivalLongitude) case final point?)
        MapPin(point, label: 'Arrival · ${r.arrival}', color: c.accentArrow),
    ],
  for (final r in store.airbnbReservations)
    if (r.tripPlanId == trip.id && r.status != ReservationStatus.cancelled)
      if (pointOf(r.latitude, r.longitude) case final point?)
        MapPin(point, label: 'Stay · ${r.propertyName}', color: c.accentMeadow),
];

/// Every published pack that has a place, on one map; a pin opens the pack.
class _PacksMapPage extends StatelessWidget {
  const _PacksMapPage({required this.packs});

  final List<TravelPack> packs;

  @override
  Widget build(BuildContext context) {
    if (packs.isEmpty) {
      return Material(
        color: context.nomadColors.surfaceGround,
        child: CustomScrollView(
          slivers: [
            NomadSliverAppBar(
              kicker: 'TRAVEL PACKS',
              title: 'Packs on the map',
              onBack: () => Navigator.of(context).maybePop(),
            ),
            SliverPadding(
              padding: EdgeInsets.all(NomadLayout.of(context).screenMargin),
              sliver: const SliverToBoxAdapter(
                child: NomadEmptyState(
                  title: 'No pack is on the map yet.',
                  message: 'An administrator can place each pack from the pack catalogue.',
                ),
              ),
            ),
          ],
        ),
      );
    }
    return MapViewerPage(
      title: 'Packs on the map',
      pins: [
        for (final pack in packs)
          MapPin(
            LatLng(pack.latitude!, pack.longitude!),
            id: pack.id,
            label: pack.name,
            color: context.nomadColors.accentNow,
          ),
      ],
      onPinTap: (pin) {
        final pack = packs.firstWhere((p) => p.id == pin.id);
        showNomadSheet<void>(
          context: context,
          builder: (sheet) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BookingPhoto(photo: BookingPhotos.forPack(pack), height: 120, width: double.infinity),
                const SizedBox(height: 10),
                NomadText(pack.name, spec: NomadTypeTokens.titleM),
                NomadText(
                  '${pack.destination} · ${pack.durationDays} days · ${formatMoney(pack.basePrice, pack.currency)} per traveler',
                  spec: NomadTypeTokens.bodyS,
                  color: sheet.nomadColors.inkSecondary,
                ),
                const SizedBox(height: 12),
                NomadButton(
                  label: 'Customize',
                  expand: true,
                  onPressed: () {
                    Navigator.of(sheet).pop();
                    _push(context, TripPlanFormPage(pack: pack));
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
