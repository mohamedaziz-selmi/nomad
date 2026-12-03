import 'package:flutter/foundation.dart';

import '../storage/travel_data.dart';

/// Where a trip stands, for travel history.
enum OwnedTripPhase {
  upcoming('Upcoming'),
  current('Current'),
  completed('Completed'),
  cancelled('Cancelled');

  const OwnedTripPhase(this.label);
  final String label;
}

/// A trip as other modules may see it. Bookings owns the trip itself.
@immutable
class OwnedTrip {
  const OwnedTrip({
    required this.id,
    required this.title,
    required this.startDate,
    required this.endDate,
    this.destination = '',
    this.departureCity = '',
    this.cancelled = false,
    this.completed = false,
  });

  final String id;
  final String title;
  final DateTime startDate;
  final DateTime endDate;
  final String destination;
  final String departureCity;

  /// From the trip's status in Bookings.
  final bool cancelled;
  final bool completed;

  /// Cancelled and completed come from Bookings; otherwise the dates decide.
  OwnedTripPhase phaseOn(DateTime now) {
    if (cancelled) return OwnedTripPhase.cancelled;
    if (completed) return OwnedTripPhase.completed;
    final day = DateTime(now.year, now.month, now.day);
    final start = DateTime(startDate.year, startDate.month, startDate.day);
    final end = DateTime(endDate.year, endDate.month, endDate.day);
    if (day.isBefore(start)) return OwnedTripPhase.upcoming;
    if (day.isAfter(end)) return OwnedTripPhase.completed;
    return OwnedTripPhase.current;
  }
}

/// The trips that provably belong to an account.
///
/// Bookings records the owner of each trip created while an account is
/// signed in (`bookings_trip_plans.owner_id`). Trips made before that have no
/// owner and are never returned here: no module may treat a trip on this
/// phone as someone's just because it exists.
abstract interface class TripAccess {
  Future<List<OwnedTrip>> tripsOwnedBy(String userId);

  /// Fires when trips are created, edited or removed, so screens that show
  /// them (e.g. travel history) stay current.
  Listenable get changes;
}

/// [TripAccess] over the app's travel data.
class TravelDataTripAccess implements TripAccess {
  const TravelDataTripAccess(this.store);
  final TravelDataStore store;

  @override
  Listenable get changes => store;

  @override
  Future<List<OwnedTrip>> tripsOwnedBy(String userId) async {
    final trips = [
      for (final t in store.tripsOwnedBy(userId))
        OwnedTrip(
          id: t.id,
          title: t.title,
          startDate: t.startDate,
          endDate: t.endDate,
          destination: t.destination,
          departureCity: t.departureCity,
          cancelled: t.status == TripPlanStatus.cancelled,
          completed: t.status == TripPlanStatus.completed,
        ),
    ]..sort((a, b) => b.startDate.compareTo(a.startDate));
    return trips;
  }
}
