import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:latlong2/latlong.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'booking_list_view.dart';
import 'booking_photos.dart';
import 'list_query.dart';
import 'maps/booking_maps.dart';
import 'payments/booking_payment_page.dart';
import 'payments/converted_amount.dart';
import 'payments/booking_payments.dart';
import 'payments/offer_picker_page.dart';
import 'payments/payment_panel.dart';

class TransportReservationsPage extends StatelessWidget {
  const TransportReservationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = TravelDataScope.of(context);
    return Material(
      color: context.nomadColors.surfaceGround,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => BookingListView<TransportReservation>(
          kicker: 'RESERVATIONS',
          title: 'Transport',
          description: 'Your flights, trains, buses and other transport.',
          items: store.transportReservations,
          config: transportListConfig,
          scopeLabel: 'transport',
          searchHint: 'Reference, city, company, type…',
          noun: 'reservations',
          emptyTitle: 'No reservations yet.',
          emptyMessage: 'Add a flight, train or bus booking to keep its details in one place.',
          addLabel: 'Add reservation',
          onAdd: () => _push(context, const TransportReservationFormPage()),
          headerAction: _BookOnline(
            kind: PayableKind.transport,
            onOffer: (offer) => _push(context, TransportReservationFormPage(offer: offer)),
          ),
          itemBuilder: (context, item) => _ReservationCard(
            title: '${item.departure} → ${item.arrival}',
            detail: '${item.transportType} · ${_dateTime(item.departureDate)}',
            meta: _statusLine(item.status, item.paymentStatus, item.totalPrice, item.currency),
            reference: item.bookingReference,
            photo: BookingPhotos.transport,
            onTap: () => _push(context, TransportReservationFormPage(existing: item)),
            onPay: item.hasOffer && awaitsPayment(item.paymentStatus)
                ? () => _push(
                    context,
                    BookingPaymentPage(
                      title: '${item.departure} → ${item.arrival}',
                      summary: [
                        '${item.transportType} · ${_dateTime(item.departureDate)}',
                        'Passenger · ${item.passengerName}',
                        'Reference · ${item.bookingReference}',
                      ],
                      request: transportPaymentRequest(item),
                      receipt: transportReceipt(item),
                      status: item.paymentStatus,
                      onVerified: (store, record) => storeTransportPayment(store, item.id, record),
                      onOpenBooking: () => _push(context, TransportReservationFormPage(existing: item)),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

class AirbnbReservationsPage extends StatelessWidget {
  const AirbnbReservationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = TravelDataScope.of(context);
    return Material(
      color: context.nomadColors.surfaceGround,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => BookingListView<AirbnbReservation>(
          kicker: 'RESERVATIONS',
          title: 'Airbnb stays',
          description: 'Your saved accommodation reservations.',
          items: store.airbnbReservations,
          config: airbnbListConfig(store),
          scopeLabel: 'stays',
          searchHint: 'Property, location, reference…',
          noun: 'stays',
          emptyTitle: 'No reservations yet.',
          emptyMessage: 'Add a stay to keep check-in dates, guests and the booking reference together.',
          addLabel: 'Add reservation',
          onAdd: () => _push(context, const AirbnbReservationFormPage()),
          headerAction: _BookOnline(
            kind: PayableKind.stay,
            onOffer: (offer) => _push(context, AirbnbReservationFormPage(offer: offer)),
          ),
          itemBuilder: (context, item) => _ReservationCard(
            title: item.propertyName,
            detail:
                '${item.location} · ${formatDay(item.checkIn)} – ${formatDay(item.checkOut)} · '
                '${item.numberOfGuests} ${item.numberOfGuests == 1 ? 'guest' : 'guests'}',
            meta: _statusLine(item.status, item.paymentStatus, item.totalPrice, item.currency),
            reference: item.bookingReference,
            photo: BookingPhotos.stay,
            photoFile: item.photoPath,
            onTap: () => _push(context, AirbnbReservationFormPage(existing: item)),
            onPay: item.offerId != null && awaitsPayment(item.paymentStatus)
                ? () => _push(
                    context,
                    BookingPaymentPage(
                      title: item.propertyName,
                      summary: [
                        '${item.location} · ${formatDay(item.checkIn)} – ${formatDay(item.checkOut)}',
                        '${item.nights} ${item.nights == 1 ? 'night' : 'nights'} · '
                            '${item.numberOfGuests} ${item.numberOfGuests == 1 ? 'guest' : 'guests'}',
                        'Reference · ${item.bookingReference}',
                      ],
                      request: airbnbPaymentRequest(item),
                      receipt: airbnbReceipt(item),
                      status: item.paymentStatus,
                      onVerified: (store, record) => storeAirbnbPayment(store, item.id, record),
                      onOpenBooking: () => _push(context, AirbnbReservationFormPage(existing: item)),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// Transport and stays in one list (the Bookings dashboard search). Trips and
/// packs are not bookings and keep their own search.
class AllBookingsPage extends StatelessWidget {
  const AllBookingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = TravelDataScope.of(context);
    return Material(
      color: context.nomadColors.surfaceGround,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) => BookingListView<BookingEntry>(
          kicker: 'ALL BOOKINGS',
          title: 'Search bookings',
          description: 'Transport and Airbnb reservations together. Each result shows its type.',
          items: [
            for (final item in store.transportReservations) BookingEntry.transport(item),
            for (final item in store.airbnbReservations) BookingEntry.stay(item, store),
          ],
          config: allBookingsListConfig,
          scopeLabel: 'transport and stays',
          searchHint: 'Reference, city, property, company…',
          noun: 'bookings',
          emptyTitle: 'No bookings yet.',
          emptyMessage: 'Transport and Airbnb reservations you add will appear here.',
          itemBuilder: (context, entry) => _ReservationCard(
            kind: entry.kind.label,
            title: entry.title,
            detail: entry.detail,
            meta: _statusLine(entry.status, entry.paymentStatus, entry.price, entry.currency),
            reference: entry.reference,
            photo: entry.kind == BookingKind.transport ? BookingPhotos.transport : BookingPhotos.stay,
            photoFile: entry.photoPath,
            onTap: () => _push(context, switch (entry.record) {
              final TransportReservation item => TransportReservationFormPage(existing: item),
              final AirbnbReservation item => AirbnbReservationFormPage(existing: item),
              _ => throw StateError('Unknown booking ${entry.record.runtimeType}'),
            }),
          ),
        ),
      ),
    );
  }
}

enum BookingKind {
  transport('Transport'),
  stay('Airbnb stay');

  const BookingKind(this.label);

  final String label;
}

/// A transport or stay reservation, in the shape the All bookings list needs.
@immutable
class BookingEntry {
  BookingEntry.transport(TransportReservation item)
    : record = item,
      kind = BookingKind.transport,
      title = '${item.departure} → ${item.arrival}',
      detail = '${item.transportType} · ${_dateTime(item.departureDate)}',
      reference = item.bookingReference,
      status = item.status,
      paymentStatus = item.paymentStatus,
      date = item.departureDate,
      bookedAt = item.reservationDate,
      price = item.totalPrice,
      currency = item.currency,
      photoPath = '',
      searchText = _transportSearch(item);

  BookingEntry.stay(AirbnbReservation item, TravelDataStore store)
    : record = item,
      kind = BookingKind.stay,
      title = item.propertyName,
      detail = '${item.location} · ${formatDay(item.checkIn)} – ${formatDay(item.checkOut)}',
      reference = item.bookingReference,
      status = item.status,
      paymentStatus = item.paymentStatus,
      date = item.checkIn,
      bookedAt = item.reservationDate,
      price = item.totalPrice,
      currency = item.currency,
      photoPath = item.photoPath,
      searchText = _airbnbSearch(item, store);

  final Object record;
  final BookingKind kind;
  final String title;
  final String detail;
  final String reference;
  final ReservationStatus status;
  final PaymentStatus paymentStatus;
  final DateTime date;
  final DateTime? bookedAt;
  final double price;
  final String currency;

  /// The person's own photo; empty for the built-in one.
  final String photoPath;
  final List<String> searchText;
}

List<String> _transportSearch(TransportReservation item) => [
  item.bookingReference,
  item.confirmationCode,
  item.departure,
  item.arrival,
  item.companyName,
  item.transportType,
  item.passengerName,
  enumLabel(item.status),
];

List<String> _airbnbSearch(AirbnbReservation item, TravelDataStore store) => [
  item.propertyName,
  item.location,
  item.hostName,
  item.bookingReference,
  item.confirmationCode,
  enumLabel(item.status),
  // The trip's destination, so "Lisbon" finds a stay booked for a Lisbon trip.
  ?store.tripPlans.where((trip) => trip.id == item.tripPlanId).firstOrNull?.destination,
];

final transportListConfig = ListConfig<TransportReservation>(
  searchFields: _transportSearch,
  filters: [
    enumChoice(id: 'status', label: 'Status', values: ReservationStatus.values, value: (item) => item.status),
    ChoiceFilter(id: 'type', label: 'Transport type', values: (item) => [item.transportType]),
    ChoiceFilter(id: 'from', label: 'Departure', values: (item) => [item.departure]),
    ChoiceFilter(id: 'to', label: 'Arrival', values: (item) => [item.arrival]),
    DateRangeFilter(id: 'date', label: 'Travel date', start: (item) => item.departureDate),
    RangeFilter(id: 'price', label: 'Price', value: (item) => item.totalPrice),
    enumChoice(id: 'payment', label: 'Payment', values: PaymentStatus.values, value: (item) => item.paymentStatus),
  ],
  sorts: [
    sortBy(id: 'newest', label: 'Newest first', key: (item) => item.reservationDate, descending: true),
    sortBy(id: 'oldest', label: 'Oldest first', key: (item) => item.reservationDate),
    sortBy(id: 'departure', label: 'Departure: soonest', key: (item) => item.departureDate),
    sortBy(id: 'departure-late', label: 'Departure: latest', key: (item) => item.departureDate, descending: true),
    sortBy(id: 'price', label: 'Price: low to high', key: (item) => item.totalPrice),
    sortBy(id: 'price-high', label: 'Price: high to low', key: (item) => item.totalPrice, descending: true),
    sortBy(id: 'name', label: 'Route: A–Z', key: (item) => '${item.departure} ${item.arrival}'.toLowerCase()),
    sortBy(
      id: 'name-desc',
      label: 'Route: Z–A',
      key: (item) => '${item.departure} ${item.arrival}'.toLowerCase(),
      descending: true,
    ),
    sortBy(id: 'status', label: 'Status', key: (item) => item.status.index),
  ],
);

ListConfig<AirbnbReservation> airbnbListConfig(TravelDataStore store) => ListConfig(
  searchFields: (item) => _airbnbSearch(item, store),
  filters: [
    enumChoice(id: 'status', label: 'Status', values: ReservationStatus.values, value: (item) => item.status),
    ChoiceFilter(id: 'location', label: 'Location', values: (item) => [item.location]),
    DateRangeFilter(id: 'check-in', label: 'Check-in', start: (item) => item.checkIn),
    DateRangeFilter(id: 'check-out', label: 'Check-out', start: (item) => item.checkOut),
    RangeFilter(id: 'guests', label: 'Guests', value: (item) => item.numberOfGuests, integer: true),
    RangeFilter(id: 'price', label: 'Total price', value: (item) => item.totalPrice),
    enumChoice(id: 'payment', label: 'Payment', values: PaymentStatus.values, value: (item) => item.paymentStatus),
  ],
  sorts: [
    sortBy(id: 'newest', label: 'Newest first', key: (item) => item.reservationDate, descending: true),
    sortBy(id: 'oldest', label: 'Oldest first', key: (item) => item.reservationDate),
    sortBy(id: 'check-in', label: 'Check-in: soonest', key: (item) => item.checkIn),
    sortBy(id: 'check-in-late', label: 'Check-in: latest', key: (item) => item.checkIn, descending: true),
    sortBy(id: 'price', label: 'Price: low to high', key: (item) => item.totalPrice),
    sortBy(id: 'price-high', label: 'Price: high to low', key: (item) => item.totalPrice, descending: true),
    sortBy(id: 'name', label: 'Name: A–Z', key: (item) => item.propertyName.toLowerCase()),
    sortBy(id: 'name-desc', label: 'Name: Z–A', key: (item) => item.propertyName.toLowerCase(), descending: true),
    sortBy(id: 'status', label: 'Status', key: (item) => item.status.index),
  ],
);

final allBookingsListConfig = ListConfig<BookingEntry>(
  searchFields: (entry) => [entry.kind.label, ...entry.searchText],
  filters: [
    ChoiceFilter(
      id: 'kind',
      label: 'Type',
      values: (entry) => [entry.kind.name],
      options: [for (final kind in BookingKind.values) kind.name],
      optionLabel: (name) => BookingKind.values.byName(name).label,
    ),
    enumChoice(id: 'status', label: 'Status', values: ReservationStatus.values, value: (entry) => entry.status),
    enumChoice(id: 'payment', label: 'Payment', values: PaymentStatus.values, value: (entry) => entry.paymentStatus),
    DateRangeFilter(id: 'date', label: 'Travel or check-in date', start: (entry) => entry.date),
    RangeFilter(id: 'price', label: 'Price', value: (entry) => entry.price),
  ],
  sorts: [
    sortBy(id: 'date', label: 'Date: soonest', key: (entry) => entry.date),
    sortBy(id: 'date-late', label: 'Date: latest', key: (entry) => entry.date, descending: true),
    sortBy(id: 'newest', label: 'Newest first', key: (entry) => entry.bookedAt, descending: true),
    sortBy(id: 'oldest', label: 'Oldest first', key: (entry) => entry.bookedAt),
    sortBy(id: 'price', label: 'Price: low to high', key: (entry) => entry.price),
    sortBy(id: 'price-high', label: 'Price: high to low', key: (entry) => entry.price, descending: true),
    sortBy(id: 'name', label: 'Name: A–Z', key: (entry) => entry.title.toLowerCase()),
    sortBy(id: 'name-desc', label: 'Name: Z–A', key: (entry) => entry.title.toLowerCase(), descending: true),
    sortBy(id: 'status', label: 'Status', key: (entry) => entry.status.index),
  ],
);

String _statusLine(ReservationStatus status, PaymentStatus payment, double price, String currency) =>
    '${enumLabel(status)} · ${enumLabel(payment)} · ${formatMoney(price, currency)}';

class _ReservationCard extends StatelessWidget {
  const _ReservationCard({
    required this.title,
    required this.detail,
    required this.meta,
    required this.reference,
    required this.photo,
    required this.onTap,
    this.photoFile = '',
    this.kind,
    this.onPay,
  });

  /// Record type, shown when one list mixes several.
  final String? kind;

  /// Set for a catalogue booking that is not paid yet.
  final VoidCallback? onPay;
  final String title;
  final String detail;
  final String meta;
  final String reference;
  final String photo;
  final String photoFile;
  final VoidCallback onTap;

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
              BookingPhoto(photo: photo, file: photoFile, height: 140, width: double.infinity),
              const SizedBox(height: 12),
              if (kind != null) ...[
                NomadText(kind!.toUpperCase(), spec: NomadTypeTokens.labelMicro, color: c.accentMeadow),
                const SizedBox(height: 4),
              ],
              NomadText(title, spec: NomadTypeTokens.titleM),
              const SizedBox(height: 4),
              NomadText(detail, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
              const SizedBox(height: 4),
              NomadText(meta, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
              if (reference.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.confirmation_number_outlined, size: 16, color: c.inkTertiary),
                    const SizedBox(width: 6),
                    NomadText('Reference · $reference', spec: NomadTypeTokens.labelMicro),
                  ],
                ),
              ],
              if (onPay != null) ...[
                const SizedBox(height: 12),
                NomadButton(label: 'Pay now', expand: true, semanticLabel: 'Pay now for $title', onPressed: onPay),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class TransportReservationFormPage extends StatefulWidget {
  const TransportReservationFormPage({super.key, this.existing, this.offer});

  final TransportReservation? existing;

  /// A new booking from the catalogue: the form opens filled from this offer.
  final PaymentOffer? offer;

  @override
  State<TransportReservationFormPage> createState() => _TransportReservationFormPageState();
}

class _TransportReservationFormPageState extends State<TransportReservationFormPage> {
  late final _passenger = TextEditingController(text: widget.existing?.passengerName);
  late final _departure = TextEditingController(text: widget.existing?.departure);
  late final _arrival = TextEditingController(text: widget.existing?.arrival);
  late final _type = TextEditingController(text: widget.existing?.transportType ?? 'Flight');
  late final _company = TextEditingController(text: widget.existing?.companyName);
  late final _seat = TextEditingController(text: widget.existing?.seatNumber);
  late final _reference = TextEditingController(text: widget.existing?.bookingReference);
  late final _confirmation = TextEditingController(text: widget.existing?.confirmationCode);
  late final _price = TextEditingController(text: widget.existing?.totalPrice.toString() ?? '');
  late final _currency = TextEditingController(text: widget.existing?.currency ?? defaultCurrencyCode);
  late final _paymentReference = TextEditingController(text: widget.existing?.paymentReference);
  late DateTime _departAt = widget.existing?.departureDate ?? DateTime.now().add(const Duration(days: 1));
  late DateTime _arriveAt = widget.existing?.arrivalDate ?? DateTime.now().add(const Duration(days: 1, hours: 2));
  late ReservationStatus _status = widget.existing?.status ?? ReservationStatus.confirmed;
  late PaymentStatus _payment = widget.existing?.paymentStatus ?? PaymentStatus.unpaid;
  late String? _tripPlanId = widget.existing?.tripPlanId;
  String? _error;
  late LatLng? _departurePoint = pointOf(widget.existing?.departureLatitude, widget.existing?.departureLongitude);
  late LatLng? _arrivalPoint = pointOf(widget.existing?.arrivalLatitude, widget.existing?.arrivalLongitude);

  Future<void> _pickPoint({required bool departure}) async {
    final field = departure ? _departure : _arrival;
    final picked = await pickLocation(
      context,
      title: departure ? 'Departure on the map' : 'Arrival on the map',
      initial: departure ? _departurePoint : _arrivalPoint,
      query: field.text,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (departure) {
        _departurePoint = picked.point;
      } else {
        _arrivalPoint = picked.point;
      }
      if (field.text.trim().isEmpty && picked.name != null) field.text = placeShortName(picked.name!);
    });
  }

  // Catalogue booking: the server prices it and Stripe takes the payment.
  late String? _offerId = (widget.existing?.hasOffer ?? false) ? widget.existing!.transportId : null;
  // A saved booking keeps the offer's route (its catalogue title), not the offer id.
  late String? _offerTitle = _offerId == null ? null : '${widget.existing!.departure} → ${widget.existing!.arrival}';
  late PaymentStatus _verifiedPayment = widget.existing?.paymentStatus ?? PaymentStatus.unpaid;
  late String _verifiedReference = widget.existing?.paymentReference ?? '';
  late String? _paymentId = widget.existing?.paymentId;

  bool get _linked => _offerId != null;

  /// Money was taken: the priced details can no longer change.
  bool get _locked => _linked && settledPaymentStatuses.contains(_verifiedPayment);

  @override
  void initState() {
    super.initState();
    if (widget.offer case final offer?) _applyOffer(offer);
  }

  Future<void> _chooseOffer() async {
    final offer = await Navigator.of(context)
        .push<PaymentOffer>(MaterialPageRoute(builder: (_) => const OfferPickerPage(kind: PayableKind.transport)));
    if (offer == null || !mounted) return;
    setState(() => _applyOffer(offer));
  }

  void _applyOffer(PaymentOffer offer) {
    _offerId = offer.id;
    _offerTitle = offer.title;
    _departure.text = offer.departure ?? '';
    _arrival.text = offer.arrival ?? '';
    _type.text = offer.transportType ?? '';
    _company.text = offer.company ?? '';
    _price.text = offer.price.amount.toString();
    _currency.text = offer.price.currency;
    if (offer.departsAt case final departs?) _departAt = departs.toLocal();
    _arriveAt = offer.arrivesAt?.toLocal() ?? _departAt.add(const Duration(hours: 2));
    if (_reference.text.trim().isEmpty) _reference.text = _newReference();
    _error = null;
  }

  void _onVerified(PaymentRecord record) {
    storeTransportPayment(TravelDataScope.of(context), widget.existing!.id, record);
    if (mounted) {
      setState(() {
        _verifiedPayment = record.status;
        _verifiedReference = record.stripeReference ?? _verifiedReference;
        _paymentId = record.id;
      });
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _passenger,
      _departure,
      _arrival,
      _type,
      _company,
      _seat,
      _reference,
      _confirmation,
      _price,
      _currency,
      _paymentReference,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDateTime({required bool departure}) async {
    final current = departure ? _departAt : _arriveAt;
    final date = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current));
    if (time == null || !mounted) return;
    setState(() {
      final selected = DateTime(date.year, date.month, date.day, time.hour, time.minute);
      if (departure) {
        _departAt = selected;
      } else {
        _arriveAt = selected;
      }
    });
  }

  void _save() {
    final cost = double.tryParse(_price.text.trim());
    if ([_passenger, _departure, _arrival, _type, _reference].any((c) => c.text.trim().isEmpty) ||
        cost == null ||
        cost < 0) {
      setState(() => _error = 'Enter passenger, route, type, booking reference and a valid non-negative price.');
      return;
    }
    if (!_arriveAt.isAfter(_departAt)) {
      setState(() => _error = 'Arrival must be after departure.');
      return;
    }
    final currency = _currency.text.trim().toUpperCase();
    final problem = _currencyError(currency);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final store = TravelDataScope.of(context);
    final saved = TransportReservation(
      id: widget.existing?.id ?? store.newId('transport'),
      passengerName: _passenger.text.trim(),
      departure: _departure.text.trim(),
      arrival: _arrival.text.trim(),
      departureDate: _departAt,
      arrivalDate: _arriveAt,
      transportType: _type.text.trim(),
      transportId: _offerId ?? '',
      companyName: _company.text.trim(),
      seatNumber: _seat.text.trim(),
      bookingReference: _reference.text.trim(),
      totalPrice: cost,
      reservationDate: widget.existing?.reservationDate ?? DateTime.now(),
      confirmationCode: _confirmation.text.trim(),
      status: _status,
      tripPlanId: _tripPlanId,
      currency: currency,
      // A catalogue booking's payment fields belong to the payments server.
      paymentStatus: _linked ? _verifiedPayment : _payment,
      paymentReference: _linked ? _verifiedReference : _paymentReference.text.trim(),
      paymentId: _paymentId,
      emailStatus: widget.existing?.emailStatus ?? EmailDeliveryStatus.notSent,
      departureLatitude: _departurePoint?.latitude,
      departureLongitude: _departurePoint?.longitude,
      arrivalLatitude: _arrivalPoint?.latitude,
      arrivalLongitude: _arrivalPoint?.longitude,
    );
    store.saveTransport(saved);
    if (widget.existing == null && saved.hasOffer) {
      // Created from the catalogue: go straight to the review screen with Pay now.
      Navigator.of(context)
          .pushReplacement(MaterialPageRoute<void>(builder: (_) => TransportReservationFormPage(existing: saved)));
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _delete() async {
    final remove = await _confirmDelete(
      context,
      _locked
          ? 'Delete this transport reservation? Its payment stays on record; deleting does not refund it.'
          : 'Delete this transport reservation?',
    );
    if (remove && mounted) {
      TravelDataScope.of(context).deleteTransport(widget.existing!.id);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => _EditorPage(
    title: widget.existing == null ? 'Add transport' : 'Edit transport',
    error: _error,
    fields: [
      _CatalogueLink(
        offerId: _offerId,
        title: _offerTitle,
        locked: _locked,
        onChoose: _chooseOffer,
        onUnlink: () => setState(() => _offerId = null),
      ),
      if (widget.existing case final existing? when existing.hasOffer && existing.transportId == _offerId)
        PaymentPanel(
          request: transportPaymentRequest(existing),
          receipt: transportReceipt(existing),
          status: _verifiedPayment,
          onVerified: _onVerified,
        ),
      _field('Passenger name', _passenger),
      _field('Departure', _departure, enabled: !_linked),
      _field('Arrival', _arrival, enabled: !_linked),
      _field('Transport type', _type, hint: 'Flight, train, bus…', enabled: !_linked),
      _field('Company', _company, required: false, enabled: !_linked),
      _field('Seat number', _seat, required: false),
      _field('Booking reference', _reference),
      _field('Confirmation code', _confirmation, required: false),
      _field(
        'Total price',
        _price,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        enabled: !_linked,
      ),
      _currencyField(_currency, enabled: !_linked),
      ConvertedAmount(
        amount: () => double.tryParse(_price.text.trim().replaceAll(',', '.')),
        currency: () => _currency.text,
      ),
      if (!_linked) ...[
        _EnumPicker<PaymentStatus>(
          label: 'Payment',
          value: _payment,
          values: PaymentStatus.values,
          onChanged: (value) => setState(() => _payment = value),
        ),
        _field('Payment reference', _paymentReference, required: false, hint: 'Transaction id'),
      ],
      _TripPlanPicker(value: _tripPlanId, onChanged: (value) => setState(() => _tripPlanId = value)),
      _EnumPicker<ReservationStatus>(
        label: 'Status',
        value: _status,
        values: ReservationStatus.values,
        onChanged: (value) => setState(() => _status = value),
      ),
      _dateButton('Departure', _departAt, _linked ? null : () => _pickDateTime(departure: true)),
      _dateButton('Arrival', _arriveAt, _linked ? null : () => _pickDateTime(departure: false)),
      MapField(
        label: 'Departure point',
        point: _departurePoint,
        onPick: () => _pickPoint(departure: true),
        onClear: () => setState(() => _departurePoint = null),
      ),
      MapField(
        label: 'Arrival point',
        point: _arrivalPoint,
        onPick: () => _pickPoint(departure: false),
        onClear: () => setState(() => _arrivalPoint = null),
      ),
      if ((_departurePoint, _arrivalPoint) case (final from?, final to?))
        MapPreview(
          title: 'Route',
          route: true,
          pins: [
            MapPin(from, label: 'Departure · ${_departure.text}', color: context.nomadColors.accentArrow),
            MapPin(to, label: 'Arrival · ${_arrival.text}', color: context.nomadColors.accentNow),
          ],
        ),
      if (widget.existing case final existing?) _emailLine(existing.emailStatus),
    ],
    onSave: _save,
    onDelete: widget.existing == null ? null : _delete,
  );
}

class AirbnbReservationFormPage extends StatefulWidget {
  const AirbnbReservationFormPage({super.key, this.existing, this.offer});

  final AirbnbReservation? existing;

  /// A new booking from the catalogue: the form opens filled from this offer.
  final PaymentOffer? offer;

  @override
  State<AirbnbReservationFormPage> createState() => _AirbnbReservationFormPageState();
}

class _AirbnbReservationFormPageState extends State<AirbnbReservationFormPage> {
  late final _property = TextEditingController(text: widget.existing?.propertyName);
  late final _location = TextEditingController(text: widget.existing?.location);
  late final _host = TextEditingController(text: widget.existing?.hostName);
  late final _guests = TextEditingController(text: widget.existing?.numberOfGuests.toString() ?? '1');
  late final _rooms = TextEditingController(text: widget.existing?.numberOfRooms.toString() ?? '1');
  late final _price = TextEditingController(text: widget.existing?.pricePerNight.toString() ?? '');
  late final _reference = TextEditingController(text: widget.existing?.bookingReference);
  late final _confirmation = TextEditingController(text: widget.existing?.confirmationCode);
  late final _currency = TextEditingController(text: widget.existing?.currency ?? defaultCurrencyCode);
  late final _paymentReference = TextEditingController(text: widget.existing?.paymentReference);
  late DateTime _checkIn = widget.existing?.checkIn ?? DateTime.now().add(const Duration(days: 1));
  late DateTime _checkOut = widget.existing?.checkOut ?? DateTime.now().add(const Duration(days: 2));
  late ReservationStatus _status = widget.existing?.status ?? ReservationStatus.confirmed;
  late PaymentStatus _payment = widget.existing?.paymentStatus ?? PaymentStatus.unpaid;
  late String? _tripPlanId = widget.existing?.tripPlanId;
  String? _error;
  late LatLng? _point = pointOf(widget.existing?.latitude, widget.existing?.longitude);

  // The saved photo, or one just picked (kept when the stay is saved).
  late String _photoPath = widget.existing?.photoPath ?? '';
  Uint8List? _pickedPhoto;

  Future<void> _pickPoint() async {
    final picked = await pickLocation(
      context,
      title: 'Stay on the map',
      initial: _point,
      query: [_property.text.trim(), _location.text.trim()].where((v) => v.isNotEmpty).join(', '),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _point = picked.point;
      if (_location.text.trim().isEmpty && picked.name != null) _location.text = placeShortName(picked.name!);
    });
  }

  // Catalogue booking: the server prices it and Stripe takes the payment.
  late String? _offerId = widget.existing?.offerId;
  // A saved booking keeps the offer's title as its property name, not the offer id.
  late String? _offerTitle = _offerId == null ? null : widget.existing!.propertyName;
  int? _maxGuests;
  late PaymentStatus _verifiedPayment = widget.existing?.paymentStatus ?? PaymentStatus.unpaid;
  late String _verifiedReference = widget.existing?.paymentReference ?? '';
  late String? _paymentId = widget.existing?.paymentId;

  bool get _linked => _offerId != null;

  /// Money was taken: dates, guests and price can no longer change.
  bool get _locked => _linked && settledPaymentStatuses.contains(_verifiedPayment);

  @override
  void initState() {
    super.initState();
    if (widget.offer case final offer?) _applyOffer(offer);
  }

  Future<void> _chooseOffer() async {
    final offer = await Navigator.of(context)
        .push<PaymentOffer>(MaterialPageRoute(builder: (_) => const OfferPickerPage(kind: PayableKind.stay)));
    if (offer == null || !mounted) return;
    setState(() => _applyOffer(offer));
  }

  void _applyOffer(PaymentOffer offer) {
    _offerId = offer.id;
    _offerTitle = offer.title;
    _maxGuests = offer.maxGuests;
    _property.text = offer.title;
    _location.text = offer.location ?? '';
    _price.text = offer.price.amount.toString();
    _currency.text = offer.price.currency;
    if (_reference.text.trim().isEmpty) _reference.text = _newReference();
    _error = null;
  }

  void _onVerified(PaymentRecord record) {
    storeAirbnbPayment(TravelDataScope.of(context), widget.existing!.id, record);
    if (mounted) {
      setState(() {
        _verifiedPayment = record.status;
        _verifiedReference = record.stripeReference ?? _verifiedReference;
        _paymentId = record.id;
      });
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _property,
      _location,
      _host,
      _guests,
      _rooms,
      _price,
      _reference,
      _confirmation,
      _currency,
      _paymentReference,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDate({required bool checkIn}) async {
    final current = checkIn ? _checkIn : _checkOut;
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final date = DateTime(picked.year, picked.month, picked.day);
      if (checkIn) {
        _checkIn = date;
      } else {
        _checkOut = date;
      }
    });
  }

  void _save() {
    final guests = int.tryParse(_guests.text.trim());
    final rooms = int.tryParse(_rooms.text.trim());
    final price = double.tryParse(_price.text.trim());
    if ([_property, _location, _reference].any((c) => c.text.trim().isEmpty) ||
        guests == null ||
        guests <= 0 ||
        rooms == null ||
        rooms <= 0 ||
        price == null ||
        price < 0) {
      setState(() => _error = 'Enter the property, location, reference, positive guest/room counts and a valid price.');
      return;
    }
    if (!_checkOut.isAfter(_checkIn)) {
      setState(() => _error = 'Check-out must be after check-in.');
      return;
    }
    if (_maxGuests case final max? when guests > max) {
      setState(() => _error = 'This stay sleeps at most $max guests.');
      return;
    }
    final currency = _currency.text.trim().toUpperCase();
    final problem = _currencyError(currency);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final store = TravelDataScope.of(context);
    final saved = AirbnbReservation(
      id: widget.existing?.id ?? store.newId('airbnb'),
      propertyName: _property.text.trim(),
      location: _location.text.trim(),
      hostName: _host.text.trim(),
      checkIn: _checkIn,
      checkOut: _checkOut,
      numberOfGuests: guests,
      numberOfRooms: rooms,
      pricePerNight: price,
      bookingReference: _reference.text.trim(),
      reservationDate: widget.existing?.reservationDate ?? DateTime.now(),
      confirmationCode: _confirmation.text.trim(),
      status: _status,
      tripPlanId: _tripPlanId,
      currency: currency,
      // A catalogue booking's payment fields belong to the payments server.
      paymentStatus: _linked ? _verifiedPayment : _payment,
      paymentReference: _linked ? _verifiedReference : _paymentReference.text.trim(),
      emailStatus: widget.existing?.emailStatus ?? EmailDeliveryStatus.notSent,
      latitude: _point?.latitude,
      longitude: _point?.longitude,
      offerId: _offerId,
      paymentId: _paymentId,
      photoPath: _pickedPhoto == null ? _photoPath : store.keepPhoto(_pickedPhoto!),
    );
    store.saveAirbnb(saved);
    if (widget.existing == null && saved.offerId != null) {
      // Created from the catalogue: go straight to the review screen with Pay now.
      Navigator.of(context)
          .pushReplacement(MaterialPageRoute<void>(builder: (_) => AirbnbReservationFormPage(existing: saved)));
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _delete() async {
    final remove = await _confirmDelete(
      context,
      _locked
          ? 'Delete this Airbnb reservation? Its payment stays on record; deleting does not refund it.'
          : 'Delete this Airbnb reservation?',
    );
    if (remove && mounted) {
      TravelDataScope.of(context).deleteAirbnb(widget.existing!.id);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => _EditorPage(
    title: widget.existing == null ? 'Add Airbnb stay' : 'Edit Airbnb stay',
    error: _error,
    fields: [
      _CatalogueLink(
        offerId: _offerId,
        title: _offerTitle,
        locked: _locked,
        onChoose: _chooseOffer,
        onUnlink: () => setState(() => _offerId = null),
      ),
      if (widget.existing case final existing? when existing.offerId != null && existing.offerId == _offerId) ...[
        PaymentPanel(
          request: airbnbPaymentRequest(existing),
          receipt: airbnbReceipt(existing),
          status: _verifiedPayment,
          onVerified: _onVerified,
        ),
        if (!_locked)
          NomadText(
            'Pay now uses the saved dates and guests. Save any changes first.',
            spec: NomadTypeTokens.bodyS,
            color: context.nomadColors.inkTertiary,
          ),
      ],
      _field('Property name', _property, enabled: !_linked),
      _field('Location', _location, enabled: !_linked),
      _field('Host name', _host, required: false),
      _field('Guests', _guests, keyboardType: TextInputType.number, enabled: !_locked),
      _field('Rooms', _rooms, keyboardType: TextInputType.number, enabled: !_locked),
      _field(
        'Price per night',
        _price,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        enabled: !_linked,
      ),
      _currencyField(_currency, enabled: !_linked),
      ConvertedAmount(
        amount: () => double.tryParse(_price.text.trim().replaceAll(',', '.')),
        currency: () => _currency.text,
      ),
      _field('Booking reference', _reference),
      _field('Confirmation code', _confirmation, required: false),
      if (!_linked) ...[
        _EnumPicker<PaymentStatus>(
          label: 'Payment',
          value: _payment,
          values: PaymentStatus.values,
          onChanged: (value) => setState(() => _payment = value),
        ),
        _field('Payment reference', _paymentReference, required: false, hint: 'Transaction id'),
      ],
      _TripPlanPicker(value: _tripPlanId, onChanged: (value) => setState(() => _tripPlanId = value)),
      _EnumPicker<ReservationStatus>(
        label: 'Status',
        value: _status,
        values: ReservationStatus.values,
        onChanged: (value) => setState(() => _status = value),
      ),
      _dateButton('Check-in', _checkIn, _locked ? null : () => _pickDate(checkIn: true)),
      _dateButton('Check-out', _checkOut, _locked ? null : () => _pickDate(checkIn: false)),
      MapField(label: 'Stay location', point: _point, onPick: _pickPoint, onClear: () => setState(() => _point = null)),
      BookingPhotoField(
        label: 'Stay photo',
        fallback: BookingPhotos.stay,
        path: _photoPath,
        picked: _pickedPhoto,
        onPicked: (bytes) => setState(() => _pickedPhoto = bytes),
        onRemove: () => setState(() {
          _pickedPhoto = null;
          _photoPath = '';
        }),
      ),
      if (widget.existing case final existing?) _emailLine(existing.emailStatus),
    ],
    onSave: _save,
    onDelete: widget.existing == null ? null : _delete,
  );
}

class _EditorPage extends StatelessWidget {
  const _EditorPage({
    required this.title,
    required this.fields,
    required this.onSave,
    required this.error,
    this.onDelete,
  });

  final String title;
  final List<Widget> fields;
  final VoidCallback onSave;
  final VoidCallback? onDelete;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final margin = NomadLayout.of(context).screenMargin;
    final c = context.nomadColors;
    return Material(
      color: c.surfaceGround,
      child: CustomScrollView(
        slivers: [
          NomadSliverAppBar(kicker: 'RESERVATION', title: title, onBack: () => Navigator.of(context).maybePop()),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(margin, 16, margin, 32 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverList.list(
              children: [
                for (final field in fields) ...[field, const SizedBox(height: 14)],
                if (error != null) ...[
                  NomadText(error!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
                  const SizedBox(height: 12),
                ],
                NomadButton(label: 'Save reservation', expand: true, onPressed: onSave),
                if (onDelete != null) ...[
                  const SizedBox(height: 8),
                  NomadButton(
                    label: 'Delete reservation',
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

Widget _field(
  String label,
  TextEditingController controller, {
  bool required = true,
  String? hint,
  TextInputType? keyboardType,
  bool enabled = true,
}) => NomadTextField(
  label: label,
  controller: controller,
  enabled: enabled,
  hint: hint,
  helper: required ? null : 'Optional',
  keyboardType: keyboardType,
  textCapitalization: TextCapitalization.sentences,
);

/// [onPressed] null: the date is fixed (by the catalogue offer or a settled payment).
Widget _dateButton(String label, DateTime? value, VoidCallback? onPressed) => Padding(
  padding: const EdgeInsets.only(bottom: 6),
  child: NomadButton.secondary(
    label: value == null ? '$label · Not set' : '$label · ${_dateTime(value)}',
    icon: NomadGlyphs.bookings,
    onPressed: onPressed,
    expand: true,
  ),
);

Future<bool> _confirmDelete(BuildContext context, String message) async {
  var confirmed = false;
  await showNomadDialog<void>(
    context: context,
    title: 'Delete reservation?',
    body: message,
    primaryLabel: 'Delete',
    secondaryLabel: 'Keep',
    onPrimary: () => confirmed = true,
  );
  return confirmed;
}

class _TripPlanPicker extends StatelessWidget {
  const _TripPlanPicker({required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final plans = TravelDataScope.of(context).tripPlans;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const NomadText('Add to a trip plan (optional)', spec: NomadTypeTokens.bodyS),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (value == null)
              const NomadButton(label: 'No trip', compact: true, onPressed: null)
            else
              NomadButton.secondary(label: 'No trip', compact: true, onPressed: () => onChanged(null)),
            for (final trip in plans)
              if (value == trip.id)
                NomadButton(label: trip.title, compact: true, onPressed: () => onChanged(trip.id))
              else
                NomadButton.secondary(label: trip.title, compact: true, onPressed: () => onChanged(trip.id)),
          ],
        ),
      ],
    );
  }
}

/// The list page's main action: pick a catalogue offer, then fill and pay the booking.
class _BookOnline extends StatelessWidget {
  const _BookOnline({required this.kind, required this.onOffer});

  final PayableKind kind;
  final ValueChanged<PaymentOffer> onOffer;

  Future<void> _choose(BuildContext context) async {
    final offer = await Navigator.of(context)
        .push<PaymentOffer>(MaterialPageRoute(builder: (_) => OfferPickerPage(kind: kind)));
    if (offer != null) onOffer(offer);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      NomadButton(label: 'Book & pay online', expand: true, onPressed: () => _choose(context)),
      const SizedBox(height: 6),
      NomadText(
        'Choose from NOMAD’s catalogue and pay securely with Stripe. Bookings made elsewhere: use Add reservation.',
        spec: NomadTypeTokens.bodyS,
        color: context.nomadColors.inkTertiary,
      ),
    ],
  );
}

/// Links a booking to the payments catalogue, or shows the link.
class _CatalogueLink extends StatelessWidget {
  const _CatalogueLink({
    required this.offerId,
    required this.title,
    required this.locked,
    required this.onChoose,
    required this.onUnlink,
  });

  final String? offerId;
  final String? title;
  final bool locked;
  final VoidCallback onChoose;
  final VoidCallback onUnlink;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    if (offerId == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NomadButton.secondary(label: 'Choose from catalogue', expand: true, onPressed: onChoose),
          const SizedBox(height: 6),
          NomadText(
            'Catalogue bookings can be paid online. Bookings you type in stay as your own records.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkTertiary,
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          child: NomadText(
            'From the catalogue · ${title ?? offerId}',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
        ),
        if (!locked) NomadButton.ghost(label: 'Unlink', compact: true, onPressed: onUnlink),
      ],
    );
  }
}

final _random = Random.secure();

/// A NOMAD booking reference for catalogue bookings, e.g. NMD-7KQ2XD.
String _newReference() {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  return 'NMD-${List.generate(6, (_) => alphabet[_random.nextInt(alphabet.length)]).join()}';
}

class _EnumPicker<T extends Enum> extends StatelessWidget {
  const _EnumPicker({required this.label, required this.value, required this.values, required this.onChanged});

  final String label;
  final T value;
  final List<T> values;
  final ValueChanged<T> onChanged;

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
            if (item == value)
              NomadButton(label: enumLabel(item), compact: true, onPressed: () => onChanged(item))
            else
              NomadButton.secondary(label: enumLabel(item), compact: true, onPressed: () => onChanged(item)),
        ],
      ),
    ],
  );
}

Widget _currencyField(TextEditingController controller, {bool enabled = true}) => NomadTextField(
  label: 'Currency',
  controller: controller,
  enabled: enabled,
  hint: 'USD, EUR, TND…',
  helper: 'Three-letter code',
  textCapitalization: TextCapitalization.characters,
);

String? _currencyError(String code) =>
    isValidCurrencyCode(code) ? null : 'Enter a three-letter currency code, such as EUR or TND.';

Widget _emailLine(EmailDeliveryStatus status) =>
    NomadText('Confirmation email · ${enumLabel(status)}', spec: NomadTypeTokens.labelMicro);

void _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

String _dateTime(DateTime value) =>
    '${formatDay(value)} · ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
