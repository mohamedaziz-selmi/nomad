import 'package:nomad_core/nomad_core.dart';

import 'feedback_models.dart';

class FeedbackServiceOption {
  const FeedbackServiceOption({required this.type, required this.ref, required this.name, required this.details});

  final FeedbackServiceType type;
  final String ref;
  final String name;
  final String details;

  String get key => '${type.name}:$ref';
}

/// Maps the existing booking store to picker options without owning or copying
/// any booking records. Replace this adapter when the modules get repositories.
class FeedbackServiceCatalog {
  const FeedbackServiceCatalog(this.travelData);

  final TravelDataStore travelData;

  List<FeedbackServiceOption> optionsFor(FeedbackServiceType type) => switch (type) {
    FeedbackServiceType.accommodation => [
      for (final stay in travelData.airbnbReservations)
        FeedbackServiceOption(
          type: type,
          ref: stay.id,
          name: stay.propertyName,
          details: '${stay.location} · ${_date(stay.checkIn)}–${_date(stay.checkOut)} · ${stay.bookingReference}',
        ),
    ],
    FeedbackServiceType.transport => [
      for (final reservation in travelData.transportReservations)
        FeedbackServiceOption(
          type: type,
          ref: reservation.id,
          name: '${reservation.departure} → ${reservation.arrival}',
          details:
              '${reservation.transportType} · ${_date(reservation.departureDate)} · ${reservation.bookingReference}',
        ),
    ],
    FeedbackServiceType.tripPlan => [
      for (final trip in travelData.tripPlans)
        FeedbackServiceOption(
          type: type,
          ref: trip.id,
          name: trip.title,
          details: '${trip.departureCity} → ${trip.destination} · ${_date(trip.startDate)}–${_date(trip.endDate)}',
        ),
    ],
    FeedbackServiceType.travelPack => [
      for (final pack in travelData.travelPacks)
        FeedbackServiceOption(
          type: type,
          ref: pack.id,
          name: pack.name,
          details: '${pack.destination} · ${pack.durationDays} days · ${pack.travelStyle}',
        ),
    ],
  };

  List<FeedbackServiceOption> allOptions() => [for (final type in FeedbackServiceType.values) ...optionsFor(type)];

  FeedbackServiceOption? find(FeedbackServiceType type, String ref) {
    for (final option in optionsFor(type)) {
      if (option.ref == ref) return option;
    }
    return null;
  }

  static String _date(DateTime value) => '${value.day}/${value.month}/${value.year}';
}
