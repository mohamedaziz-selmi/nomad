import 'package:flutter_test/flutter_test.dart';
import 'package:module_events/module_events.dart';

void main() {
  final now = DateTime(2026, 11, 9, 12);
  NomadEvent event(
    String id,
    DateTime at, {
    NomadEventType type = NomadEventType.touristActivity,
    NomadEventStatus status = NomadEventStatus.planned,
  }) => NomadEvent(
    id: id,
    userId: 'u1',
    title: 'QA $id',
    type: type,
    startsAt: at,
    endsAt: at.add(const Duration(hours: 1)),
    status: status,
    location: 'Medina',
  );

  test('an hour before each event; nothing past or cancelled', () {
    final planned = EventReminders.remindersFor([
      event('later', DateTime(2026, 11, 9, 15, 30)),
      event('meal', DateTime(2026, 11, 9, 14, 45), type: NomadEventType.meal),
      event('soon', DateTime(2026, 11, 9, 12, 30)), // its hour-before is already past
      event('off', DateTime(2026, 11, 10, 9), status: NomadEventStatus.cancelled),
    ], now);
    expect(planned.map((r) => r.id), ['meal', 'later'], reason: 'nearest first');
    expect(planned.first.at, DateTime(2026, 11, 9, 13, 45));
    expect(planned.first.title, 'QA meal in 1 hour');
    expect(planned.last.at, DateTime(2026, 11, 9, 14, 30));
    expect(planned.last.title, 'QA later in 1 hour');
    expect(planned.last.body, contains('Medina'));
  });
}
