import 'package:flutter_test/flutter_test.dart';
import 'package:module_groups/module_groups.dart';

void main() {
  test('a meeting reminder 30 minutes before; none when that moment has passed', () {
    final now = DateTime(2026, 11, 9, 12);
    MeetingPoint point(String id, DateTime? at) => MeetingPoint(
      id: id,
      groupId: 'g1',
      creatorId: 'u1',
      name: 'Bab Bhar',
      description: '',
      latitude: 36.8,
      longitude: 10.18,
      address: 'Medina',
      at: at,
      status: 'active',
    );
    final planned = GroupAlerts.remindersFor([
      (point('p1', DateTime(2026, 11, 9, 18)), 'QA Group'),
      (point('p2', DateTime(2026, 11, 9, 12, 20)), 'QA Group'),
    ], now);
    expect(planned.single.id, 'p1');
    expect(planned.single.at, DateTime(2026, 11, 9, 17, 30));
    expect(planned.single.title, 'Meet in 30 minutes: Bab Bhar');
    expect(planned.single.body, contains('QA Group'));
  });
}
