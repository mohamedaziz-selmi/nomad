import 'models.dart';

Map<DateTime, List<NomadEvent>> eventsByWeek(List<NomadEvent> events, DateTime anchor) {
  final monday = DateTime(
    anchor.year,
    anchor.month,
    anchor.day,
  ).subtract(Duration(days: DateTime(anchor.year, anchor.month, anchor.day).weekday - 1));
  final result = <DateTime, List<NomadEvent>>{};
  for (var i = 0; i < 7; i++) {
    result[monday.add(Duration(days: i))] = [];
  }
  for (final event in events) {
    final key = DateTime(event.startsAt.year, event.startsAt.month, event.startsAt.day);
    if (result.containsKey(key)) result[key]!.add(event);
  }
  for (final list in result.values) {
    list.sort((a, b) => a.startsAt.compareTo(b.startsAt));
  }
  return result;
}

List<NomadEvent> filterEvents(
  List<NomadEvent> events, {
  String? category,
  NomadEventType? type,
  NomadEventStatus? status,
}) => events
    .where(
      (e) =>
          (category == null || category.isEmpty || e.category == category) &&
          (type == null || e.type == type) &&
          (status == null || e.status == status),
    )
    .toList();

double estimatedTotal(Iterable<NomadEvent> events, String currency) =>
    events.where((e) => e.currency == currency).fold(0, (sum, e) => sum + e.estimatedCost);
double actualTotal(Iterable<NomadEvent> events, String currency) =>
    events.where((e) => e.currency == currency).fold(0, (sum, e) => sum + (e.actualCost ?? 0));
