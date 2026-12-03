import 'package:flutter/foundation.dart';

/// Medicines and medical appointments are not events: they belong to Care.
enum NomadEventType { touristActivity, meal, restPeriod }

enum NomadEventStatus { planned, confirmed, completed, cancelled }

enum ConflictType { invalidRange, overlap, insufficientGap }

enum ConflictSeverity { warning, error }

@immutable
class NomadEvent {
  const NomadEvent({
    required this.id,
    required this.userId,
    required this.title,
    required this.type,
    required this.startsAt,
    required this.endsAt,
    this.description = '',
    this.location = '',
    this.latitude,
    this.longitude,
    this.category = '',
    this.status = NomadEventStatus.planned,
    this.tripPlanId,
    this.estimatedCost = 0,
    this.actualCost,
    this.currency = 'USD',
    this.notes = '',
    this.timeZone = 'UTC',
    this.providerId,
    this.source,
    this.website,
  });
  final String id, userId, title, description, location, category, currency, notes, timeZone;
  final String? providerId, source, website;
  final NomadEventType type;
  final DateTime startsAt, endsAt;
  final double? latitude, longitude;
  final NomadEventStatus status;
  final String? tripPlanId;
  final double estimatedCost;
  final double? actualCost;
  bool get validRange => endsAt.isAfter(startsAt);
}

@immutable
class ActivityMemory {
  const ActivityMemory({
    required this.id,
    required this.userId,
    required this.eventId,
    required this.experience,
    required this.visitDate,
    this.rating,
    this.practicalNotes = '',
  });
  final String id, userId, eventId, experience, practicalNotes;
  final DateTime visitDate;
  final int? rating;
}

@immutable
class ConflictAlert {
  const ConflictAlert({
    required this.id,
    required this.userId,
    required this.eventIds,
    required this.type,
    required this.description,
    required this.severity,
    required this.detectedAt,
    this.resolved = false,
    this.resolvedAt,
  });
  final String id, userId, description;
  final List<String> eventIds;
  final ConflictType type;
  final ConflictSeverity severity;
  final DateTime detectedAt;
  final bool resolved;
  final DateTime? resolvedAt;
}
