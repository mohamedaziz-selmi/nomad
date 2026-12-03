import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

/// Bookings on the Journey line: trip plans (their days), transport, stays
/// and dated itinerary items, from the phone's [TravelDataStore].
///
/// Emits again whenever the store changes or the signed-in account does (a
/// trip plan belongs to the account that made it).
class BookingsTimeline implements TimelineSource {
  BookingsTimeline(this.store, {this.session});

  final TravelDataStore store;
  final ValueListenable<NomadSession?>? session;

  static const moduleId = 'bookings';
  static const _link = '/bookings';

  @override
  Stream<List<TimelineEntry>> entriesBetween(DateTime from, DateTime to) => Stream.multi((c) {
    void emit() => c.add(entriesFor(store, from, to));
    final changes = Listenable.merge([store, ?session]);
    changes.addListener(emit);
    emit();
    c.onCancel = () => changes.removeListener(emit);
  });

  /// Every booking record that overlaps [from]–[to]. Pure: same data, same entries.
  static List<TimelineEntry> entriesFor(TravelDataStore store, DateTime from, DateTime to) {
    final reservations = {
      for (final r in store.transportReservations) r.id,
      for (final s in store.airbnbReservations) s.id,
    };
    final entries = <TimelineEntry>[
      for (final t in store.tripPlans) ...[
        _trip(t),
        for (final item in t.items)
          // A booked item is already on the line as its reservation.
          if (item.scheduledStart != null && !reservations.contains(item.reservationId)) _item(t, item),
      ],
      for (final r in store.transportReservations) _transport(r),
      for (final s in store.airbnbReservations) _stay(s),
    ];
    return [
      for (final e in entries)
        if (e.start!.isBefore(to) && (e.end ?? e.start!.add(const Duration(days: 1))).isAfter(from)) e,
    ];
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// "Lisbon, Portugal" → "Lisbon". Empty → null.
  static String? _city(String place) {
    final city = place.split(',').first.trim();
    return city.isEmpty ? null : city;
  }

  static TimelineStatus _reservationStatus(ReservationStatus s) => switch (s) {
    ReservationStatus.pending => TimelineStatus.tentative,
    ReservationStatus.confirmed => TimelineStatus.confirmed,
    ReservationStatus.cancelled => TimelineStatus.cancelled,
  };

  static TimelineStatus _tripStatus(TripPlanStatus s) => switch (s) {
    TripPlanStatus.draft => TimelineStatus.tentative,
    TripPlanStatus.cancelled => TimelineStatus.cancelled,
    TripPlanStatus.planned || TripPlanStatus.inProgress || TripPlanStatus.completed => TimelineStatus.confirmed,
  };

  /// The trip's days, first to last, as one all-day span.
  static TimelineEntry _trip(TripPlan t) {
    final start = _day(t.startDate);
    final last = _day(t.endDate).isBefore(start) ? start : _day(t.endDate);
    return TimelineEntry(
      id: '$moduleId:trip:${t.id}',
      moduleId: moduleId,
      title: t.title,
      subtitle: [t.departureCity, t.destination].where((s) => s.trim().isNotEmpty).join(' → '),
      start: start,
      end: DateTime(last.year, last.month, last.day + 1),
      allDay: true,
      status: _tripStatus(t.status),
      domainLabel: 'Bookings · Trip',
      deepLink: _link,
      place: _city(t.destination),
    );
  }

  static TimelineEntry _item(TripPlan t, ItineraryItem item) {
    final start = item.scheduledStart!;
    final end = item.scheduledEnd;
    return TimelineEntry(
      id: '$moduleId:item:${t.id}:${item.id}',
      moduleId: moduleId,
      title: item.title,
      subtitle: [t.title, item.location].where((s) => s.trim().isNotEmpty).join(' · '),
      start: start,
      end: end != null && end.isAfter(start) ? end : null,
      status: _tripStatus(t.status),
      domainLabel: 'Bookings · Itinerary',
      deepLink: _link,
      place: _city(item.location) ?? _city(t.destination),
    );
  }

  static TimelineEntry _transport(TransportReservation r) {
    final kind = r.transportType.trim().isEmpty ? 'Transport' : r.transportType.trim();
    return TimelineEntry(
      id: '$moduleId:transport:${r.id}',
      moduleId: moduleId,
      title: '${r.departure} → ${r.arrival}',
      subtitle: [
        kind,
        if (r.companyName.trim().isNotEmpty) r.companyName.trim(),
        if (r.seatNumber.trim().isNotEmpty) 'seat ${r.seatNumber.trim()}',
      ].join(' · '),
      start: r.departureDate,
      end: r.arrivalDate.isAfter(r.departureDate) ? r.arrivalDate : null,
      status: _reservationStatus(r.status),
      domainLabel: 'Bookings · $kind',
      deepLink: _link,
      place: _city(r.arrival),
    );
  }

  /// Check-in day to check-out day, as one all-day span.
  static TimelineEntry _stay(AirbnbReservation s) {
    final start = _day(s.checkIn);
    final out = _day(s.checkOut).isBefore(start) ? start : _day(s.checkOut);
    final nights = out.difference(start).inHours ~/ 24;
    return TimelineEntry(
      id: '$moduleId:stay:${s.id}',
      moduleId: moduleId,
      title: s.propertyName,
      subtitle: [
        if (s.location.trim().isNotEmpty) s.location.trim(),
        if (nights > 0) nights == 1 ? '1 night' : '$nights nights',
      ].join(' · '),
      start: start,
      end: DateTime(out.year, out.month, out.day + 1),
      allDay: true,
      status: _reservationStatus(s.status),
      domainLabel: 'Bookings · Stay',
      deepLink: _link,
      place: _city(s.location),
    );
  }
}
